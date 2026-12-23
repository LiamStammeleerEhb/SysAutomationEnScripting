function Find-ADStudentUser {
    <#
    .SYNOPSIS
        Zoekt het AD-account van een leerling op internnummer (employeeID).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] [string]$InternalNumber,
        # Fout als het account niet bestaat.
        [switch]$Required
    )

    $ad = $Context.AdParams
    $id = $InternalNumber -replace "'", "''"
    $found = @(Get-ADUser @ad -Filter "employeeID -eq '$id'" -Properties employeeID, memberOf)
    if ($found.Count -gt 1) { throw "AD: meerdere accounts met employeeID '$InternalNumber'." }
    if ($found.Count -eq 0) {
        if ($Required) { throw "AD: geen account met employeeID '$InternalNumber'." }
        return $null
    }
    $found[0]
}
