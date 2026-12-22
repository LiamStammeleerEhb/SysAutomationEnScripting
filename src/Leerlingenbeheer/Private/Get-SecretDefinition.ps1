function Get-SecretDefinition {
    <#
    .SYNOPSIS
        Geheimen die een platform kent: uit de beschrijving van de extensie, of vast voor een ingebouwde provider.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [string]$Type,
        # Resultaat van Get-ExtensionType voor dit type; leeg bij een ingebouwde provider.
        [AllowNull()] $ExtensionType
    )

    if ($ExtensionType) { $ExtensionType.Settings | Where-Object Kind -EQ 'Secret' }
    elseif ($Type -eq 'Smartschool') { @{ Name = 'AccessCode'; Label = 'Accesscode'; Variable = 'SMARTSCHOOL_ACCESSCODE' } }
}
