function Initialize-AccountProvider {
    <#
    .SYNOPSIS
        Maakt een provider per ingeschakeld providerblok in de config (New-<Type>Provider), ingebouwd of uit de map providers. Zie docs/functions.md.
    .PARAMETER Config
        Resultaat van Import-SchoolConfig.
    .PARAMETER ProviderPath
        Map met extra providers: per type een module <Type>/<Type>.psd1. Standaard de map providers van het project.
    .EXAMPLE
        $providers = Initialize-AccountProvider -Config (Import-SchoolConfig ./config/school.psd1)
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [string]$ProviderPath = "$PSScriptRoot/../../../providers"
    )

    foreach ($name in @($Config.Providers.Keys | Sort-Object)) {
        $settings = $Config.Providers[$name]
        if (-not $settings['Enabled']) {
            Write-Verbose "Provider '$name' is uitgeschakeld, overgeslagen."
            continue
        }

        $type = if ($settings['Type']) { $settings['Type'] } else { $name }
        $factory = Get-ProviderFactory -Type $type -Name $name -ProviderPath $ProviderPath
        $provider = & $factory -Settings $settings
        $provider.Name = $name   # naam uit de config: hetzelfde type kan meermaals voorkomen
        $provider
    }
}
