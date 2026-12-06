function Resolve-ADClassOU {
    <#
    .SYNOPSIS
        Geeft de DN van de klas-OU (OU=<klas>,<StudentsOU>). Fout als die niet bestaat; maakt nooit een OU aan.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] [string]$ClassCode
    )

    $ad = $Context.AdParams
    $dn = "OU=$ClassCode,$($Context.StudentsOU)"
    try { Get-ADOrganizationalUnit @ad -Identity $dn | Out-Null }
    catch { throw "AD: klas-OU '$dn' bestaat niet." }
    $dn
}
