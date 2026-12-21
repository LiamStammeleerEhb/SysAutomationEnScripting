function ConvertTo-PasswordHash {
    <#
    .SYNOPSIS
        Wachtwoord -> 'pbkdf2-sha256$<iteraties>$<salt>$<hash>' (base64) met een nieuwe willekeurige salt.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [securestring]$Password,

        [ValidateRange(600000, 10000000)]
        [int]$Iterations = 600000
    )

    $salt = [Security.Cryptography.RandomNumberGenerator]::GetBytes(16)
    $digest = Get-PasswordDigest -Password $Password -Salt $salt -Iterations $Iterations
    'pbkdf2-sha256${0}${1}${2}' -f $Iterations, [Convert]::ToBase64String($salt), [Convert]::ToBase64String($digest)
}
