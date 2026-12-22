function Protect-Secret {
    <#
    .SYNOPSIS
        Versleutelt een geheim (AES-256-GCM). Scope (provider en veld) wordt mee ondertekend: een waarde werkt enkel op haar eigen plaats.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [securestring]$Value,
        [Parameter(Mandatory)] [byte[]]$Key,
        [Parameter(Mandatory)] [string]$Scope
    )

    $plain = [Text.Encoding]::UTF8.GetBytes([Net.NetworkCredential]::new('', $Value).Password)
    $nonce = [Security.Cryptography.RandomNumberGenerator]::GetBytes(12)
    $cipher = [byte[]]::new($plain.Length)
    $tag = [byte[]]::new(16)
    $aes = [Security.Cryptography.AesGcm]::new($Key)
    try { $aes.Encrypt($nonce, $plain, $cipher, $tag, [Text.Encoding]::UTF8.GetBytes($Scope.ToLowerInvariant())) }
    finally { $aes.Dispose(); [Array]::Clear($plain, 0, $plain.Length) }
    'v1${0}' -f [Convert]::ToBase64String([byte[]]($nonce + $tag + $cipher))
}
