function Find-GraphStudentUser {
    <#
    .SYNOPSIS
        Zoekt het M365-account van een leerling op internnummer (employeeId) of op UPN.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Id')]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory, ParameterSetName = 'Id')] [string]$InternalNumber,
        [Parameter(Mandatory, ParameterSetName = 'Upn')] [string]$UserPrincipalName,
        # Fout als het account niet bestaat.
        [switch]$Required
    )

    $filter = if ($PSCmdlet.ParameterSetName -eq 'Id') {
        "employeeId eq '$($InternalNumber -replace "'", "''")'"
    }
    else { "userPrincipalName eq '$($UserPrincipalName -replace "'", "''")'" }
    $label = if ($PSCmdlet.ParameterSetName -eq 'Id') { "employeeId '$InternalNumber'" } else { "UPN '$UserPrincipalName'" }

    $found = @(Invoke-GraphRequest -Context $Context -All -Headers @{ ConsistencyLevel = 'eventual' } `
            -Path "/users?`$filter=$([uri]::EscapeDataString($filter))&`$count=true&`$select=$($Context.UserSelect)")
    if ($found.Count -gt 1) { throw "Graph: meerdere accounts met $label." }
    if ($found.Count -eq 0) {
        if ($Required) { throw "Graph: geen account met $label." }
        return $null
    }
    $found[0]
}
