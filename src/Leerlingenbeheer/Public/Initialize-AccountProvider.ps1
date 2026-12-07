function Initialize-AccountProvider {
    <#
    .SYNOPSIS
        Maakt een provider per ingeschakeld providerblok in de config (New-<Naam>Provider). Zie docs/functions.md.
    .PARAMETER Config
        Resultaat van Import-SchoolConfig.
    .EXAMPLE
        $providers = Initialize-AccountProvider -Config (Import-SchoolConfig ./config/school.psd1)
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    foreach ($name in @($Config.Providers.Keys | Sort-Object)) {
        $settings = $Config.Providers[$name]
        if (-not $settings['Enabled']) {
            Write-Verbose "Provider '$name' is uitgeschakeld, overgeslagen."
            continue
        }
        $factory = Get-Command -Name "New-${name}Provider" -CommandType Function -ErrorAction Ignore
        if (-not $factory) {
            Write-Warning "Provider '$name' is ingeschakeld maar 'New-${name}Provider' bestaat niet; overgeslagen."
            continue
        }
        & $factory -Settings $settings
    }
}
