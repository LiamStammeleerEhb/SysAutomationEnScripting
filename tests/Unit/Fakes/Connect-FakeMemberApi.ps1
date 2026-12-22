# Laat de extensie RestApi met de test-API praten zonder netwerk: vervangt Send-RestRequest in de module.
Import-Module "$PSScriptRoot/../../../mock/rest/MemberApi.psm1"

function Connect-FakeMemberApi([hashtable]$Store, [string]$Key = 'proef') {
    $module = Import-Module "$PSScriptRoot/../../../providers/RestApi/RestApi.psd1" -PassThru -Global
    & $module {
        param($Store, $Key, $Invoke)
        $script:FakeStore, $script:FakeKey, $script:FakeInvoke, $script:FakeRequests = $Store, $Key, $Invoke, [Collections.ArrayList]::new()
        Set-Item function:script:Send-RestRequest {
            param([hashtable]$Request)
            [void]$script:FakeRequests.Add($Request)
            $uri = [uri]$Request.Uri
            $query = [Web.HttpUtility]::ParseQueryString($uri.Query)
            $body = if ($Request['Body']) { [Text.Encoding]::UTF8.GetString($Request.Body) } else { '' }
            $answer = & $script:FakeInvoke -Store $script:FakeStore -Method $Request.Method -Path $uri.AbsolutePath -Query @{ page = $query['page'] } -Header $Request.Headers -Body $body -Key $script:FakeKey
            @{ StatusCode = $answer.StatusCode; Text = $answer.Text; Link = ''; RetryAfter = '' }
        }
        , $script:FakeRequests
    } $Store $Key (Get-Command Invoke-MemberApi)
}

# Vaste antwoorden, op volgorde (het laatste blijft gelden): @{ StatusCode; Text; Link?; RetryAfter? }
function Set-FakeRestAnswer([object[]]$Answer) {
    $module = Import-Module "$PSScriptRoot/../../../providers/RestApi/RestApi.psd1" -PassThru -Global
    & $module {
        param($Answer)
        $script:FakeAnswers, $script:FakeRequests = $Answer, [Collections.ArrayList]::new()
        Set-Item function:script:Send-RestRequest {
            param([hashtable]$Request)
            $a = $script:FakeAnswers[[math]::Min($script:FakeRequests.Count, $script:FakeAnswers.Count - 1)]
            [void]$script:FakeRequests.Add($Request)
            if ($a['Throw']) { throw $a.Throw }
            @{ StatusCode = $a.StatusCode; Text = $a.Text; Link = "$($a['Link'])"; RetryAfter = "$($a['RetryAfter'])" }
        }
        , $script:FakeRequests
    } $Answer
}
