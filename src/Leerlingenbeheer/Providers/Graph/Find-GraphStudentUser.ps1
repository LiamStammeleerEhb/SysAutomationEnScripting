function Find-GraphStudentUser {
    <#
    .SYNOPSIS
        Zoekt een M365-account op zijn eigen ID (object-ID) of op UPN; niets als het niet bestaat.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Id')]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory, ParameterSetName = 'Id')] [string]$AccountId,
        [Parameter(Mandatory, ParameterSetName = 'Upn')] [string]$UserPrincipalName,
        # Fout als het account niet bestaat.
        [switch]$Required
    )

    if ($PSCmdlet.ParameterSetName -eq 'Id') {
        try { return Invoke-GraphRequest -Context $Context -Path "/users/$([uri]::EscapeDataString($AccountId))?`$select=$($Context.UserSelect)" }
        catch {
            if ($_.Exception.Data['StatusCode'] -ne 404) { throw }
            if ($Required) { throw "Graph: het account met ID '$AccountId' bestaat niet meer." }
            return
        }
    }
    $filter = "userPrincipalName eq '$($UserPrincipalName -replace "'", "''")'"
    $label = "UPN '$UserPrincipalName'"

    $found = @(Invoke-GraphRequest -Context $Context -All -Headers @{ ConsistencyLevel = 'eventual' } `
            -Path "/users?`$filter=$([uri]::EscapeDataString($filter))&`$count=true&`$select=$($Context.UserSelect)")
    if ($found.Count -gt 1) { throw "Graph: meerdere accounts met $label." }
    if ($found.Count -eq 0) {
        if ($Required) { throw "Graph: geen account met $label." }
        return $null
    }
    $found[0]
}
