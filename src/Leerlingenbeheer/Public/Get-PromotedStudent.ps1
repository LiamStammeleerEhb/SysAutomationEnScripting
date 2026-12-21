function Get-PromotedStudent {
    <#
    .SYNOPSIS
        Schuift de actieve leerlingen uit de state door volgens Config.ClassProgression. Wijzigt niets. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Config
        Schoolconfig met ClassProgression.
    .PARAMETER SchoolYear
        Schooljaar waarnaar doorgeschoven wordt (bv. 2027-2028). Wie al doorgeschoven is voor dit jaar, wordt niet opnieuw doorgeschoven.
    .PARAMETER Choice
        Beslissing per leerling (Import-ClassChoiceList): een klas, BLIJVER, ONZEKER (blijft wachten) of UITSCHRIJVEN (enkel laatstejaars).
    .PARAMETER Repeater
        Internnummers van blijvers: ze houden hun huidige klas.
    .PARAMETER InternalNumber
        Enkel deze leerlingen; fouten en waarschuwingen over anderen blijven weg. Leeg = alle actieve leerlingen.
    .EXAMPLE
        Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice (Import-ClassChoiceList ./in/keuzes.csv) |
            Group-Object Status
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.Promotion')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [ValidatePattern('^\d{4}-\d{4}$')]
        [string]$SchoolYear,

        [PSTypeName('Leerlingenbeheer.ClassChoice')]
        [object[]]$Choice = @(),

        [string[]]$Repeater = @(),

        [string[]]$InternalNumber = @()
    )

    $progression = $Config['ClassProgression']
    if ($progression -isnot [hashtable] -or -not $progression.Count) { throw 'Config mist ClassProgression (klasmapping voor de jaarovergang).' }

    $latest = Get-LatestSchoolYear -Database $Database
    if ($latest -and $SchoolYear -lt $latest) {
        throw "Schooljaar $SchoolYear kan niet: leerlingen zijn al verwerkt voor $latest. Controleer de ingangsdatum. Was $latest een vergissing, zet die run dan eerst terug met Undo-Promotion."
    }

    $done = @{}
    foreach ($p in Get-StatePromotion -Database $Database -SchoolYear $SchoolYear) { $done[$p.InternalNumber] = $p }
    $choiceOf = @{}
    $repeaters = [Collections.Generic.HashSet[string]]::new()
    foreach ($r in $Repeater) { if ("$r".Trim()) { [void]$repeaters.Add("$r".Trim()) } }

    foreach ($c in $Choice) {
        if ($c.ClassCode -eq 'BLIJVER') { [void]$repeaters.Add($c.InternalNumber) } else { $choiceOf[$c.InternalNumber] = $c.ClassCode }
    }

    $students = @(Get-StateStudent -Database $Database -Status Active | Where-Object { -not $InternalNumber -or $_.InternalNumber -in $InternalNumber })
    $activeIds = [Collections.Generic.HashSet[string]]::new([string[]]@($students | Select-Object -ExpandProperty InternalNumber))
    foreach ($id in $choiceOf.Keys | Where-Object { -not $activeIds.Contains($_) }) { Write-Warning "Keuze voor '$id' genegeerd: geen actieve leerling." }
    foreach ($id in $repeaters | Where-Object { -not $activeIds.Contains($_) }) { Write-Warning "Blijver '$id' genegeerd: geen actieve leerling." }

    $errors = [Collections.Generic.List[string]]::new()
    $unmapped = @{}
    $late = [Collections.Generic.List[string]]::new()
    $result = [Collections.Generic.List[object]]::new()

    function Add-Promotion($S, $From, $To, $Status, $ClassCode) {
        $student = $null
        if ($ClassCode) {
            # Groep volgt de klas niet: na doorschuiven leeg (geen provider gebruikt ze). Blijvers houden hun groep.
            $group = if ($ClassCode -eq $S.ClassCode) { $S.GroupCode } else { '' }
            $student = New-Student -InternalNumber $S.InternalNumber -FirstName $S.FirstName -LastName $S.LastName `
                -ClassCode $ClassCode -GroupCode $group -BirthDate $S.BirthDate
        }
        $result.Add([pscustomobject]@{
                PSTypeName     = 'Leerlingenbeheer.Promotion'
                InternalNumber = $S.InternalNumber
                SchoolYear     = $SchoolYear
                FromClass      = $From
                ToClass        = $To
                Status         = $Status
                Student        = $student
            })
    }

    foreach ($s in $students) {
        $id = $s.InternalNumber
        $chosen = $choiceOf[$id]
        $previous = $done[$id]

        if ($previous -and $previous.Status -ne 'Pending') {
            if ($chosen -and $chosen -ne $s.ClassCode) {
                Write-Warning "Keuze $chosen voor '$id' genegeerd: al verwerkt voor $SchoolYear ($($previous.Status), nu $($s.ClassCode))."
            }
            Add-Promotion $s $previous.FromClass $s.ClassCode 'AlreadyDone' $s.ClassCode
            continue
        }
        if ($repeaters.Contains($id)) {
            if ($chosen) { Write-Warning "Keuze $chosen voor '$id' genegeerd: blijver." }
            Add-Promotion $s $s.ClassCode $s.ClassCode 'Repeated' $s.ClassCode
            continue
        }
        # Wie wachtte, schuift nooit vanzelf door: enkel met een beslissing, of als de klas intussen al een doelklas is.
        if ($previous) {
            if ($s.ClassCode -ne $previous.FromClass -and $s.ClassCode -in @(Get-ClassTarget -Config $Config -ClassCode $previous.FromClass)) {
                if ($chosen -and $chosen -ne $s.ClassCode) { Write-Warning "Keuze $chosen voor '$id' genegeerd: zit al in $($s.ClassCode)." }
                Add-Promotion $s $previous.FromClass $s.ClassCode 'AlreadyDone' $s.ClassCode
                continue
            }
            if (-not $chosen) { $chosen = 'ONZEKER' }
        }
        # De jaarovergang is al gebeurd en deze leerling kwam er nadien bij: zit wellicht al in de juiste klas.
        elseif ($done.Count -and -not $chosen) {
            $late.Add("$id ($($s.ClassCode))")
            $chosen = 'ONZEKER'
        }
        if ($chosen -eq 'ONZEKER') {
            Add-Promotion $s $(if ($previous) { $previous.FromClass } else { $s.ClassCode }) $null 'Pending' $s.ClassCode
            continue
        }
        if (-not $progression.ContainsKey($s.ClassCode)) {
            $unmapped[$s.ClassCode] = 1 + [int]$unmapped[$s.ClassCode]
            continue
        }

        $targets = @(Get-ClassTarget -Config $Config -ClassCode $s.ClassCode)
        if (-not $targets) {
            if ($chosen -and $chosen -ne 'UITSCHRIJVEN') { $errors.Add("Keuze $chosen voor '$id': $($s.ClassCode) is een laatste jaar.") }
            Add-Promotion $s $s.ClassCode $null 'Graduated' $null
        }
        elseif ($chosen -eq 'UITSCHRIJVEN') {
            $errors.Add("Keuze UITSCHRIJVEN voor '$id' kan enkel in een laatste jaar; $($s.ClassCode) gaat naar $($targets -join ' of ').")
        }
        elseif ($chosen) {
            if ($chosen -notin $targets) { $errors.Add("Keuze $chosen voor '$id' ongeldig: $($s.ClassCode) gaat naar $($targets -join ' of ').") }
            Add-Promotion $s $s.ClassCode $chosen 'Promoted' $chosen
        }
        elseif ($targets.Count -eq 1) {
            Add-Promotion $s $s.ClassCode $targets[0] 'Promoted' $targets[0]
        }
        else {
            # Keuze ontbreekt: blijft voorlopig in de huidige klas en actief.
            Add-Promotion $s $s.ClassCode $null 'Pending' $s.ClassCode
        }
    }

    if ($unmapped.Count) {
        $list = ($unmapped.Keys | Sort-Object | ForEach-Object { "$_ ($($unmapped[$_]))" }) -join ', '
        $errors.Insert(0, "Klassen niet in ClassProgression: $list.")
    }
    if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
    if ($late.Count) {
        Write-Warning "$($late.Count) leerling(en) kwamen erbij na de jaarovergang naar $SchoolYear en schuiven niet vanzelf door: $($late -join ', '). Kies BLIJVER als ze al in hun klas voor $SchoolYear zitten."
    }

    # Vóór 1 juni loopt het laatst verwerkte schooljaar nog: dan is een later schooljaar meestal een verkeerde datum.
    if ($latest -and $SchoolYear -gt $latest -and (Get-Today) -lt [datetime]::new([int]$latest.Substring(5), 6, 1)) {
        $earlier = @{}
        foreach ($p in Get-StatePromotion -Database $Database -SchoolYear $latest) { $earlier[$p.InternalNumber] = $p.Status }
        $again = @($result | Where-Object { $_.Status -eq 'Promoted' -and $earlier[$_.InternalNumber] -in 'Promoted', 'Repeated' }).Count
        $leaving = @($result | Where-Object Status -EQ 'Graduated').Count
        $waiting = @(Get-PendingPromotion -Database $Database -Config $Config).Count
        Write-Warning ("Schooljaar $latest loopt nog en is al verwerkt. Deze jaarovergang naar $SchoolYear schuift $again leerling(en) opnieuw door; $leaving leerling(en) worden uitgeschreven." +
            $(if ($waiting) { " $waiting leerling(en) wachten nog op een klaskeuze voor $latest." }) + ' Klopt de ingangsdatum?')
    }

    $result.ToArray()
}
