# Echte server (Pode) tegen de Smartschool-testapp, met de lijsten uit examples/. Vereist: docker compose up -d smartschool-mock
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    $root = Resolve-Path "$PSScriptRoot/../.."
    $url = if ($env:SMARTSCHOOL_URL) { $env:SMARTSCHOOL_URL } else { 'http://smartschool-mock:8080/Webservices/V3' }
    $mock = $url -replace '/Webservices/V3$', ''
    try { Invoke-WebRequest "$mock/_mock/reset" -Method Post -TimeoutSec 3 | Out-Null }
    catch { throw "Mock niet bereikbaar op $mock. Start eerst: docker compose up -d smartschool-mock" }

    $config = Join-Path $TestDrive 'school.psd1'
    @"
@{
    SchoolName = 'Test'
    ClassProgression = @{ '1AA' = @('2AA', '2AB'); '1AB' = '2AB'; '2AA' = '3AA' }
    Providers = @{ AD = @{ Enabled = `$false }; Smartschool = @{ Enabled = `$true; Url = '$url'; Namespace = '$url' } }
}
"@ | Set-Content $config
    $db = Join-Path $TestDrive 'state.sqlite'
    $port = 18091
    $base = "http://127.0.0.1:$port"
    $log = Join-Path $TestDrive 'server.log'
    $server = Start-Process pwsh -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err" -ArgumentList @(
        '-NoLogo', '-NonInteractive', '-File', "`"$root/web/server.ps1`"", '-Port', $port, '-ConfigPath', "`"$config`"",
        '-DatabasePath', "`"$db`"", '-OutputPath', "`"$(Join-Path $TestDrive 'out')`"")
    $ready = $false
    foreach ($try in 1..60) {
        try { Invoke-WebRequest "$base/" -TimeoutSec 2 | Out-Null; $ready = $true; break } catch { Start-Sleep -Milliseconds 500 }
    }
    if (-not $ready) { throw "Webinterface start niet: $(Get-Content $log, "$log.err" -Raw)" }

    function Get-Token { [regex]::Match((Invoke-WebRequest "$base/import").Content, 'name="token" value="([^"]+)"').Groups[1].Value }
    function Send-Form([string]$Path, [hashtable]$Form) { Invoke-WebRequest "$base$Path" -Method Post -Form $Form -SkipHttpErrorCheck }
    function Get-PlanPath($Response) { $Response.BaseResponse.RequestMessage.RequestUri.AbsolutePath }
    function Wait-Plan([string]$Path) {
        foreach ($try in 1..120) {
            $page = (Invoke-WebRequest "$base$Path").Content
            if ($page -notmatch 'wordt uitgevoerd') { return $page }
            Start-Sleep -Milliseconds 250
        }
        throw 'Uitvoering duurt te lang.'
    }
    function Get-MockUser([string]$Id) { (Invoke-RestMethod "$mock/_mock/state").users.$Id }
}

AfterAll { if ($server -and -not $server.HasExited) { $server.Kill() } }

Describe 'Webinterface' -Tag 'Mock' {
    It 'weigert een vreemde Host-header en een POST zonder token' {
        (Invoke-WebRequest "$base/" -Headers @{ Host = 'evil.test' } -SkipHttpErrorCheck).StatusCode | Should -Be 403
        (Send-Form '/import' @{ InputPath = Get-Item "$root/examples/leerlingen.csv" }).StatusCode | Should -Be 403
        (Invoke-WebRequest "$base/plan/x" -Method Post -Body @{ token = 'fout' } -SkipHttpErrorCheck).StatusCode | Should -Be 403
        (Invoke-WebRequest "$base/").Headers['Content-Security-Policy'] | Should -Match "default-src 'none'"
    }

    It 'import: plan, goedkeuren, rapport; tweede keer goedkeuren doet niets' {
        $token = Get-Token
        $response = Send-Form '/import' @{ token = $token; InputPath = Get-Item "$root/examples/leerlingen.csv" }
        $response.Content | Should -Match 'Goedkeuren en 5 actie'
        Get-MockUser 9001 | Should -BeNullOrEmpty
        $path = Get-PlanPath $response
        Invoke-WebRequest "$base$path" -Method Post -Body @{ token = $token } | Out-Null
        $page = Wait-Plan $path
        $page | Should -Match 'Plan uitgevoerd'
        $page | Should -Match 'wachtwoorden-\d{8}-\d{6}-\w{6}\.csv'
        (Get-MockUser 9001).Class | Should -Be '1AA'

        Invoke-WebRequest "$base$path" -Method Post -Body @{ token = $token } | Out-Null
        @(Get-StateRun -Database $db).Count | Should -Be 1
    }

    It 'weigert een lijst met ongeldige rijen' {
        $list = Join-Path $TestDrive 'fout.csv'
        "Internnummer;Voornaam;Naam;Klas`n9001;;Peeters;1AA" | Set-Content $list
        $response = Send-Form '/import' @{ token = Get-Token; InputPath = Get-Item $list }
        $response.StatusCode | Should -Be 400
        $response.Content | Should -Match 'Rij 2'
    }

    It 'jaarovergang met keuzelijst en blijvers uit examples/' {
        $token = Get-Token
        $response = Send-Form '/jaarovergang' @{
            token = $token; EffectiveDate = '2027-09-01'
            ChoicePath = Get-Item "$root/examples/keuzes.csv"; RepeaterPath = Get-Item "$root/examples/blijvers.csv"
        }
        $response.Content | Should -Match 'Wacht op klaskeuze'
        $path = Get-PlanPath $response
        Invoke-WebRequest "$base$path" -Method Post -Body @{ token = $token } | Out-Null
        Wait-Plan $path | Should -Match 'rollback-\d{8}-\d{6}-\w{6}\.csv'
        (Get-MockUser 9001).Class | Should -Be '2AB'
        (Get-MockUser 9001).ClassHistory[-1].officialDate | Should -Be '2027-09-01'
        (Get-MockUser 9003).Class | Should -Be '1AB'
        (Invoke-WebRequest "$base/jaarovergang").Content | Should -Match 'Bram Janssens'
    }

    It 'toont runs met rapport, zonder accesscode of wachtwoorden' {
        $runs = (Invoke-WebRequest "$base/runs").Content
        $run = Get-StateRun -Database $db -Last 1
        $runs | Should -Match $run.RunId
        $page = (Invoke-WebRequest "$base/runs/$($run.RunId)").Content
        $page | Should -Match 'Klas wijzigen'
        $text = $runs + $page + (Get-Content $log -Raw)
        if ($env:SMARTSCHOOL_ACCESSCODE) { $text | Should -Not -Match ([regex]::Escape($env:SMARTSCHOOL_ACCESSCODE)) }
        foreach ($row in Get-ChildItem (Join-Path $TestDrive 'out') -Filter 'wachtwoorden-*' | Import-Csv -Delimiter ';') {
            $text | Should -Not -Match ([regex]::Escape([Net.WebUtility]::HtmlEncode($row.Startwachtwoord)))
        }
    }
}
