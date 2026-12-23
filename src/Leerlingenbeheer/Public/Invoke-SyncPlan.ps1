function Invoke-SyncPlan {
    <#
    .SYNOPSIS
        Voert een SyncPlan uit met audit per actie. -WhatIf registreert een preview-run zonder wijzigingen.
        Kind en EffectiveDate komen uit het plan. Zie docs/functions.md.
    .PARAMETER Plan
        Resultaat van New-SyncPlan.
    .PARAMETER Provider
        Providers uit Initialize-AccountProvider; gekoppeld op naam.
    .PARAMETER PasswordExportPath
        CSV voor startwachtwoorden van nieuwe accounts. Zonder pad worden geen wachtwoorden gezet.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER ExpectedState
        Vingerafdruk (Get-StateFingerprint) van vóór het plan. Is de state intussen gewijzigd, dan start de run niet.
    .PARAMETER Initiator
        Wie de run start (webgebruiker of gebruiker van het besturingssysteem); komt bij de run te staan.
    .PARAMETER AllowMassDisable
        Nodig als het plan uitzonderlijk veel leerlingen uitschrijft (Plan.MassDisable). Zonder deze schakelaar start de run niet.
    .EXAMPLE
        $plan | Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath ./out/wachtwoorden.csv
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'PasswordExportPath',
        Justification = 'Bestandspad, geen wachtwoord.')]
    [OutputType('Leerlingenbeheer.Run')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [PSTypeName('Leerlingenbeheer.SyncPlan')]
        $Plan,

        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.Provider')]
        [object[]]$Provider,

        [string]$PasswordExportPath,

        [string]$ExpectedState,

        [string]$Initiator,

        [switch]$AllowMassDisable
    )

    process {
        $preview = [bool]$WhatIfPreference
        if ($PasswordExportPath -and -not $preview -and (Test-Path $PasswordExportPath)) {
            throw "Wachtwoordexport '$PasswordExportPath' bestaat al; kies een nieuw pad."
        }

        if (-not $preview -and -not $AllowMassDisable -and $Plan.PSObject.Properties['MassDisable'] -and $Plan.MassDisable) {
            $exception = [InvalidOperationException]::new('Dit plan schrijft uitzonderlijk veel leerlingen uit. Klopt de lijst echt, bevestig dat dan apart (-AllowMassDisable).')
            $exception.Data['Refused'] = $true
            throw $exception
        }

        $providers = @{}
        foreach ($p in $Provider) { $providers[$p.Name] = $p }
        $dateArg = @()
        if ($Plan.EffectiveDate) { $dateArg = @($Plan.EffectiveDate) }
        $order = @{ EnsureClass = 0; Create = 1; MoveClass = 2; Disable = 3 }
        $operationOf = @{ EnsureClass = 'EnsureClass'; Create = 'NewAccount'; MoveClass = 'MoveClass'; Disable = 'DisableAccount' }

        # Nooit twee uitvoeringen tegelijk (script en webinterface); controle op de state gebeurt binnen het slot.
        $lock = if (-not $preview) { Lock-StateDatabase -Database $Database }
        try {
            if ($ExpectedState -and (Get-StateFingerprint -Database $Database) -ne $ExpectedState) {
                $exception = [InvalidOperationException]::new('De state is gewijzigd sinds het plan gemaakt werd; maak een nieuw plan.')
                $exception.Data['Refused'] = $true
                throw $exception
            }

            # Nieuwe nummers zijn uitgedeeld bij het plannen. Intussen aan iemand anders gegeven = nooit overschrijven.
            if (-not $preview -and $Plan.PSObject.Properties['NewNumbers'] -and $Plan.NewNumbers) {
                $existing = [Collections.Generic.HashSet[string]]::new([string[]]@(Get-StateStudent -Database $Database | ForEach-Object InternalNumber))
                if (@($Plan.NewNumbers | Where-Object { $existing.Contains($_) })) {
                    $exception = [InvalidOperationException]::new('Er kwamen intussen leerlingen bij; maak een nieuw plan.')
                    $exception.Data['Refused'] = $true
                    throw $exception
                }
            }

            $accountIds = @{}   # platform -> (internnummer -> ID op dat platform), zie Resolve-AccountId
            $runId = Start-StateRun -Database $Database -Kind $Plan.Kind -Preview:$preview -Initiator $Initiator
            $passwords = @{}      # internnummer -> SecureString (enkel in geheugen)
            $exported = [ordered]@{}  # internnummer + gebruikersnaam -> exportregel, enkel als het wachtwoord echt gezet is
            $journal = @{ Path = $PasswordExportPath; Stream = $null; Mark = 0 }   # wachtwoordbestand, per account bijgewerkt
            $pending = $null      # regel van de actie die nu loopt
            $runStatus = $null
            try {
                if (-not $preview) {
                    # Eerst leerlingen opslaan: accounts verwijzen ernaar (FK).
                    $Plan.Students | Set-StateStudent -Database $Database -WhatIf:$false -Confirm:$false
                }

                $items = $Plan.Items | Where-Object Operation -In $order.Keys | Sort-Object { $order[$_.Operation] }, InternalNumber, ClassCode
                foreach ($item in $items) {
                    $operation = $operationOf[$item.Operation]
                    $isClass = $item.Operation -eq 'EnsureClass'
                    $username = $item.Username
                    $id = if ($isClass) { $item.ClassCode } else { $item.InternalNumber }
                    $p = $providers[$item.Provider]

                    $result = [pscustomobject]@{
                        PSTypeName = 'Leerlingenbeheer.OperationResult'
                        Provider   = $item.Provider
                        Operation  = $operation
                        Target     = $id
                        Status     = 'Skipped'
                        Output     = $null
                        Error      = $null
                        Message    = $null
                        Timestamp  = [datetime]::UtcNow
                    }

                    if (-not $p) {
                        $result.Status = 'Failed'
                        $result.Error = "Provider '$($item.Provider)' is niet geladen."
                    }
                    elseif ($PSCmdlet.ShouldProcess("$($item.Provider): $id ($($item.Reason))", $item.Operation)) {
                        # Elk platform wordt aangesproken met zijn eigen ID, niet met ons nummer.
                        $accountId = $null
                        $lookupError = $null
                        if (-not $isClass) {
                            try { $accountId = Resolve-AccountId -Database $Database -Provider $p -InternalNumber $id -Cache $accountIds -Optional:($item.Operation -eq 'Create') }
                            catch { $lookupError = $_.Exception.Message }
                        }
                        switch ($item.Operation) {
                            'Create' {
                                if ($PasswordExportPath -and -not $p.NoPassword -and -not $passwords.ContainsKey($id)) { $passwords[$id] = New-StudentPassword }
                                $password = if (-not $p.NoPassword) { $passwords[$id] }
                                $arguments = @($item.Student, $item.Username, $password, $Plan.EffectiveDate, $accountId)
                            }
                            'MoveClass' { $arguments = @($accountId, $item.ClassCode) + $dateArg }
                            'Disable' { $arguments = @($accountId) + $dateArg }
                            'EnsureClass' { $arguments = @($id) }
                        }
                        if ($item.Operation -eq 'Create' -and $password -and -not $lookupError) {
                            # Vóór de oproep: valt het proces erna uit, dan staat het wachtwoord al in het bestand.
                            $pending = [pscustomobject]@{
                                InternalNumber = $id
                                FirstName      = $item.Student.FirstName
                                LastName       = $item.Student.LastName
                                Username       = $username
                                ClassCode      = $item.ClassCode
                                Password       = $password
                                Platform       = @($item.Provider)
                            }
                            Write-PasswordJournal -Journal $journal -State Pending -Entry $pending
                        }
                        if ($lookupError) { $result.Status = 'Failed'; $result.Error = $lookupError }
                        else { $result = Invoke-ProviderOperation -Provider $p -Operation $operation -ArgumentList $arguments -Target $id -WhatIf:$false -Confirm:$false }
                    }

                    $account = $null
                    if ($p -and $item.Operation -eq 'Create' -and $result.Status -ne 'Skipped') {
                        # De provider kent de echte gebruikersnaam en weet of het wachtwoord gezet is, ook als een latere stap mislukte.
                        $account = @($result.Output) | Where-Object { $_ -and $_.PSObject.TypeNames -contains 'Leerlingenbeheer.AccountResult' } | Select-Object -Last 1
                        if ($account) { $username = $account.Username }
                        $passwordSet = if ($account) { $account.PasswordSet } else { $result.Status -eq 'Succeeded' }
                        if ($pending) {
                            if ($passwordSet) {
                                $pending.Username = $username
                                Write-PasswordJournal -Journal $journal -State Confirmed -Entry $pending
                                # Zelfde aanmelding op meerdere platformen = één regel.
                                if ($exported.Contains("$id|$username")) { $exported["$id|$username"].Platform += $item.Provider }
                                else { $exported["$id|$username"] = $pending }
                            }
                            else {
                                Write-PasswordJournal -Journal $journal -State Undo
                                if ($result.Status -eq 'Succeeded') { $result.Message = 'Bestond al en was actief: gebruikersnaam en wachtwoord behouden.' }
                            }
                            $pending = $null
                        }
                    }

                    $result | Add-StateAuditEntry -Database $Database -RunId $runId
                    if ($result.Status -ne 'Succeeded') {
                        if ($result.Status -eq 'Failed') { Write-Warning "[$($item.Provider)] $($item.Operation) '$id' mislukt: $($result.Error)" }
                        if ($account -and $account.PSObject.Properties['ExternalId'] -and $account.ExternalId) {
                            # Het account bestaat al, enkel niet afgewerkt. ID onthouden, zodat een volgende run ditzelfde account afwerkt.
                            try {
                                Set-StateAccount -Database $Database -Provider $item.Provider -InternalNumber $id -Username $username `
                                    -ClassCode $item.ClassCode -Enabled $false -ExternalId $account.ExternalId -WhatIf:$false -Confirm:$false
                            }
                            catch { Write-Error "[$($item.Provider)] ID van '$id' niet bewaard: $($_.Exception.Message)" }
                        }
                        continue
                    }
                    if ($isClass) { continue }   # klassen zitten niet in de state

                    try {
                        $enabled = $item.Operation -ne 'Disable'
                        # Geeft een platform geen eigen ID terug, dan is ons nummer daar het ID (contract).
                        if ($item.Operation -eq 'Create') { $accountId = if ($account -and $account.PSObject.Properties['ExternalId'] -and $account.ExternalId) { "$($account.ExternalId)" } elseif ($accountId) { $accountId } else { $id } }
                        Set-StateAccount -Database $Database -Provider $item.Provider -InternalNumber $id -Username $username `
                            -ClassCode $item.ClassCode -Enabled $enabled -ExternalId $accountId -WhatIf:$false -Confirm:$false
                    }
                    catch {
                        Write-Error "[$($item.Provider)] '$id' uitgevoerd maar state niet bijgewerkt: $($_.Exception.Message)"
                    }
                }

                if (-not $preview -and $Plan.Leavers) {
                    $Plan.Leavers | Set-StateStudent -Database $Database -Status Left -WhatIf:$false -Confirm:$false
                }
                if (-not $preview -and $Plan.PSObject.Properties['Promotions'] -and $Plan.Promotions) {
                    $Plan.Promotions | Set-StatePromotion -Database $Database -RunId $runId -WhatIf:$false -Confirm:$false
                }
            }
            catch {
                $runStatus = 'Failed'
                throw
            }
            finally {
                # Ook bij een fout of afbreken. Lukt het opmaken niet, dan blijft het bestand van tijdens de run staan: daar staat alles al in.
                if ($journal.Stream) {
                    $journal.Stream.Dispose()
                    if (-not $pending) {
                        try { Export-StudentPassword -Path $PasswordExportPath -Entry @($exported.Values) }
                        catch { Write-Warning "Wachtwoordbestand '$PasswordExportPath' is volledig, maar niet gesorteerd: $($_.Exception.Message)" }
                    }
                }
                $passwords.Clear()
                $completeArgs = @{ Database = $Database; RunId = $runId }
                if ($runStatus) { $completeArgs.Status = $runStatus }
                Complete-StateRun @completeArgs | Out-Null
            }

            Get-StateRun -Database $Database -RunId $runId -IncludeAudit
        }
        finally {
            if ($lock) { $lock.Dispose() }
        }
    }
}
