function Get-GraphCertificate {
    <#
    .SYNOPSIS
        Laadt het certificaat (met private key) voor de app-registratie: pfx-bestand of certificaatstore.
    #>
    [CmdletBinding()]
    [OutputType([Security.Cryptography.X509Certificates.X509Certificate2])]
    param(
        # @{ CertificatePath; CertificatePassword (SecureString)? } of @{ CertificateThumbprint }
        [Parameter(Mandatory)] [hashtable]$Context
    )

    if ($Context['CertificatePath']) {
        if (-not (Test-Path -LiteralPath $Context.CertificatePath)) {
            throw "Graph: certificaat '$($Context.CertificatePath)' niet gevonden."
        }
        $file = (Resolve-Path -LiteralPath $Context.CertificatePath).ProviderPath
        $password = $Context['CertificatePassword']
        $cert = if ($password) {
            [Security.Cryptography.X509Certificates.X509Certificate2]::new($file, [securestring]$password)
        }
        else { [Security.Cryptography.X509Certificates.X509Certificate2]::new($file) }
    }
    elseif ($Context['CertificateThumbprint']) {
        $thumbprint = $Context.CertificateThumbprint -replace '\s', ''
        $cert = $null
        foreach ($location in 'CurrentUser', 'LocalMachine') {
            $store = [Security.Cryptography.X509Certificates.X509Store]::new('My', $location)
            try {
                $store.Open('ReadOnly')
                $cert = $store.Certificates | Where-Object Thumbprint -EQ $thumbprint | Select-Object -First 1
            }
            catch { Write-Verbose "Graph: store $location niet leesbaar: $_" }
            finally { $store.Close() }
            if ($cert) { break }
        }
        if (-not $cert) { throw "Graph: geen certificaat met thumbprint '$thumbprint' in de store." }
    }
    else {
        throw "Graph: 'CertificatePath' of 'CertificateThumbprint' ontbreekt."
    }

    if (-not $cert.HasPrivateKey) { throw 'Graph: certificaat heeft geen private key.' }
    $cert
}
