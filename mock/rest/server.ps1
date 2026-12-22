#Requires -Version 7.2
#Requires -Modules Pode
# Test-API voor de extensie REST API. Enkel transport; logica in MemberApi.psm1. Enkel voor tests en demo.
#   GET /                      webpagina met de leden
#   GET|POST /members          lijst (per pagina) en aanmaken
#   PATCH|PUT /members/{id}    wijzigen; POST /members/{id}/deactivate schakelt uit
#   POST /_mock/reset          alles wissen
param([int]$Port = 8081, [string]$Address = '127.0.0.1', [string]$DataPath, [int]$PageSize = 50)

$ErrorActionPreference = 'Stop'
if (-not $env:REST_MOCK_KEY) { Write-Warning 'REST_MOCK_KEY is leeg: elke aanvraag wordt geweigerd.' }

$endpoint = @{ Address = $Address; Port = $Port; Protocol = 'Http' }
$storage = @{ Path = $DataPath; PageSize = $PageSize }
Start-PodeServer -Threads 1 {   # 1 thread: gegevens zonder locking
    Add-PodeEndpoint @endpoint
    New-PodeLoggingMethod -Terminal | Enable-PodeErrorLogging
    Import-PodeModule -Path (Join-Path $PSScriptRoot 'MemberApi.psm1')
    Set-PodeState -Name 'store' -Value (New-MemberStore @storage) | Out-Null

    Add-PodeRoute -Method Get -Path '/' -ScriptBlock { Write-PodeHtmlResponse -Value (ConvertTo-MemberPage -Store (Get-PodeState -Name 'store')) }
    Add-PodeRoute -Method Get -Path '/_mock/health' -ScriptBlock { Write-PodeTextResponse -Value 'ok' }
    Add-PodeRoute -Method Post -Path '/_mock/reset' -ScriptBlock {
        $store = Get-PodeState -Name 'store'
        $store.Members.Clear(); $store.Calls.Clear(); $store.NextId = 1
        Save-MemberStore -Store $store
        Write-PodeTextResponse -Value 'reset'
    }

    # octet-stream: Pode laat de body ongemoeid, de module leest de JSON.
    foreach ($path in '/members', '/members/:id', '/members/:id/deactivate') {
        Add-PodeRoute -Method Get, Post, Patch, Put -Path $path -ContentType 'application/octet-stream' -ScriptBlock {
            $request = $WebEvent.Request
            $header = @{ 'X-Api-Key' = $request.Headers['X-Api-Key']; Authorization = $request.Headers['Authorization'] }
            $body = if ($request.RawBody) { [Text.Encoding]::UTF8.GetString($request.RawBody) } else { "$($request.Body)" }
            $answer = Invoke-MemberApi -Store (Get-PodeState -Name 'store') -Method $WebEvent.Method.ToUpperInvariant() -Path $WebEvent.Path -Query @{ page = $WebEvent.Query['page'] } `
                -Header $header -Body $body -Key "$env:REST_MOCK_KEY"
            Write-PodeTextResponse -Value $answer.Text -ContentType 'application/json; charset=utf-8' -StatusCode $answer.StatusCode
        }
    }
}
