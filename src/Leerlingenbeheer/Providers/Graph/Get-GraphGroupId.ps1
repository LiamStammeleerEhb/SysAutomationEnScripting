function Get-GraphGroupId {
    <#
    .SYNOPSIS
        Geeft het id van een groep op displayName, of $null als ze niet bestaat.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] [string]$Name
    )

    $filter = "displayName eq '$($Name -replace "'", "''")'"
    $found = @(Invoke-GraphRequest -Context $Context -All -Path "/groups?`$filter=$([uri]::EscapeDataString($filter))&`$select=id")
    if ($found.Count -gt 1) { throw "Graph: meerdere groepen met naam '$Name'." }
    if ($found.Count -eq 1) { $found[0].id } else { $null }
}
