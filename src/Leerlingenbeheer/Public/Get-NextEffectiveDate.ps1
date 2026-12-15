function Get-NextEffectiveDate {
    <#
    .SYNOPSIS
        Standaard ingangsdatum van een jaarovergang: de eerstvolgende 1 september (vandaag telt mee). Zie docs/functions.md.
    .PARAMETER Date
        Datum waarvan vertrokken wordt (standaard vandaag).
    .EXAMPLE
        Get-NextEffectiveDate -Date 2026-12-15   # 1 september 2027
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param(
        [datetime]$Date = [datetime]::Today
    )

    $start = [datetime]::new($Date.Year, 9, 1)
    if ($start -lt $Date.Date) { $start.AddYears(1) } else { $start }
}
