#Requires -Version 7.2
#Requires -Modules Pode, PSSQLite
# Smartschool-testapp op poort 8080. Logica zit in de Mock*.psm1-modules; dit bestand is enkel transport.
#   GET  /                 webpagina: klassen, leerlingen en logboek (enkel lezen)
#   POST /Webservices/V3   SOAP-methodes
#   GET  /_mock/health     healthcheck
#   POST /_mock/reset      alles wissen, terug naar seed (voor tests)
#   GET  /_mock/state      volledige state als JSON (debug, geen wachtwoorden)
#   POST /_mock/fault      storing nabootsen, JSON: { mode, method?, errorCode?, delaySeconds? }

$ErrorActionPreference = 'Stop'
if (-not $env:SMARTSCHOOL_ACCESSCODE) { Write-Warning 'SMARTSCHOOL_ACCESSCODE is leeg: elke oproep wordt geweigerd.' }

Start-PodeServer -Threads 1 {   # 1 thread: state zonder locking
    Add-PodeEndpoint -Address * -Port 8080 -Protocol Http
    New-PodeLoggingMethod -Terminal | Enable-PodeErrorLogging
    foreach ($module in 'MockHandlers', 'MockStore', 'MockPage') { Import-PodeModule -Path (Join-Path $PSScriptRoot "$module.psm1") }
    $database = if ($env:MOCK_DATABASE) { $env:MOCK_DATABASE } else { Join-Path $PSScriptRoot 'data/testapp.sqlite' }
    Set-PodeState -Name 'database' -Value $database | Out-Null
    Set-PodeState -Name 'smartschool' -Value (Initialize-MockStore -Database $database) | Out-Null

    Add-PodeRoute -Method Get -Path '/' -ScriptBlock {
        $calls = @(Get-MockCall -Database (Get-PodeState -Name 'database'))
        Write-PodeHtmlResponse -Value (ConvertTo-MockPage -State (Get-PodeState -Name 'smartschool') -Call $calls)
    }

    Add-PodeRoute -Method Post -Path '/Webservices/V3' -ScriptBlock {
        $response = Invoke-MockRequest -State (Get-PodeState -Name 'smartschool') -Database (Get-PodeState -Name 'database') `
            -AccessCode "$env:SMARTSCHOOL_ACCESSCODE" -Body "$($WebEvent.Request.Body)"
        Write-PodeTextResponse -Value $response.Body -ContentType 'text/xml; charset=utf-8' -StatusCode $response.StatusCode
    }

    Add-PodeRoute -Method Get -Path '/_mock/health' -ScriptBlock { Write-PodeTextResponse -Value 'ok' }

    Add-PodeRoute -Method Post -Path '/_mock/reset' -ScriptBlock {
        Set-PodeState -Name 'smartschool' -Value (Initialize-MockStore -Database (Get-PodeState -Name 'database') -Reset) | Out-Null
        Write-PodeTextResponse -Value 'reset'
    }

    Add-PodeRoute -Method Get -Path '/_mock/state' -ScriptBlock {
        $state = Get-PodeState -Name 'smartschool'
        Write-PodeJsonResponse -Value @{ classes = $state.Classes; users = $state.Users } -Depth 6
    }

    Add-PodeRoute -Method Post -Path '/_mock/fault' -ContentType 'application/json' -ScriptBlock {
        $fault = @{}
        foreach ($name in 'mode', 'method', 'errorCode', 'delaySeconds') {
            if ($null -ne $WebEvent.Data.$name) { $fault[$name] = $WebEvent.Data.$name }
        }
        try {
            Set-MockFault -State (Get-PodeState -Name 'smartschool') @fault
            Write-PodeTextResponse -Value 'ok'
        }
        catch { Write-PodeTextResponse -Value $_.Exception.Message -StatusCode 400 }
    }
}
