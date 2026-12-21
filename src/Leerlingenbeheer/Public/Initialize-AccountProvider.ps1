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
        if ($type -notmatch '^[A-Za-z][A-Za-z0-9]*$') { throw "Provider '$name': ongeldig type '$type'." }
        $factoryName = "New-${type}Provider"
        # Ingebouwd gaat voor: een map kan een ingebouwde provider niet vervangen.
        $factory = Get-Command -Name $factoryName -CommandType Function -ErrorAction Ignore
        if (-not $factory) {
            $manifest = Join-Path $ProviderPath $type "$type.psd1"
            if (-not (Test-Path -LiteralPath $manifest)) {
                # Stoppen, niet overslaan: anders lijkt de sync geslaagd terwijl een platform ontbreekt.
                throw "Provider '$name' is ingeschakeld, maar type '$type' bestaat niet: geen ingebouwde '$factoryName' en geen '$manifest'."
            }
            $module = Import-Module -Name $manifest -PassThru -ErrorAction Stop
            $factory = $module.ExportedFunctions[$factoryName]
            if (-not $factory) { throw "Provider '$name': '$manifest' exporteert geen '$factoryName'." }
        }

        $provider = & $factory -Settings $settings
        $provider.Name = $name   # naam uit de config: hetzelfde type kan meermaals voorkomen
        $provider
    }
}
