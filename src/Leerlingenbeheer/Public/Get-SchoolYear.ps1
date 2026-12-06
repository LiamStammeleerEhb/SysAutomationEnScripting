function Get-SchoolYear {
    <#
    .SYNOPSIS
        Schooljaar (yyyy-yyyy) waarin een datum valt; het schooljaar start op 1 september. Zie docs/functions.md.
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
