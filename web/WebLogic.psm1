Set-StrictMode -Version Latest
# Logica van de webinterface, zonder Pode (los testbaar). Synchroniseren gebeurt enkel via de cmdlets van Leerlingenbeheer.
# Een plan leeft in $Context.Plans: Open -> Running -> Done/Failed, of Open -> Refused. Het wordt hoogstens één keer uitgevoerd.

$script:MaxFileSize = 5MB
$script:PlanLifetime = [timespan]::FromHours(1)

function Initialize-WebContext {
    <# .SYNOPSIS Gedeelde toestand van de server: paden, CSRF-token en plannen. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [string]$ConfigPath,
        [Parameter(Mandatory)] [string]$DatabasePath,
        [Parameter(Mandatory)] [string]$OutputPath,
        [int]$Port = 8090
    )

    [hashtable]::Synchronized(@{
            ConfigPath   = $ConfigPath
            DatabasePath = Initialize-StateDatabase -Path $DatabasePath
            OutputPath   = $OutputPath
            Port         = $Port
            Token        = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
            Plans        = [hashtable]::Synchronized(@{})
        })
}

function Assert-WebConfigFile {
    <# .SYNOPSIS Duidelijke melding als de config ontbreekt. #>
    param([Parameter(Mandatory)] [string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Configuratiebestand '$Path' bestaat niet. Kopieer config/school.example.psd1 en pas het aan." }
}

function Test-WebHost {
    <# .SYNOPSIS Host-header moet deze machine zijn (tegen DNS-rebinding). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] [AllowEmptyString()] [string]$HostHeader)

    $HostHeader -in "127.0.0.1:$($Context.Port)", "localhost:$($Context.Port)"
}

function Test-WebToken {
    <# .SYNOPSIS CSRF-token van een POST vergelijken, in constante tijd. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] [AllowEmptyString()] [string]$Token)

    [Security.Cryptography.CryptographicOperations]::FixedTimeEquals(
        [Text.Encoding]::UTF8.GetBytes("$Token"), [Text.Encoding]::UTF8.GetBytes($Context.Token))
}

function Save-WebUpload {
    <# .SYNOPSIS Controleert een upload en schrijft hem naar een tijdelijk bestand met een eigen naam. Geeft het pad terug. #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string]$FileName,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [byte[]]$Bytes,
        [Parameter(Mandatory)] [string[]]$Extension
    )

    # Enkel de extensie komt uit de opgegeven naam, en die moet in de lijst staan.
    $type = $Extension | Where-Object { $FileName.EndsWith($_, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
    if (-not $type) { throw "'$FileName' heeft een ongeldig type. Toegelaten: $($Extension -join ', ')." }
    if (-not $Bytes.Length) { throw "'$FileName' is leeg." }
    if ($Bytes.Length -gt $script:MaxFileSize) { throw "'$FileName' is te groot (maximum $($script:MaxFileSize / 1MB) MB)." }
    $isZip = $Bytes.Length -ge 4 -and $Bytes[0] -eq 0x50 -and $Bytes[1] -eq 0x4B -and $Bytes[2] -eq 3 -and $Bytes[3] -eq 4
    if ($type -eq '.xlsx' -and -not $isZip) { throw "'$FileName' is geen geldig Excel-bestand." }
    if ($type -eq '.csv' -and [Array]::IndexOf($Bytes, [byte]0) -ge 0) { throw "'$FileName' is geen CSV-tekstbestand (UTF-8)." }

    $path = Join-Path ([IO.Path]::GetTempPath()) "leerlingenbeheer-$([guid]::NewGuid())$type"
    [IO.File]::WriteAllBytes($path, $Bytes)
    $path
}

function Add-WebPlan {
    <#
    .SYNOPSIS
        Maakt een plan uit de uploads en bewaart het op de server. Geeft het plan-ID terug. Wijzigt niets in state of providers.
    .PARAMETER Upload
        Hashtable: InputPath, RepeaterPath, ChoicePath (argumenten van Import-SyncInput) -> @{ FileName; Bytes }.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] [ValidateSet('Import', 'JaarOvergang')] [string]$Kind,
        [hashtable]$Upload = @{},
        [Nullable[datetime]]$EffectiveDate
    )

    $files = @{}
    $names = @{}
    try {
        $inputArgs = @{ Kind = $Kind }
        if ($EffectiveDate) { $inputArgs.EffectiveDate = $EffectiveDate }
        foreach ($field in 'InputPath', 'RepeaterPath', 'ChoicePath') {
            $file = $Upload[$field]
            if (-not $file -or -not $file.FileName) { continue }
            # Blijvers- en keuzelijst zijn enkel CSV (Import-ListFile).
            $types = if ($field -eq 'InputPath') { '.csv', '.xlsx' } else { , '.csv' }
            $files[$field] = Save-WebUpload -FileName $file.FileName -Bytes $file.Bytes -Extension $types
            $names[$files[$field]] = $file.FileName
            $inputArgs[$field] = $files[$field]
        }
        if ($Kind -eq 'Import' -and -not $files['InputPath']) { throw 'Kies een leerlingenlijst.' }

        # Hash en vingerafdruk vóór het lezen: een wijziging tijdens het plannen wordt dan ook gezien.
        Assert-WebConfigFile $Context.ConfigPath
        $configHash = (Get-FileHash -LiteralPath $Context.ConfigPath).Hash
        $fingerprint = Get-StateFingerprint -Database $Context.DatabasePath
        $config = Import-SchoolConfig -Path $Context.ConfigPath
        $syncInput = Import-SyncInput -Config $config -Database $Context.DatabasePath @inputArgs -WarningVariable inputWarnings -WarningAction SilentlyContinue
        $providers = @(Initialize-AccountProvider -Config $config -WarningVariable providerWarnings -WarningAction SilentlyContinue)
        if (-not $providers) { throw 'Geen ingeschakelde providers.' }
        $planArgs = $syncInput.PlanArguments
        $plan = New-SyncPlan -Database $Context.DatabasePath -Provider $providers -Config $config @planArgs -WarningAction SilentlyContinue
    }
    catch {
        # Tijdelijke paden vervangen door de naam die de gebruiker kent.
        $message = $_.Exception.Message
        foreach ($path in $names.Keys) { $message = $message.Replace($path, $names[$path]) }
        $exception = [InvalidOperationException]::new($message, $_.Exception)
        if ($_.Exception.Data['RowErrors']) { $exception.Data['RowErrors'] = $_.Exception.Data['RowErrors'] }
        throw $exception
    }
    finally {
        foreach ($path in $files.Values) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
    }

    foreach ($old in @($Context.Plans.Values | Where-Object { $_.Status -ne 'Running' -and $_.CreatedAt -lt [datetime]::UtcNow - $script:PlanLifetime })) {
        $Context.Plans.Remove($old.Id)
    }
    $id = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16)).ToLowerInvariant()
    $Context.Plans[$id] = [hashtable]::Synchronized(@{
            Id           = $id
            Status       = 'Open'
            CreatedAt    = [datetime]::UtcNow
            ApprovedAt   = $null
            Source       = $names[[string]$files['InputPath']]
            Plan         = $plan
            Warnings     = @(@($inputWarnings) + @($providerWarnings) + @($plan.Warnings) | Where-Object { $_ } | ForEach-Object { "$_" } | Select-Object -Unique)
            Config       = $config
            ConfigHash   = $configHash
            Fingerprint  = $fingerprint
            RunId        = $null
            Message      = $null
            PasswordPath = $null
            RollbackPath = $null
        })
    $id
}

