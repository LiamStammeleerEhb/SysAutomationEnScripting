function Get-GraphAccessToken {
    <#
    .SYNOPSIS
        Haalt een app-token op (client credentials + certificaat). Cachet in $Context.Token tot 5 min voor het verloopt.
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
        Justification = 'Token komt als platte tekst van het token-endpoint; meteen in SecureString bewaard.')]
    [OutputType([securestring])]
    param(
        # Providercontext: TenantId, ClientId, AuthorityUrl, GraphScope, certificaatinstellingen.
        [Parameter(Mandatory)] [hashtable]$Context,
        # Cache negeren.
        [switch]$Refresh
    )

    $cached = $Context['Token']
    if (-not $Refresh -and $cached -and $cached.ExpiresOn -gt [datetime]::UtcNow.AddMinutes(5)) {
        return $cached.Value
    }

    $endpoint = "$($Context.AuthorityUrl.TrimEnd('/'))/$($Context.TenantId)/oauth2/v2.0/token"
    $assertion = New-GraphClientAssertion -Certificate (Get-GraphCertificate -Context $Context) `
        -ClientId $Context.ClientId -Audience $endpoint
    $body = @{
        client_id             = $Context.ClientId
        scope                 = $Context.GraphScope
        grant_type            = 'client_credentials'
        client_assertion_type = 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer'
        client_assertion      = $assertion
    }
    Write-Verbose 'Graph: token aanvragen'   # nooit body of token loggen
    try {
        $response = Invoke-RestMethod -Method Post -Uri $endpoint -Body $body -ContentType 'application/x-www-form-urlencoded'
    }
    catch {
        $detail = if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
            try { ($_.ErrorDetails.Message | ConvertFrom-Json).error_description } catch { $_.ErrorDetails.Message }
        }
        else { $_.Exception.Message }
        throw "Graph: token aanvragen mislukt: $detail"
    }

    $token = ConvertTo-SecureString $response.access_token -AsPlainText -Force
    $Context.Token = @{ Value = $token; ExpiresOn = [datetime]::UtcNow.AddSeconds([int]$response.expires_in) }
    $token
}
