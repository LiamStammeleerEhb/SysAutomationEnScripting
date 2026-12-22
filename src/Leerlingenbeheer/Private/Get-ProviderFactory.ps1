function Get-ProviderFactory {
    <#
    .SYNOPSIS
        Functie New-<Type>Provider: ingebouwd, of uit de map providers. Onbekend type = exception.
    #>
    [CmdletBinding()]
    [OutputType([Management.Automation.FunctionInfo])]
    param(
        [Parameter(Mandatory)] [string]$Type,
        [Parameter(Mandatory)] [string]$Name,
        [Parameter(Mandatory)] [string]$ProviderPath
    )

    if ($Type -notmatch '^[A-Za-z][A-Za-z0-9]*$') { throw "Provider '$Name': ongeldig type '$Type'." }
    $factoryName = "New-${Type}Provider"
    # Ingebouwd gaat voor: een map kan een ingebouwde provider niet vervangen.
    $factory = Get-Command -Name $factoryName -CommandType Function -ErrorAction Ignore
    if ($factory) { return $factory }
    $manifest = Join-Path $ProviderPath $Type "$Type.psd1"
    if (-not (Test-Path -LiteralPath $manifest)) {
        # Stoppen, niet overslaan: anders lijkt de sync geslaagd terwijl een platform ontbreekt.
        throw "Provider '$Name' is ingeschakeld, maar type '$Type' bestaat niet: geen ingebouwde '$factoryName' en geen '$manifest'."
    }
    $module = Import-Module -Name $manifest -PassThru -ErrorAction Stop
    $factory = $module.ExportedFunctions[$factoryName]
    if (-not $factory) { throw "Provider '$Name': '$manifest' exporteert geen '$factoryName'." }
    $factory
}
