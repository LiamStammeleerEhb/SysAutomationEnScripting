function New-AccountResult {
    <#
    .SYNOPSIS
        Antwoord van NewAccount: het ID en de echte gebruikersnaam op het platform, en of het startwachtwoord gezet is. Zie docs/functions.md.
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een object in het geheugen.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'PasswordSet',
        Justification = 'Ja/nee, geen wachtwoord.')]
    [OutputType('Leerlingenbeheer.AccountResult')]
    param(
        [Parameter(Mandatory)] [string]$ExternalId,
        [Parameter(Mandatory)] [string]$Username,
        [Parameter(Mandatory)] [bool]$PasswordSet
    )

    [pscustomobject]@{
        PSTypeName  = 'Leerlingenbeheer.AccountResult'
        ExternalId  = $ExternalId
        Username    = $Username
        PasswordSet = $PasswordSet
    }
}
