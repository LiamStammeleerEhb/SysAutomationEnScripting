function New-SyncPlan {
    <#
    .SYNOPSIS
        Vergelijkt een leerlingenlijst met de state en bouwt een plan per (leerling, provider). Wijzigt niets. Zie docs/functions.md.
    .PARAMETER Student
        Volledige actuele leerlingenlijst (Import-StudentList). Wie ontbreekt, wordt uitgeschreven.
    .PARAMETER Provider
        Providers waarvoor gepland wordt (Initialize-AccountProvider).
    .PARAMETER Config
        Schoolconfig; enkel Username (Format, MaxLength) wordt gebruikt.
    .PARAMETER CompareLive
        Leest ook GetState van elke provider en meldt drift als waarschuwing.
    .PARAMETER IncludeNoChange
        Neemt ook NoChange-items op.
    .PARAMETER Kind
        Soort run. JaarOvergang plant ook EnsureClass per klas en vereist EffectiveDate.
    .PARAMETER EffectiveDate
        Officiële ingangsdatum (jaarovergang: 1 september); wordt aan elke operatie doorgegeven.
    .PARAMETER Repeater
        Internnummers van blijvers (enkel JaarOvergang): ze houden hun klas uit de state en worden niet uitgeschreven.
    .PARAMETER Promotion
        Resultaat van Get-PromotedStudent (enkel JaarOvergang); komt op het plan en wordt bij de apply in de state gezet.
    .PARAMETER Database
        Pad naar de state-database (bron van het plan).
    .EXAMPLE
        $plan = New-SyncPlan -Student (Import-StudentList ./in/lijst.csv) -Database $db -Provider $providers -Config $config
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een planobject in het geheugen.')]
    [OutputType('Leerlingenbeheer.SyncPlan')]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [PSTypeName('Leerlingenbeheer.Student')]
        [object[]]$Student,

        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.Provider')]
        [object[]]$Provider,

        [hashtable]$Config = @{},

        [switch]$CompareLive,

        [switch]$IncludeNoChange,

        [ValidateSet('Import', 'JaarOvergang', 'Manual')]
        [string]$Kind = 'Import',

        [Nullable[datetime]]$EffectiveDate,

        [string[]]$Repeater,

        [PSTypeName('Leerlingenbeheer.Promotion')]
        [object[]]$Promotion = @()
    )

    if ($Kind -eq 'JaarOvergang' -and -not $EffectiveDate) { throw 'Jaarovergang vereist -EffectiveDate.' }
    $Repeater = @($Repeater | Where-Object { $_ -and "$_".Trim() } | ForEach-Object { "$_".Trim() } | Sort-Object -Unique)
    if ($Repeater -and $Kind -ne 'JaarOvergang') { throw 'Blijvers (-Repeater) enkel bij -Kind JaarOvergang.' }
    if ($Promotion -and $Kind -ne 'JaarOvergang') { throw 'Doorschuiven (-Promotion) enkel bij -Kind JaarOvergang.' }

    $usernameConfig = if ($Config['Username']) { $Config['Username'] } else { @{} }
    $usernameArgs = @{}
    if ($usernameConfig['Format']) { $usernameArgs.Format = $usernameConfig['Format'] }
    if ($usernameConfig['MaxLength']) { $usernameArgs.MaxLength = $usernameConfig['MaxLength'] }

    $accounts = @(Get-StateAccount -Database $Database)
    $byKey = @{}
    foreach ($a in $accounts) { $byKey["$($a.Provider)|$($a.InternalNumber)"] = $a }

    # Eén gebruikersnaam per leerling over alle providers; nieuwe namen uniek t.o.v. alles wat bestaat of gepland is.
    $taken = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $usernameOf = @{}
    foreach ($a in $accounts) {
        [void]$taken.Add($a.Username)
        if (-not $usernameOf.ContainsKey($a.InternalNumber)) { $usernameOf[$a.InternalNumber] = $a.Username }
    }

    $items = [Collections.Generic.List[object]]::new()
    $warnings = [Collections.Generic.List[string]]::new()

    function Add-PlanItem($ProviderName, $Operation, $Id, $Username, $ClassCode, $Reason, $StudentObject) {
        $items.Add([pscustomobject]@{
                PSTypeName     = 'Leerlingenbeheer.PlanItem'
                Provider       = $ProviderName
                Operation      = $Operation
                InternalNumber = $Id
                Username       = $Username
                ClassCode      = $ClassCode
                Reason         = $Reason
                Student        = $StudentObject
            })
    }

    # Blijvers: klas uit de state gaat voor op de lijst; ontbreken ze in de lijst, dan blijven ze toch actief.
    $repeaters = [Collections.Generic.List[object]]::new()
    if ($Repeater) {
        $activeById = @{}
        foreach ($s in Get-StateStudent -Database $Database -Status Active) { $activeById[$s.InternalNumber] = $s }
        $Student = @($Student)
        foreach ($id in $Repeater) {
            $current = $activeById[$id]
            $index = [array]::FindIndex([object[]]$Student, [Predicate[object]] { param($x) $x.InternalNumber -eq $id })
            $listedStudent = if ($index -ge 0) { $Student[$index] } else { $null }
            $status = if (-not $current) { 'NotInState' } elseif ($listedStudent) { 'Kept' } else { 'KeptNotListed' }
            $repeaters.Add([pscustomobject]@{
                    PSTypeName     = 'Leerlingenbeheer.Repeater'
                    InternalNumber = $id
                    CurrentClass   = if ($current) { $current.ClassCode } else { $null }
                    ListedClass    = if ($listedStudent) { $listedStudent.ClassCode } else { $null }
                    Status         = $status
                })
            switch ($status) {
                'NotInState' {
                    $warnings.Add("Blijver '$id' staat niet (actief) in de state$(if (-not $listedStudent) { ' en niet in de lijst; genegeerd' } else { '; gewone verwerking volgens de lijst' }).")
                }
                'Kept' {
                    $kept = $listedStudent.PSObject.Copy()
                    $kept.ClassCode = $current.ClassCode
                    $kept.GroupCode = $current.GroupCode
                    $Student[$index] = $kept
                }
                'KeptNotListed' {
                    $warnings.Add("Blijver '$id' staat niet in de lijst; blijft actief in $($current.ClassCode).")
                    $Student += New-Student -InternalNumber $current.InternalNumber -FirstName $current.FirstName -LastName $current.LastName `
                        -ClassCode $current.ClassCode -GroupCode $current.GroupCode -BirthDate $current.BirthDate
                }
            }
        }
    }

    $pending = @($Promotion | Where-Object Status -EQ 'Pending')
    if ($pending) {
        $perClass = ($pending | Group-Object FromClass | Sort-Object Name | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', '
        $warnings.Add("$($pending.Count) leerling(en) wachten op een klaskeuze en blijven voorlopig in hun klas: $perClass.")
    }

    if ($EffectiveDate -and $EffectiveDate.Date -gt [datetime]::Today) {
        $warnings.Add("Ingangsdatum $($EffectiveDate.ToString('yyyy-MM-dd')) ligt in de toekomst; providers zonder ingangsdatum (AD) voeren alles meteen uit.")
    }

    if ($Kind -eq 'JaarOvergang') {
        # Klassen eerst voorzien (idempotent), enkel bij providers die het ondersteunen.
        $classes = $Student.ClassCode | Where-Object { $_ } | Sort-Object -Unique
        foreach ($p in $Provider | Where-Object EnsureClass) {
            foreach ($c in $classes) { Add-PlanItem $p.Name 'EnsureClass' $null $null $c 'Klas voorzien' $null }
        }
    }

    $listed = @{}
    $listedStudents = [Collections.Generic.List[object]]::new()
    foreach ($s in $Student) {
        if ($listed.ContainsKey($s.InternalNumber)) {
            $warnings.Add("Internnummer '$($s.InternalNumber)' staat dubbel in de lijst; eerste telt.")
            continue
        }
        $listed[$s.InternalNumber] = $s
        $listedStudents.Add($s)

        if (-not $usernameOf.ContainsKey($s.InternalNumber)) {
            $name = Get-StudentUsername -Student $s -Existing @($taken) @usernameArgs
            [void]$taken.Add($name)
            $usernameOf[$s.InternalNumber] = $name
        }
        $username = $usernameOf[$s.InternalNumber]

        foreach ($p in $Provider) {
            $account = $byKey["$($p.Name)|$($s.InternalNumber)"]
            if (-not $account) {
                Add-PlanItem $p.Name 'Create' $s.InternalNumber $username $s.ClassCode 'Nieuw account' $s
            }
            elseif (-not $account.Enabled) {
                # Heractivatie = opnieuw aanmaken (saveUser is upsert). Zie docs/decisions.md.
                Add-PlanItem $p.Name 'Create' $s.InternalNumber $account.Username $s.ClassCode 'Heractivatie' $s
            }
            elseif ($account.ClassCode -ne $s.ClassCode) {
                Add-PlanItem $p.Name 'MoveClass' $s.InternalNumber $account.Username $s.ClassCode "Klas $($account.ClassCode) -> $($s.ClassCode)" $s
            }
            elseif ($IncludeNoChange) {
                Add-PlanItem $p.Name 'NoChange' $s.InternalNumber $account.Username $s.ClassCode '' $s
            }
        }
    }

    # Uitschrijven: leerlingen in de state die niet meer in de lijst staan. Ook status Left met nog actief
    # account (eerdere Disable mislukt), zodat een volgende run het herstelt.
    $leavers = [Collections.Generic.List[object]]::new()
    foreach ($s in Get-StateStudent -Database $Database | Where-Object { -not $listed.ContainsKey($_.InternalNumber) }) {
        $planned = $false
        foreach ($p in $Provider) {
            $account = $byKey["$($p.Name)|$($s.InternalNumber)"]
            if ($account -and $account.Enabled) {
                Add-PlanItem $p.Name 'Disable' $s.InternalNumber $account.Username $account.ClassCode 'Niet meer in lijst' $s
                $planned = $true
            }
        }
        if ($planned -or $s.Status -eq 'Active') { $leavers.Add($s) }
    }

    # Veel uitschrijvingen tegelijk wijst eerder op een onvolledige lijst dan op echte vertrekkers.
    $active = @(Get-StateStudent -Database $Database -Status Active).Count
    $leaving = @($leavers | Where-Object Status -EQ 'Active').Count
    if ($active -ge 10 -and $leaving / $active -gt 0.3) {
        $warnings.Add("$leaving van $active actieve leerlingen worden uitgeschreven ($([math]::Round(100 * $leaving / $active))%). Is de lijst volledig?")
    }

    if ($CompareLive) {
        foreach ($p in $Provider) {
            $live = Invoke-ProviderOperation -Provider $p -Operation GetState -Target '*'
            if ($live.Status -ne 'Succeeded') {
                $warnings.Add("[$($p.Name)] GetState mislukt: $($live.Error)")
                continue
            }
            $liveById = @{}
            foreach ($l in @($live.Output)) { if ($l) { $liveById[[string]$l.InternalNumber] = $l } }
            foreach ($a in $accounts | Where-Object Provider -EQ $p.Name) {
                $l = $liveById[$a.InternalNumber]
                if (-not $l) {
                    if ($a.Enabled) { $warnings.Add("[$($p.Name)] Drift: '$($a.InternalNumber)' staat in state maar niet in provider.") }
                    continue
                }
                if ([bool]$l.Enabled -ne $a.Enabled -or $l.ClassCode -ne $a.ClassCode) {
                    $warnings.Add("[$($p.Name)] Drift: '$($a.InternalNumber)' state=$($a.ClassCode)/$($a.Enabled), provider=$($l.ClassCode)/$($l.Enabled).")
                }
                $liveById.Remove($a.InternalNumber)
            }
            foreach ($id in $liveById.Keys) {
                $warnings.Add("[$($p.Name)] Drift: '$id' staat in provider maar niet in state.")
            }
        }
    }

    foreach ($w in $warnings) { Write-Warning $w }

    [pscustomobject]@{
        PSTypeName    = 'Leerlingenbeheer.SyncPlan'
        CreatedAt     = [datetime]::UtcNow
        Kind          = $Kind
        EffectiveDate = $EffectiveDate
        Providers     = @($Provider.Name)
        Students      = $listedStudents.ToArray()
        Leavers       = $leavers.ToArray()
        Items         = $items.ToArray()
        Repeaters     = $repeaters.ToArray()
        Promotions    = @($Promotion)
        Warnings      = $warnings.ToArray()
    }
}