function Get-WebPlanProblem {
    <# .SYNOPSIS Waarom een open plan niet meer uitgevoerd mag worden, of niets als het nog geldig is. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [hashtable]$Entry)

    if (@($Context.Plans.Values | Where-Object Status -EQ 'Running')) { return 'Er loopt al een andere uitvoering. Wacht tot die klaar is en maak een nieuw plan.' }
    if ($Entry.CreatedAt -lt [datetime]::UtcNow - $script:PlanLifetime) { return 'Dit plan is ouder dan een uur. Maak een nieuw plan.' }
    if (-not (Test-Path -LiteralPath $Context.ConfigPath) -or (Get-FileHash -LiteralPath $Context.ConfigPath).Hash -ne $Entry.ConfigHash) {
        return 'De configuratie is gewijzigd sinds dit plan gemaakt werd. Maak een nieuw plan.'
    }
    if ((Get-StateFingerprint -Database $Context.DatabasePath) -ne $Entry.Fingerprint) {
        return 'Er is sinds dit plan een andere run uitgevoerd of de gegevens zijn gewijzigd. Maak een nieuw plan.'
    }
}

function Approve-WebPlan {
    <# .SYNOPSIS Zet een open plan op Running. $true = deze oproep mag uitvoeren; $false = niet (al gebruikt, geweigerd of onbekend). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [string]$Id)

    [Threading.Monitor]::Enter($Context.SyncRoot)
    try {
        $entry = $Context.Plans[$Id]
        if (-not $entry -or $entry.Status -ne 'Open' -or -not $entry.Plan.Items) { return $false }
        $problem = Get-WebPlanProblem -Context $Context -Entry $entry
        if ($problem) {
            $entry.Message = $problem
            $entry.Status = 'Refused'
            return $false
        }
        $entry.ApprovedAt = [datetime]::UtcNow
        $entry.Status = 'Running'
        $true
    }
    finally { [Threading.Monitor]::Exit($Context.SyncRoot) }
}

