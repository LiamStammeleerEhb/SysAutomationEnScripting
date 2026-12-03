#Requires -Version 7.2
#Requires -Modules Pode
# Smartschool-mock (SOAP) op poort 8080. Logica zit in MockHandlers.psm1; dit bestand is enkel transport.
#   POST /Webservices/V3   SOAP-methodes
#   GET  /_mock/health     healthcheck
#   POST /_mock/reset      state terug naar seed (voor tests)
#   GET  /_mock/state      volledige state als JSON (debug, geen wachtwoorden)

$ErrorActionPreference = 'Stop'

Start-PodeServer -Threads 1 {   # 1 thread: state zonder locking
    Add-PodeEndpoint -Address * -Port 8080 -Protocol Http
    New-PodeLoggingMethod -Terminal | Enable-PodeErrorLogging
    Import-PodeModule -Path (Join-Path $PSScriptRoot 'MockHandlers.psm1')
    Set-PodeState -Name 'smartschool' -Value (New-MockState) | Out-Null

    Add-PodeRoute -Method Post -Path '/Webservices/V3' -ScriptBlock {
        try {
            $request = ConvertFrom-MockSoapRequest -Body $WebEvent.Request.Body
            $value = Invoke-MockMethod -State (Get-PodeState -Name 'smartschool') -AccessCode "$env:SMARTSCHOOL_ACCESSCODE" `
                -Method $request.Method -Parameters $request.Parameters
            Write-PodeTextResponse -Value (ConvertTo-MockSoapResponse -Method $request.Method -Value $value) `
                -ContentType 'text/xml; charset=utf-8'
        }
        catch {
            Write-PodeTextResponse -Value (ConvertTo-MockSoapFault -Message $_.Exception.Message) `
                -ContentType 'text/xml; charset=utf-8' -StatusCode 500
        }
    }

    Add-PodeRoute -Method Get -Path '/_mock/health' -ScriptBlock { Write-PodeTextResponse -Value 'ok' }

    Add-PodeRoute -Method Post -Path '/_mock/reset' -ScriptBlock {
        Set-PodeState -Name 'smartschool' -Value (New-MockState) | Out-Null
        Write-PodeTextResponse -Value 'reset'
    }

    Add-PodeRoute -Method Get -Path '/_mock/state' -ScriptBlock {
        $state = Get-PodeState -Name 'smartschool'
        Write-PodeJsonResponse -Value @{ classes = $state.Classes; users = $state.Users } -Depth 6
    }
}
