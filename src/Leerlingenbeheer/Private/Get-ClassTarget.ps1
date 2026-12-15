function Get-ClassTarget {
    <#
    .SYNOPSIS
        Genormaliseerde doelklassen van een klas uit ClassProgression. Niets bij een laatste jaar of een klas zonder mapping.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [string]$ClassCode
    )

    $progression = $Config['ClassProgression']
    if ($progression -is [hashtable]) { @($progression[$ClassCode]) | Where-Object { $_ } | ForEach-Object { $_.Trim().ToUpperInvariant() } }
}
