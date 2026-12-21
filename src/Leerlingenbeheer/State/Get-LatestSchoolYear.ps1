function Get-LatestSchoolYear {
    <#
    .SYNOPSIS
        Laatst geregistreerde schooljaar in de doorschuifregistratie, of niets.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Database
    )

    Invoke-StateQuery -Database $Database -Query 'SELECT MAX(school_year) AS year FROM promotions;' | Select-Object -ExpandProperty year
}
