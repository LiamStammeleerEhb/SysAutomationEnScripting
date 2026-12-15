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

        [string]$ChoicePath
    )

    if (-not $InputPath -and $Kind -ne 'JaarOvergang') { throw '-InputPath is verplicht (behalve bij -JaarOvergang).' }
    if ($ChoicePath -and ($InputPath -or $Kind -ne 'JaarOvergang')) { throw '-ChoicePath enkel bij -JaarOvergang zonder -InputPath.' }
    if ($Kind -eq 'JaarOvergang' -and -not $EffectiveDate) { throw 'Jaarovergang vereist -EffectiveDate.' }

    if ($RepeaterPath) { $Repeater = @($Repeater) + @(Import-RepeaterList -Path $RepeaterPath -ColumnMap $Config.ColumnMap) }
    $Repeater = @($Repeater | Where-Object { $_ })
    if ($Repeater -and $Kind -ne 'JaarOvergang') { throw 'Blijvers enkel bij -JaarOvergang.' }

    $Database = Initialize-StateDatabase -Path $Database
    $promotions = @()
    if ($InputPath) {
        $students = @(Import-StudentList -Path $InputPath -ColumnMap $Config.ColumnMap -ErrorAction SilentlyContinue -ErrorVariable rowErrors)
        if ($rowErrors) {
            # Ongeldige rijen zouden als uitschrijving gepland worden: liever stoppen.
            $exception = [IO.InvalidDataException]::new("$(@($rowErrors).Count) ongeldige rij(en) in '$InputPath'; corrigeer de lijst.")
            $exception.Data['RowErrors'] = [string[]]@($rowErrors | ForEach-Object { "$_" })
            throw $exception
        }
        if (-not $students) { throw "Geen leerlingen in '$InputPath'." }
    }
    else {
        # Doorschuiven via de klasmapping; blijvers zitten in de promoties, niet meer via -Repeater op het plan.
        $choices = if ($ChoicePath) { @(Import-ClassChoiceList -Path $ChoicePath -ColumnMap $Config.ColumnMap) } else { @() }
        $promotions = @(Get-PromotedStudent -Database $Database -Config $Config -SchoolYear (Get-SchoolYear $EffectiveDate) -Choice $choices -Repeater $Repeater)
        if (-not $promotions) { throw 'Geen actieve leerlingen in de state.' }
        $students = @($promotions | Where-Object Student | Select-Object -ExpandProperty Student)
        $Repeater = @()
    }

    $planArgs = @{ Student = $students; Kind = $Kind }
    if ($EffectiveDate) { $planArgs.EffectiveDate = $EffectiveDate }
    if ($Repeater) { $planArgs.Repeater = $Repeater }
    if ($promotions) { $planArgs.Promotion = $promotions }

    [pscustomobject]@{
        PSTypeName    = 'Leerlingenbeheer.SyncInput'
        Students      = $students
        Promotions    = $promotions
        PlanArguments = $planArgs
    }
}
