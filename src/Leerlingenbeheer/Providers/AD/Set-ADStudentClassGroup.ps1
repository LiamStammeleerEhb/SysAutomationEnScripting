function Set-ADStudentClassGroup {
    <#
    .SYNOPSIS
        Zet klasgroeplidmaatschap (ClassGroupFormat) van oude naar nieuwe klas. Doet niets zonder ClassGroupFormat.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] $User,
        [string]$OldClassCode,
        [string]$NewClassCode
    )

    $format = $Context.ClassGroupFormat
    if (-not $format -or $OldClassCode -eq $NewClassCode) { return }
    $ad = $Context.AdParams
    $member = $User.SamAccountName   # niet het object: de DN klopt niet meer na een verplaatsing
    if ($OldClassCode -and $PSCmdlet.ShouldProcess($format -f $OldClassCode, 'Lid verwijderen')) {
        Remove-ADGroupMember @ad -Identity ($format -f $OldClassCode) -Members $member -Confirm:$false
    }
    if ($NewClassCode -and $PSCmdlet.ShouldProcess($format -f $NewClassCode, 'Lid toevoegen')) {
        Add-ADGroupMember @ad -Identity ($format -f $NewClassCode) -Members $member
    }
}
