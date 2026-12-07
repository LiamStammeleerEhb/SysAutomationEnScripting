function Get-SchoolYear {
    <#
    .SYNOPSIS
        Schooljaar (yyyy-yyyy) waarin een datum valt; het schooljaar start op 1 september. Zie docs/functions.md.
    .PARAMETER Date
        Datum om te plaatsen (bv. de ingangsdatum van de jaarovergang).
    .EXAMPLE
        Get-SchoolYear 2027-09-01   # 2027-2028
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [datetime]$Date
    )

    $start = if ($Date.Month -ge 9) { $Date.Year } else { $Date.Year - 1 }
    "$start-$($start + 1)"
}
