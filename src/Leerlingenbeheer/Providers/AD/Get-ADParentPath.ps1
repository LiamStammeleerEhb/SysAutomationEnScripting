function Get-ADParentPath {
    <#
    .SYNOPSIS
        DN van de container waarin een object staat (eerste RDN weg, rekening houdend met '\,').
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, Position = 0)] [string]$DistinguishedName
    )

    $DistinguishedName -replace '^.+?(?<!\\),', ''
}
