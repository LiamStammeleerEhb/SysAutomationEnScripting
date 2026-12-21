function Test-PasswordHash {
    <#
    .SYNOPSIS
        Klopt het wachtwoord met een hash uit ConvertTo-PasswordHash? Vergelijkt in constante tijd.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [securestring]$Password,

        [Parameter(Mandatory)]
        [string]$Hash
    )

    $algorithm, $iterations, $salt, $expected = $Hash.Split('$')
    if ($algorithm -ne 'pbkdf2-sha256') { throw 'Onbekend formaat van een wachtwoordhash in de database.' }
    $digest = Get-PasswordDigest -Password $Password -Salt ([Convert]::FromBase64String($salt)) -Iterations $iterations
    [Security.Cryptography.CryptographicOperations]::FixedTimeEquals($digest, [Convert]::FromBase64String($expected))
}
