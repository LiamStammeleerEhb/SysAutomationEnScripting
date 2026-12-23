function Import-SyncInput {
    <#
    .SYNOPSIS
        Leest alle invoer voor een run (leerlingenlijst of doorschuiven, blijvers, keuzes) en geeft de argumenten voor New-SyncPlan. Zie docs/functions.md.
    .PARAMETER Config
        Resultaat van Import-SchoolConfig.
    .PARAMETER Database
        Pad naar de state-database; wordt aangemaakt of gemigreerd indien nodig.
    .PARAMETER Kind
        Import of JaarOvergang.
    .PARAMETER InputPath
        Leerlingenlijst (.csv of .xlsx). Verplicht bij Import; zonder lijst schuift JaarOvergang door via ClassProgression.
    .PARAMETER EffectiveDate
        Officiële ingangsdatum; verplicht bij JaarOvergang.
    .PARAMETER Repeater
        Internnummers van blijvers (enkel JaarOvergang).
    .PARAMETER RepeaterPath
        CSV met blijvers; wordt samengevoegd met -Repeater.
    .PARAMETER ChoicePath
        CSV met klaskeuzes (enkel JaarOvergang zonder -InputPath).
    .PARAMETER Choice
        Beslissingen per leerling als objecten (zoals uit Import-ClassChoiceList); gaan voor op -ChoicePath en -RepeaterPath.
    .PARAMETER ClassDecision
        Beslissing per klas (klascode -> klas, BLIJVER, ONZEKER of UITSCHRIJVEN) voor wie in die klas zelf geen beslissing heeft en nog niet verwerkt is.
    .PARAMETER Full
        De lijst bevat alle leerlingen van de school (enkel Import): wie er niet in staat, wordt uitgeschreven. Zonder blijft die zoals hij is.
    .PARAMETER Answer
        Antwoorden op vragen over wie wie is: rijnummer -> eigen nummer, of NIEUW. Open vragen geven een fout met Data['Questions'].
    .EXAMPLE
        $in = Import-SyncInput -Config $config -Database $db -InputPath ./in/lijst.csv
        $planArgs = $in.PlanArguments
        New-SyncPlan -Database $db -Provider $providers -Config $config @planArgs
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.SyncInput')]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [string]$Database,

        [ValidateSet('Import', 'JaarOvergang')]
        [string]$Kind = 'Import',

        [string]$InputPath,

        [Nullable[datetime]]$EffectiveDate,

        [string[]]$Repeater,

        [string]$RepeaterPath,

        [string]$ChoicePath,

        [PSTypeName('Leerlingenbeheer.ClassChoice')]
        [object[]]$Choice = @(),

        [hashtable]$ClassDecision = @{},

        [switch]$Full,

        [hashtable]$Answer = @{}
    )

    if (-not $InputPath -and $Kind -ne 'JaarOvergang') { throw '-InputPath is verplicht (behalve bij -JaarOvergang).' }
    if ($ChoicePath -and ($InputPath -or $Kind -ne 'JaarOvergang')) { throw '-ChoicePath enkel bij -JaarOvergang zonder -InputPath.' }
    if (($Choice -or $ClassDecision.Count) -and ($InputPath -or $Kind -ne 'JaarOvergang')) { throw '-Choice en -ClassDecision enkel bij -JaarOvergang zonder -InputPath.' }
    if ($Full -and $Kind -ne 'Import') { throw '-Full kan enkel bij een gewone import.' }
    if ($Kind -eq 'JaarOvergang' -and -not $EffectiveDate) { throw 'Jaarovergang vereist -EffectiveDate.' }

    if ($RepeaterPath) { $Repeater = @($Repeater) + @(Import-RepeaterList -Path $RepeaterPath -ColumnMap $Config.ColumnMap) }
    $Repeater = @($Repeater | Where-Object { $_ })
    if ($Repeater -and $Kind -ne 'JaarOvergang') { throw 'Blijvers enkel bij -JaarOvergang.' }

    $Database = Initialize-StateDatabase -Path $Database
    $promotions = @()
    $matched = @()
    # Blijvers- en keuzelijsten mogen ons nummer of het nummer uit de leerlingenlijst bevatten.
    $ownNumber = @{}
    foreach ($s in Get-StateStudent -Database $Database) { if ($s.ListNumber) { $ownNumber[$s.ListNumber] = $s.InternalNumber } }
    foreach ($s in Get-StateStudent -Database $Database) { $ownNumber[$s.InternalNumber] = $s.InternalNumber }
    if ($InputPath) {
        $students = @(Import-StudentList -Path $InputPath -ColumnMap $Config.ColumnMap -ErrorAction SilentlyContinue -ErrorVariable rowErrors)
        if ($rowErrors) {
            # Ongeldige rijen zouden met -Full als uitschrijving gepland worden, en anders stil ontbreken: liever stoppen.
            $exception = [IO.InvalidDataException]::new("$(@($rowErrors).Count) ongeldige rij(en) in '$InputPath'; corrigeer de lijst.")
            $exception.Data['RowErrors'] = [string[]]@($rowErrors | ForEach-Object { "$_" })
            throw $exception
        }
        if (-not $students) { throw "Geen leerlingen in '$InputPath'." }

        $identity = Resolve-StudentIdentity -Student $students -Database $Database -Answer $Answer
        foreach ($warning in $identity.Warnings) { Write-Warning $warning }
        if ($identity.Errors) {
            $exception = [IO.InvalidDataException]::new("$($identity.Errors.Count) onduidelijke rij(en) in '$InputPath'; corrigeer de lijst.")
            $exception.Data['RowErrors'] = [string[]]$identity.Errors
            throw $exception
        }
        if ($identity.Questions) {
            $exception = [InvalidOperationException]::new("$($identity.Questions.Count) leerling(en) in '$InputPath' lijken op iemand die al bestaat.")
            $exception.Data['Questions'] = [object[]]$identity.Questions
            throw $exception
        }
        $students = $identity.Students
        $matched = $identity.Matches
        foreach ($s in $students) { if ($s.ListNumber -and -not $ownNumber.ContainsKey($s.ListNumber)) { $ownNumber[$s.ListNumber] = $s.InternalNumber } }
        $Repeater = @($Repeater | ForEach-Object { if ($ownNumber[$_]) { $ownNumber[$_] } else { $_ } })
    }
    else {
        # Doorschuiven via de klasmapping; blijvers zitten in de promoties, niet meer via -Repeater op het plan.
        # Voorrang: eigen beslissing, dan de lijsten, dan de beslissing voor de hele klas.
        $schoolYear = Get-SchoolYear $EffectiveDate
        $Repeater = @($Repeater | ForEach-Object { if ($ownNumber[$_]) { $ownNumber[$_] } else { $_ } })
        $chosenIds = @($Choice | ForEach-Object InternalNumber)
        $Repeater = @($Repeater | Where-Object { $_ -notin $chosenIds })
        $choices = @($Choice)
        if ($ChoicePath) { $choices += @(Import-ClassChoiceList -Path $ChoicePath -ColumnMap $Config.ColumnMap | ForEach-Object { if ($ownNumber[$_.InternalNumber]) { $_.InternalNumber = $ownNumber[$_.InternalNumber] }; $_ } | Where-Object { $_.InternalNumber -notin $chosenIds }) }
        if ($ClassDecision.Count) {
            $decided = [Collections.Generic.HashSet[string]]::new([string[]]@(@($choices | ForEach-Object InternalNumber) + $Repeater + @(Get-StatePromotion -Database $Database -SchoolYear $schoolYear | ForEach-Object InternalNumber)))
            $choices += @(Get-StateStudent -Database $Database -Status Active | Where-Object { $ClassDecision[$_.ClassCode] -and -not $decided.Contains($_.InternalNumber) } | ForEach-Object {
                    [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = $_.InternalNumber; ClassCode = $ClassDecision[$_.ClassCode] }
                })
        }
        $promotions = @(Get-PromotedStudent -Database $Database -Config $Config -SchoolYear $schoolYear -Choice $choices -Repeater $Repeater)
        if (-not $promotions) { throw 'Geen actieve leerlingen in de state.' }
        $students = @($promotions | Where-Object Student | Select-Object -ExpandProperty Student)
        $Repeater = @()
    }

    $planArgs = @{ Student = $students; Kind = $Kind }
    if ($Full) { $planArgs.Full = $true }
    if ($EffectiveDate) { $planArgs.EffectiveDate = $EffectiveDate }
    if ($Repeater) { $planArgs.Repeater = $Repeater }
    if ($promotions) { $planArgs.Promotion = $promotions }

    [pscustomobject]@{
        PSTypeName    = 'Leerlingenbeheer.SyncInput'
        Students      = $students
        Promotions    = $promotions
        Matches       = $matched
        PlanArguments = $planArgs
    }
}
