function Get-PasswordDigest {
    <#
    .SYNOPSIS
        PBKDF2-SHA256 (32 bytes) van een wachtwoord. Enige plaats waar een webwachtwoord als tekst bestaat.
    #>
    [CmdletBinding()]
    [OutputType([byte[]])]
    param(
        [Parameter(Mandatory)]
        [securestring]$Password,

        [Parameter(Mandatory)]
        [byte[]]$Salt,

        [Parameter(Mandatory)]
        [int]$Iterations
    )

    $bytes = [Text.Encoding]::UTF8.GetBytes([Net.NetworkCredential]::new('', $Password).Password)
    try { , [Security.Cryptography.Rfc2898DeriveBytes]::Pbkdf2($bytes, $Salt, $Iterations, [Security.Cryptography.HashAlgorithmName]::SHA256, 32) }
    finally { [Array]::Clear($bytes) }
}
