function New-ClassChoicePlan {
    <#
    .SYNOPSIS
        Plan (Kind JaarOvergang) dat enkel de beslissingen (klas of blijven zitten) voor wachtende leerlingen verwerkt, voor het schooljaar waarin ze wachten. Wijzigt niets. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Provider
        Providers uit Initialize-AccountProvider.
    .PARAMETER Config
        Schoolconfig met ClassProgression.
    .PARAMETER Choice
        Beslissingen (Import-ClassChoiceList; ook BLIJVER, en UITSCHRIJVEN voor laatstejaars). Enkel voor leerlingen uit Get-PendingPromotion; wie ontbreekt, blijft wachten.
    .PARAMETER Repeater
        Internnummers van wachtenden die blijven zitten: ze houden hun klas en wachten niet meer.
    .EXAMPLE
        New-ClassChoicePlan -Database $db -Provider $providers -Config $config -Choice (Import-ClassChoiceList ./in/keuzes.csv)
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een planobject in het geheugen.')]
    [OutputType('Leerlingenbeheer.SyncPlan')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.Provider')]
        [object[]]$Provider,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [PSTypeName('Leerlingenbeheer.ClassChoice')]
        [object[]]$Choice = @(),

        [string[]]$Repeater = @()
    )

    $pending = @{}
    foreach ($p in Get-PendingPromotion -Database $Database -Config $Config) { $pending[$p.InternalNumber] = $p }
    $Repeater = @($Repeater | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
    $ids = [string[]]@(@($Choice | ForEach-Object { $_.InternalNumber }) + $Repeater | Sort-Object -Unique)
    if (-not $ids) { throw 'Geef minstens één klaskeuze (-Choice) of blijver (-Repeater).' }
    $unknown = @($ids | Where-Object { -not $pending.ContainsKey($_) })
    if ($unknown) { throw "$(($unknown | ForEach-Object { "'$_'" }) -join ', ') wacht niet (meer) op een klaskeuze." }

    $schoolYear = $pending[$ids[0]].SchoolYear   # alle wachtenden horen bij hetzelfde (laatste) schooljaar
    $promotions = @(Get-PromotedStudent -Database $Database -Config $Config -SchoolYear $schoolYear -Choice $Choice -Repeater $Repeater -InternalNumber $ids)
    $plan = New-SyncPlan -Student @($promotions | Where-Object Student | ForEach-Object Student) -InternalNumber $ids -Database $Database -Provider $Provider -Config $Config `
        -Kind JaarOvergang -EffectiveDate ([datetime]::new([int]$schoolYear.Substring(0, 4), 9, 1)) -Promotion $promotions -WarningAction SilentlyContinue
    $plan.Warnings = @(Get-ManualChangeWarning) + $plan.Warnings
    foreach ($w in $plan.Warnings) { Write-Warning $w }
    $plan
}
