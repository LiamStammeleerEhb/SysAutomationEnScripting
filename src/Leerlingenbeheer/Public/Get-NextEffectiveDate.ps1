function Get-NextEffectiveDate {
    <#
    .SYNOPSIS
        Standaard ingangsdatum van een jaarovergang: de eerstvolgende 1 september (vandaag telt mee), of die van leerlingen die nog op een klaskeuze wachten. Zie docs/functions.md.
    .PARAMETER Date
        Datum waarvan vertrokken wordt (standaard vandaag).
    .PARAMETER Database
        Pad naar de state-database. Wachten er nog leerlingen op een klaskeuze, dan telt 1 september van hun schooljaar.
    .PARAMETER Config
        Schoolconfig met ClassProgression; enkel samen met -Database.
    .EXAMPLE
        Get-NextEffectiveDate -Date 2026-12-15   # 1 september 2027
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param(
        [datetime]$Date = (Get-Today),

        [string]$Database,

        [hashtable]$Config = @{}
    )

    if ($Database) {
        $pending = Get-PendingPromotion -Database $Database -Config $Config | Select-Object -First 1
        if ($pending) { return [datetime]::new([int]$pending.SchoolYear.Substring(0, 4), 9, 1) }
    }
    $start = [datetime]::new($Date.Year, 9, 1)
    if ($start -lt $Date.Date) { $start.AddYears(1) } else { $start }
}
