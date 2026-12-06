function Get-ADStudentClass {
    <#
    .SYNOPSIS
        Klascode uit de DN van een leerling (OU direct onder StudentsOU), anders $null.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] [string]$DistinguishedName
    )

    $parent = Get-ADParentPath $DistinguishedName
    if ($parent -match '^OU=(.+?)(?<!\\),(.+)$' -and $Matches[2] -eq $Context.StudentsOU) {
        return $Matches[1]
    }
    $null
}
