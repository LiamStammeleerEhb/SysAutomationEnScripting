function Get-Today {
    <#
    .SYNOPSIS
        Vandaag. Enige plek waar de module de klok leest voor datumcontroles, zodat tests een andere dag kunnen kiezen.
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param()
    [datetime]::Today
}
