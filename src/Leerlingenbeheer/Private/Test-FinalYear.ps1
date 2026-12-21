function Test-FinalYear {
    <#
    .SYNOPSIS
        Is dit volgens ClassProgression een laatste jaar (wel in de mapping, geen doel)?
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [string]$ClassCode
    )

    $progression = $Config['ClassProgression']
    $progression -is [hashtable] -and $progression.ContainsKey($ClassCode) -and -not (Get-ClassTarget -Config $Config -ClassCode $ClassCode)
}
