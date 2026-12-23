function Set-ADStudentClassGroup {
    <#
    .SYNOPSIS
        Zet klasgroeplidmaatschap (ClassGroupFormat) van oude naar nieuwe klas; herstelt ook een ontbrekend lidmaatschap. Doet niets zonder ClassGroupFormat.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        # Uit Find-ADStudentUser (met memberOf) of New-ADUser.
        [Parameter(Mandatory)] $User,
        [string]$OldClassCode,
        [string]$NewClassCode
    )

    $format = $Context.ClassGroupFormat
    if (-not $format) { return }
    $ad = $Context.AdParams
    $member = $User.SamAccountName
    $current = @($User | Select-Object -ExpandProperty memberOf -ErrorAction Ignore)   # New-ADUser geeft geen memberOf terug: nog nergens lid
    $find = { param($Name) Get-ADGroup @ad -Filter "SamAccountName -eq '$($Name -replace "'", "''")'" }

    # Eerst toevoegen: ontbreekt de nieuwe groep, dan blijft de leerling in de oude.
    if ($NewClassCode) {
        $name = $format -f $NewClassCode
        $group = & $find $name
        if (-not $group) { throw "AD: klasgroep '$name' bestaat niet." }
        if ($group.DistinguishedName -notin $current -and $PSCmdlet.ShouldProcess($name, 'Lid toevoegen')) {
            Add-ADGroupMember @ad -Identity $name -Members $member
        }
    }
    if ($OldClassCode -and $OldClassCode -ne $NewClassCode) {
        $name = $format -f $OldClassCode
        $group = & $find $name
        if ($group -and $group.DistinguishedName -in $current -and $PSCmdlet.ShouldProcess($name, 'Lid verwijderen')) {
            Remove-ADGroupMember @ad -Identity $name -Members $member -Confirm:$false
        }
    }
}
