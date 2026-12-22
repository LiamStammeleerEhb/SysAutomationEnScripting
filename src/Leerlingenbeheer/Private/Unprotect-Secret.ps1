function Unprotect-Secret {
    <#
    .SYNOPSIS
        Ontsleutelt een waarde van Protect-Secret. Verkeerde sleutel, andere scope of gewijzigde waarde = exception.
    #>
    [CmdletBinding()]
    [OutputType([securestring])]
    param(
        [Parameter(Mandatory)] [string]$Value,
        [Parameter(Mandatory)] [byte[]]$Key,
        [Parameter(Mandatory)] [string]$Scope
    )

    $aes = $null
    try {
        $version, $text = $Value.Split('$', 2)
        if ($version -ne 'v1') { throw 'Onbekend formaat.' }
        [byte[]]$bytes = [Convert]::FromBase64String($text)
        if ($bytes.Length -lt 29) { throw 'Te kort.' }
        [byte[]]$cipher = $bytes[28..($bytes.Length - 1)]
        $plain = [byte[]]::new($cipher.Length)
        $aes = [Security.Cryptography.AesGcm]::new($Key)
        $aes.Decrypt([byte[]]$bytes[0..11], $cipher, [byte[]]$bytes[12..27], $plain, [Text.Encoding]::UTF8.GetBytes($Scope.ToLowerInvariant()))
        $secret = [securestring]::new()
        foreach ($c in [Text.Encoding]::UTF8.GetChars($plain)) { $secret.AppendChar($c) }
        [Array]::Clear($plain, 0, $plain.Length)
        $secret
    }
    catch { throw "Geheim voor '$Scope' is niet te ontsleutelen (andere sleutel?). Vul het opnieuw in op de pagina Extensies." }
    finally { if ($aes) { $aes.Dispose() } }
}
