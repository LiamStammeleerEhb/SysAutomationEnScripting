function New-SyncPlan {
    <#
    .SYNOPSIS
        Vergelijkt een leerlingenlijst met de state en bouwt een plan per (leerling, provider). Wijzigt niets. Zie docs/functions.md.
    .PARAMETER Student
        Leerlingen met hun eigen nummer (Import-SyncInput). Wie ontbreekt, blijft zoals hij is, behalve met -Full of bij een jaarovergang.
    .PARAMETER Provider
        Providers waarvoor gepland wordt (Initialize-AccountProvider).
    .PARAMETER Config
        Schoolconfig; gebruikt worden Username (Format, MaxLength) en ClassProgression (waarschuwingen).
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
    .PARAMETER InternalNumber
        Enkel deze leerlingen plannen. Alle anderen blijven volledig buiten het plan, ook met openstaande acties; ontbreken in de lijst betekent dan enkel voor hen uitschrijven.
    .PARAMETER Full
        De lijst bevat alle leerlingen van de school (enkel Import): wie er niet in staat, wordt uitgeschreven. Zonder blijft die zoals hij is.
    .PARAMETER Database
        Pad naar de state-database (bron van het plan).
    .EXAMPLE
        $planArgs = (Import-SyncInput -Config $config -Database $db -InputPath ./in/lijst.csv).PlanArguments
        $plan = New-SyncPlan -Database $db -Provider $providers -Config $config @planArgs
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
        [object[]]$Promotion = @(),

        [string[]]$InternalNumber,

        [switch]$Full
    )

    # Plannen wijzigt niets. Een geërfde -WhatIf zou o.a. 'ForEach-Object <eigenschap>' overslaan en het plan onvolledig maken.
    $WhatIfPreference = $false

    if ($Kind -eq 'JaarOvergang' -and -not $EffectiveDate) { throw 'Jaarovergang vereist -EffectiveDate.' }
    $Repeater = @($Repeater | Where-Object { $_ -and "$_".Trim() } | ForEach-Object { "$_".Trim() } | Sort-Object -Unique)
    if ($Repeater -and $Kind -ne 'JaarOvergang') { throw 'Blijvers (-Repeater) enkel bij -Kind JaarOvergang.' }
    if ($Promotion -and $Kind -ne 'JaarOvergang') { throw 'Doorschuiven (-Promotion) enkel bij -Kind JaarOvergang.' }

    if ($Full -and $Kind -ne 'Import') { throw '-Full kan enkel bij -Kind Import.' }
    if (@($Student | Where-Object { -not $_.InternalNumber })) { throw 'Leerling zonder internnummer; lees de lijst met Import-SyncInput.' }

    $scope = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($id in $InternalNumber) { if ("$id".Trim()) { [void]$scope.Add("$id".Trim()) } }
    if ($PSBoundParameters.ContainsKey('InternalNumber') -and -not $scope.Count) { throw '-InternalNumber is leeg.' }   # nooit stil terugvallen op iedereen
    if ($scope.Count) {
        if ($Repeater) { throw '-Repeater en -InternalNumber gaan niet samen.' }
        $Student = @($Student | Where-Object { $scope.Contains($_.InternalNumber) })
        $Promotion = @($Promotion | Where-Object { $scope.Contains($_.InternalNumber) })
    }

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

    $stateStudents = @(Get-StateStudent -Database $Database)
    $stateById = @{}
    foreach ($s in $stateStudents) { $stateById[$s.InternalNumber] = $s }
    # Leerlingen die nieuw zijn of van klas of status wijzigen, ook zonder actie op een platform.
    # Een nieuwe blijver houdt zijn klas, maar de beslissing moet wel bewaard worden.
    # Zo ook wie voor het eerst als 'nog niet beslist' geregistreerd wordt.
    $stateChanges = @($Promotion | Where-Object Status -EQ 'Repeated').Count
    $undecided = @($Promotion | Where-Object Status -EQ 'Pending')
    if ($undecided) {
        $registered = @(Get-StatePromotion -Database $Database -SchoolYear $undecided[0].SchoolYear | ForEach-Object InternalNumber)
        $stateChanges += @($undecided | Where-Object { $_.InternalNumber -notin $registered }).Count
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
        foreach ($s in $stateStudents | Where-Object Status -EQ 'Active') { $activeById[$s.InternalNumber] = $s }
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

    $immediate = @($Provider | Where-Object NoEffectiveDate | Select-Object -ExpandProperty Name)
    if ($immediate -and $EffectiveDate -and $EffectiveDate.Date -gt (Get-Today)) {
        $warnings.Add("Ingangsdatum $($EffectiveDate.ToString('yyyy-MM-dd')) ligt in de toekomst, maar $($immediate -join ' en ') voert alles meteen uit (kent geen ingangsdatum).")
    }

    if ($Kind -eq 'JaarOvergang') {
        # Klassen eerst voorzien (idempotent), enkel bij providers die het ondersteunen.
        $classes = $Student | ForEach-Object ClassCode | Where-Object { $_ } | Sort-Object -Unique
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
        $known = $stateById[$s.InternalNumber]
        if (-not $known -or $known.Status -ne 'Active' -or $known.ClassCode -ne $s.ClassCode) { $stateChanges++ }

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

    # Uitschrijven: leerlingen in de state die niet in de lijst staan. Bij een import enkel met -Full: een vergeten
    # klas mag nooit vanzelf accounts uitschakelen. Status Left met nog actief account (eerdere Disable mislukt)
    # gaat altijd mee: dat uitschrijven was al beslist, een volgende run herstelt het.
    $leaveMissing = $Full -or $Kind -ne 'Import'
    $notListed = 0
    $leavers = [Collections.Generic.List[object]]::new()
    $leaveReason = if ($Kind -eq 'Manual') { 'Manueel uitgeschreven' } else { 'Niet meer in lijst' }
    foreach ($s in $stateStudents | Where-Object { -not $listed.ContainsKey($_.InternalNumber) -and (-not $scope.Count -or $scope.Contains($_.InternalNumber)) }) {
        if ($s.Status -eq 'Active' -and -not $leaveMissing) { $notListed++; continue }
        $planned = $false
        foreach ($p in $Provider) {
            $account = $byKey["$($p.Name)|$($s.InternalNumber)"]
            if ($account -and $account.Enabled) {
                Add-PlanItem $p.Name 'Disable' $s.InternalNumber $account.Username $account.ClassCode $leaveReason $s
                $planned = $true
            }
        }
        if ($planned -or $s.Status -eq 'Active') { $leavers.Add($s) }
    }

    # Veel uitschrijvingen tegelijk wijst eerder op een onvolledige lijst dan op echte vertrekkers.
    $activeStudents = @($stateStudents | Where-Object Status -EQ 'Active')
    $activeLeavers = @($leavers | Where-Object Status -EQ 'Active')
    $stateChanges += $activeLeavers.Count
    $progression = if ($Config['ClassProgression'] -is [hashtable]) { $Config['ClassProgression'] } else { @{} }
    $massDisable = $false
    if (-not $scope.Count -and $activeLeavers) {
        $active = $activeStudents.Count
        $leaving = $activeLeavers.Count
        $share = $leaving / $active
        # Onder de 10 leerlingen zegt 30% weinig: daar pas als de meesten vertrekken. Doorschuiven via de mapping vertrekt niet van een lijst.
        if (($active -ge 10 -and $share -gt 0.3) -or ($share -gt 0.5 -and -not $Promotion)) {
            $massDisable = $true   # Invoke-SyncPlan weigert dit zonder -AllowMassDisable
            $warnings.Add("$leaving van $active actieve leerlingen worden uitgeschreven ($([math]::Round(100 * $share))%). Is de lijst volledig?")
        }

        # Een volledige klas die verdwijnt is meestal een vergeten klas, behalve laatstejaars bij de jaarovergang.
        $graduated = [Collections.Generic.HashSet[string]]::new([string[]]@($Promotion | Where-Object Status -EQ 'Graduated' | Select-Object -ExpandProperty InternalNumber))
        $gone = foreach ($class in $activeLeavers | Where-Object { -not $graduated.Contains($_.InternalNumber) } | Group-Object ClassCode | Sort-Object Name) {
            $finalYear = $Kind -eq 'JaarOvergang' -and $progression.ContainsKey($class.Name) -and -not (Get-ClassTarget -Config $Config -ClassCode $class.Name)
            if ($class.Count -ge 2 -and -not $finalYear -and $class.Count -eq @($activeStudents | Where-Object ClassCode -EQ $class.Name).Count) { "$($class.Name) ($($class.Count))" }
        }
        if ($gone) { $warnings.Add("Alle leerlingen van deze klassen worden uitgeschreven: $(@($gone) -join ', '). Ontbreken die klassen in de lijst?") }
    }

    # Een onbekende klas is vaak een tikfout. Zonder mapping is er niets om mee te vergelijken.
    if ($progression.Count) {
        $knownClasses = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($class in @($progression.Keys) + @($progression.Values | ForEach-Object { $_ }) + @($stateStudents | Select-Object -ExpandProperty ClassCode)) { if ($class) { [void]$knownClasses.Add($class.Trim()) } }
        $unknown = @($listedStudents | Where-Object { -not $knownClasses.Contains($_.ClassCode) } | Group-Object ClassCode | Sort-Object Name | ForEach-Object { "$($_.Name) ($($_.Count))" })
        if ($unknown) { $warnings.Add("Onbekende klassen: $($unknown -join ', '). Ze staan niet in ClassProgression en er zitten nog geen leerlingen in. Tikfout, of nog toe te voegen aan de configuratie?") }
    }

    if ($CompareLive) {
        foreach ($p in $Provider) {
            $live = Invoke-ProviderOperation -Provider $p -Operation GetState -Target '*'
            if ($live.Status -ne 'Succeeded') {
                $warnings.Add("[$($p.Name)] GetState mislukt: $($live.Error)")
                continue
            }
            $liveById = @{}
            foreach ($l in @($live.Output) | Where-Object { $_ }) {
                $key = if ($l.PSObject.Properties['ExternalId'] -and $l.ExternalId) { $l.ExternalId } else { $l.InternalNumber }
                $liveById["$key"] = $l
            }
            $idByName = @{}   # enkel voor accounts waarvan het ID nog niet gekend is
            foreach ($key in $liveById.Keys) { if ("$($liveById[$key].Username)") { $idByName["$($liveById[$key].Username)"] = $key } }
            foreach ($a in $accounts | Where-Object { $_.Provider -eq $p.Name -and (-not $scope.Count -or $scope.Contains($_.InternalNumber)) }) {
                $key = if ($a.ExternalId) { $a.ExternalId } else { "$($idByName[$a.Username])" }
                $l = $liveById[$key]
                if (-not $l) {
                    if ($a.Enabled) { $warnings.Add("[$($p.Name)] Drift: '$($a.InternalNumber)' staat in state maar niet in provider.") }
                    continue
                }
                if ([bool]$l.Enabled -ne $a.Enabled -or $l.ClassCode -ne $a.ClassCode) {
                    $warnings.Add("[$($p.Name)] Drift: '$($a.InternalNumber)' state=$($a.ClassCode)/$($a.Enabled), provider=$($l.ClassCode)/$($l.Enabled).")
                }
                $liveById.Remove($key)
            }
            if ($liveById.Count -and -not $scope.Count) {
                $names = @($liveById.GetEnumerator() | ForEach-Object { if ("$($_.Value.Username)") { $_.Value.Username } else { $_.Key } } | Sort-Object)
                $warnings.Add("[$($p.Name)] Drift: $($names.Count) account(s) in provider maar niet in state: $(($names | Select-Object -First 10) -join ', ')$(if ($names.Count -gt 10) { ', ...' }).")
            }
        }
    }

    foreach ($w in $warnings) { Write-Warning $w }

    [pscustomobject]@{
        PSTypeName    = 'Leerlingenbeheer.SyncPlan'
        CreatedAt     = [datetime]::UtcNow
        Kind          = $Kind
        Full          = [bool]$Full
        NotListed     = $notListed   # actief, niet in de lijst en niet uitgeschreven (import zonder -Full)
        NewNumbers    = @($listedStudents | Where-Object { -not $stateById.ContainsKey($_.InternalNumber) } | ForEach-Object InternalNumber)
        Scoped        = [bool]$scope.Count   # enkel bepaalde leerlingen (-InternalNumber)
        EffectiveDate = $EffectiveDate
        Providers     = @($Provider.Name)
        Students      = $listedStudents.ToArray()
        Leavers       = $leavers.ToArray()
        Items         = $items.ToArray()
        StateChanges  = $stateChanges
        Repeaters     = $repeaters.ToArray()
        Promotions    = @($Promotion)
        MassDisable   = $massDisable
        Warnings      = $warnings.ToArray()
    }
}
