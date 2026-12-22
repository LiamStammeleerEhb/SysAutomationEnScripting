function Test-Extension {
    <#
    .SYNOPSIS
        Leest de accounts van één platform, ook als het uit staat. Wijzigt niets; fout = exception. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER ConfigPath
        Pad naar de schoolconfig (.psd1).
    .PARAMETER Name
        Naam van het platform.
    .PARAMETER ProviderPath
        Map met extensies; standaard de map providers van het project.
    .EXAMPLE
        (Test-Extension -Database $db -ConfigPath ./config/school.psd1 -Name Bibliotheek).AccountCount
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$ConfigPath,

        [Parameter(Mandatory)]
        [string]$Name,

        [string]$ProviderPath = "$PSScriptRoot/../../../providers"
    )

    $providers = (Import-SchoolConfig -Path $ConfigPath -Database $Database -SecretFor $Name -ProviderPath $ProviderPath).Providers
    if (-not $providers.ContainsKey($Name)) { throw "Platform '$Name' bestaat niet." }
    $settings = $providers[$Name]
    $settings.Enabled = $true
    $provider = Initialize-AccountProvider -Config @{ Providers = @{ $Name = $settings } } -ProviderPath $ProviderPath
    $result = Invoke-ProviderOperation -Provider $provider -Operation GetState
    if ($result.Status -ne 'Succeeded') { throw "$($result.Error)" }
    [pscustomobject]@{ Name = $Name; AccountCount = @($result.Output | Where-Object { $_ }).Count }
}