function Invoke-WebPlan {
    <# .SYNOPSIS Voert een goedgekeurd plan uit (op de achtergrond) en zet het resultaat op het plan. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [string]$Id)

    $entry = $Context.Plans[$Id]
    if (-not $entry -or $entry.Status -ne 'Running') { return }
    # Plan-ID erbij: twee uitvoeringen in dezelfde seconde mogen geen bestandsnaam delen.
    $stamp = "$(Get-Date -Format 'yyyyMMdd-HHmmss')-$($Id.Substring(0, 6))"
    $passwordPath = Join-Path $Context.OutputPath "wachtwoorden-$stamp.csv"
    $status = 'Failed'
    try {
        # Providers hier opnieuw laden: hun scriptblocks horen bij de runspace die ze uitvoert.
        $providers = @(Initialize-AccountProvider -Config $entry.Config -WarningAction SilentlyContinue)
        if ($entry.Plan.Kind -eq 'JaarOvergang') {
            $rollbackPath = Join-Path $Context.OutputPath "rollback-$stamp.csv"
            $entry.RollbackPath = (Export-StateSnapshot -Database $Context.DatabasePath -Path $rollbackPath -ColumnMap $entry.Config.ColumnMap -Confirm:$false).FullName
        }
        # Foutstroom apart houden: 'uitgevoerd maar state niet bijgewerkt' staat niet in de audit. (-ErrorVariable bevat ook opgevangen fouten.)
        $output = $entry.Plan | Invoke-SyncPlan -Database $Context.DatabasePath -Provider $providers -PasswordExportPath $passwordPath `
            -ExpectedState $entry.Fingerprint -Confirm:$false -WarningAction SilentlyContinue -ErrorAction Continue 2>&1
        $runErrors = @($output | Where-Object { $_ -is [Management.Automation.ErrorRecord] })
        $entry.RunId = ($output | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] }).RunId
        if ($runErrors) { $entry.Message = @($runErrors | ForEach-Object { "$_" } | Select-Object -Unique) -join ' ' }
        $status = 'Done'
    }
    catch {
        $entry.Message = $_.Exception.Message
        if ($_.Exception.Data['Refused']) {
            $status = 'Refused'
            if ($entry.RollbackPath) { Remove-Item -LiteralPath $entry.RollbackPath -Force; $entry.RollbackPath = $null }
        }
        else { $entry.RunId = (Get-WebCurrentRun -Context $Context -Entry $entry).RunId }
    }
    finally {
        if (Test-Path -LiteralPath $passwordPath) { $entry.PasswordPath = (Get-Item -LiteralPath $passwordPath).FullName }
        $entry.Status = $status   # als laatste: hierna toont de pagina het eindresultaat
    }
}

function Get-WebCurrentRun {
    <# .SYNOPSIS Run die bij een goedgekeurd plan hoort: laatste echte run sinds de goedkeuring. Dient ook voor de voortgang. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [hashtable]$Entry)

    $run = Get-StateRun -Database $Context.DatabasePath -Last 5 |
        Where-Object { -not $_.Preview -and $_.StartedAt.ToUniversalTime() -ge $Entry.ApprovedAt } | Select-Object -First 1
    if ($run) { $run } else { [pscustomobject]@{ RunId = $null; Succeeded = 0; Failed = 0; Skipped = 0 } }
}

function Get-WebOverview {
    <# .SYNOPSIS Gegevens voor het overzicht en het formulier van de jaarovergang. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context)

    $db = $Context.DatabasePath
    $config = $null
    $configError = $null
    try { Assert-WebConfigFile $Context.ConfigPath; $config = Import-SchoolConfig -Path $Context.ConfigPath } catch { $configError = $_.Exception.Message }
    $students = @(Get-StateStudent -Database $db -Status Active)
    $byId = @{}
    foreach ($s in $students) { $byId[$s.InternalNumber] = $s }
    $progression = if ($config -and $config['ClassProgression']) { $config['ClassProgression'] } else { @{} }

    @{
        SchoolName    = if ($config) { $config.SchoolName } else { 'Leerlingenbeheer' }
        ConfigError   = $configError
        Providers     = @(if ($config) { foreach ($name in $config.Providers.Keys | Sort-Object) { @{ Name = $name; Enabled = $config.Providers[$name].Enabled } } })
        StudentCount  = $students.Count
        Classes       = @($students | Group-Object ClassCode | Sort-Object Name)
        Runs          = @(Get-StateRun -Database $db -Last 5)
        EffectiveDate = Get-NextEffectiveDate
        HasMapping    = $progression.Count -gt 0
        Pending       = @(foreach ($p in Get-StatePromotion -Database $db -Status Pending) {
                $s = $byId[$p.InternalNumber]
                if ($s) {
                    @{
                        InternalNumber = $p.InternalNumber
                        Name           = "$($s.FirstName) $($s.LastName)"
                        ClassCode      = $s.ClassCode
                        SchoolYear     = $p.SchoolYear
                        Targets        = @($progression[$s.ClassCode] | Where-Object { $_ })
                    }
                }
            })
    }
}

Export-ModuleMember -Function Initialize-WebContext, Test-WebHost, Test-WebToken, Save-WebUpload, Add-WebPlan, Get-WebPlanProblem,
Approve-WebPlan, Invoke-WebPlan, Get-WebCurrentRun, Get-WebOverview
