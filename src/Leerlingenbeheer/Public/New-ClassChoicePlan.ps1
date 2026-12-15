function New-ClassChoicePlan {
    <#
    .SYNOPSIS
        Plan (Kind JaarOvergang) dat enkel de klaskeuzes van wachtende leerlingen verwerkt, voor het schooljaar waarin ze wachten. Wijzigt niets. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Provider
        Providers uit Initialize-AccountProvider.
    .PARAMETER Config
        Schoolconfig met ClassProgression.
    .PARAMETER Choice
        Keuzes (Import-ClassChoiceList). Enkel voor leerlingen uit Get-PendingPromotion; wie ontbreekt, blijft wachten.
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

        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.ClassChoice')]
        [object[]]$Choice
    )

    $pending = @{}
    foreach ($p in Get-PendingPromotion -Database $Database -Config $Config) { $pending[$p.InternalNumber] = $p }
    $unknown = @($Choice.InternalNumber | Where-Object { -not $pending.ContainsKey($_) })
    if ($unknown) { throw "$(($unknown | ForEach-Object { "'$_'" }) -join ', ') wacht niet (meer) op een klaskeuze." }

    $ids = [string[]]@($Choice.InternalNumber | Sort-Object -Unique)
    $schoolYear = $pending[$ids[0]].SchoolYear   # alle wachtenden horen bij hetzelfde (laatste) schooljaar
    $promotions = @(Get-PromotedStudent -Database $Database -Config $Config -SchoolYear $schoolYear -Choice $Choice -InternalNumber $ids)
    $plan = New-SyncPlan -Student @($promotions.Student) -InternalNumber $ids -Database $Database -Provider $Provider -Config $Config `
        -Kind JaarOvergang -EffectiveDate ([datetime]::new([int]$schoolYear.Substring(0, 4), 9, 1)) -Promotion $promotions -WarningAction SilentlyContinue
    $plan.Warnings = @(Get-ManualChangeWarning) + $plan.Warnings
    foreach ($w in $plan.Warnings) { Write-Warning $w }
    $plan
}
