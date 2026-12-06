function New-GraphClientAssertion {
    <#
    .SYNOPSIS
        Maakt een JWT client assertion (RS256), ondertekend met het certificaat van de app-registratie.
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een string in het geheugen.')]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [Security.Cryptography.X509Certificates.X509Certificate2]$Certificate,
        [Parameter(Mandatory)] [string]$ClientId,
        # Token-endpoint (aud).
        [Parameter(Mandatory)] [string]$Audience,
        [ValidateRange(1, 60)] [int]$LifetimeMinutes = 10
    )

    $encode = {
        param([byte[]]$Bytes)
        [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    }
    $json = { param($Object) [Text.Encoding]::UTF8.GetBytes(($Object | ConvertTo-Json -Compress)) }

    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $header = [ordered]@{ alg = 'RS256'; typ = 'JWT'; x5t = & $encode $Certificate.GetCertHash() }
    $payload = [ordered]@{
        aud = $Audience; iss = $ClientId; sub = $ClientId; jti = [guid]::NewGuid().ToString()
        nbf = $now; iat = $now; exp = $now + 60 * $LifetimeMinutes
    }
    $unsigned = "$(& $encode (& $json $header)).$(& $encode (& $json $payload))"

    $rsa = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificate)   # extensiemethode
    if (-not $rsa) { throw 'Graph: certificaat heeft geen RSA private key.' }
    $signature = $rsa.SignData([Text.Encoding]::ASCII.GetBytes($unsigned),
        [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    "$unsigned.$(& $encode $signature)"
}
