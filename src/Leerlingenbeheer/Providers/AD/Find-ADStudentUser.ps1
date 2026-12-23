function Find-ADStudentUser {
    <#
    .SYNOPSIS
        Zoekt een AD-account op zijn eigen ID (objectGUID) of op gebruikersnaam; niets als het niet bestaat.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Id')]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory, ParameterSetName = 'Id')] [string]$AccountId,
        [Parameter(Mandatory, ParameterSetName = 'Name')] [string]$Username,
        # Fout als het account niet bestaat.
        [switch]$Required
    )

    $ad = $Context.AdParams
    $properties = 'employeeID', 'memberOf'
    $user = $null
    if ($PSCmdlet.ParameterSetName -eq 'Id') {
        try { $user = Get-ADUser @ad -Identity $AccountId -Properties $properties }
        catch {
            # Enkel 'bestaat niet' is geen fout; een onbereikbare server wel.
            if ($_.FullyQualifiedErrorId -notmatch 'ADIdentityNotFoundException' -and $_.Exception.GetType().Name -ne 'ADIdentityNotFoundException') { throw }
        }
    }
    else { $user = Get-ADUser @ad -Filter "SamAccountName -eq '$($Username -replace "'", "''")'" -Properties $properties }

    if (-not $user -and $Required) { throw "AD: het account met ID '$AccountId$Username' bestaat niet meer." }
    $user
}
