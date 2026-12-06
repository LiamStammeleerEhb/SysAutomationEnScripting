function Invoke-GraphRequest {
    <#
    .SYNOPSIS
        Eén Microsoft Graph-aanroep (REST). Volgt paging met -All, probeert opnieuw bij 429/503/504. Zie docs/functions.md.
    #>
    [CmdletBinding()]
    param(
        # Providercontext (GraphUrl, MaxRetries + tokeninstellingen).
        [Parameter(Mandatory)] [hashtable]$Context,

        [ValidateSet('Get', 'Post', 'Patch', 'Delete')]
        [string]$Method = 'Get',

        # Relatief ('/users?$filter=...') of absoluut (nextLink).
        [Parameter(Mandatory)] [string]$Path,

        # Wordt JSON.
        [Collections.IDictionary]$Body,

        # Extra headers, bv. @{ ConsistencyLevel = 'eventual' }.
        [hashtable]$Headers = @{},

        # Alle pagina's ophalen en de items van 'value' teruggeven.
        [switch]$All
    )

    $uri = if ($Path -match '^https?://') { $Path } else { "$($Context.GraphUrl.TrimEnd('/'))/$($Path.TrimStart('/'))" }
    $maxRetries = if ($Context['MaxRetries']) { [int]$Context.MaxRetries } else { 3 }
    $json = if ($Body) { $Body | ConvertTo-Json -Depth 6 -Compress } else { $null }

    while ($uri) {
        $attempt = 0
        while ($true) {
            $request = @{
                Method         = $Method
                Uri            = $uri
                Authentication = 'Bearer'
                Token          = Get-GraphAccessToken -Context $Context
                Headers        = $Headers
            }
            if ($json) { $request.Body = [Text.Encoding]::UTF8.GetBytes($json); $request.ContentType = 'application/json' }
            Write-Verbose "Graph: $Method $($uri -replace '\?.*$')"   # geen query/body loggen (namen, wachtwoorden)
            try {
                $response = Invoke-RestMethod @request
                break
            }
            catch {
                $status = if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }
                if ($status -in 429, 503, 504 -and $attempt -lt $maxRetries) {
                    $attempt++
                    $retryAfter = $_.Exception.Response.Headers.RetryAfter
                    $delay = if ($retryAfter) { $retryAfter.Delta } else { $null }
                    $seconds = if ($delay) { [math]::Ceiling($delay.TotalSeconds) } else { [math]::Pow(2, $attempt) }
                    Write-Verbose "Graph: $status, nieuwe poging $attempt/$maxRetries over $seconds s"
                    Start-Sleep -Seconds $seconds
                    continue
                }
                if ($status -eq 401 -and $attempt -eq 0) {
                    $attempt++
                    Get-GraphAccessToken -Context $Context -Refresh | Out-Null
                    continue
                }
                $detail = $_.Exception.Message
                if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
                    try {
                        $err = ($_.ErrorDetails.Message | ConvertFrom-Json).error
                        $detail = "$($err.code) - $($err.message)"
                    }
                    catch { $detail = $_.ErrorDetails.Message }
                }
                $exception = [InvalidOperationException]::new("Graph $($Method.ToUpper()) $($uri -replace '\?.*$'): $status $detail")
                $exception.Data['StatusCode'] = $status
                throw $exception
            }
        }

        if (-not $All) { return $response }
        if ($response.PSObject.Properties['value']) { $response.value }
        $uri = if ($response.PSObject.Properties['@odata.nextLink']) { $response.'@odata.nextLink' } else { $null }
    }
}
