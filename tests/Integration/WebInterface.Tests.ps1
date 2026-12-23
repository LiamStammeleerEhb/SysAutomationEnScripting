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
    Providers = @{ AD = @{ Enabled = `$false }; Smartschool = @{ Enabled = `$true; Url = '$url'; Namespace = '$url' }
        Bibliotheek = @{ Enabled = `$true; Type = 'CsvExport'; Path = '$TestDrive/bibliotheek.csv' } }
}
"@ | Set-Content $config
    $db = Join-Path $TestDrive 'state.sqlite'
    . "$PSScriptRoot/WebServer.ps1"
    $port = 18091
    $base = "http://127.0.0.1:$port"
    $log = Join-Path $TestDrive 'server.log'
    $secret = New-TestUser -Database $db -Username beheer -Role Beheerder
    $server = Start-WebServer -Port $port -ConfigPath $config -DatabasePath $db -OutputPath (Join-Path $TestDrive 'out') -Log $log
    # Elke aanvraag hieronder gebeurt als aangemelde beheerder. Telkens een nieuwe sessie met hetzelfde cookie: -WebSession onthoudt ook headers en Content-Type.
    $cookies = (Connect-TestUser -Base $base -Username beheer -Password $secret).Cookies
    $PSDefaultParameterValues = @{ 'Invoke-WebRequest:WebSession' = { $s = [Microsoft.PowerShell.Commands.WebRequestSession]::new(); $s.Cookies = $cookies; $s } }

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
        $response.Content | Should -Match 'Goedkeuren en uitvoeren'
        Get-MockUser L00001 | Should -BeNullOrEmpty
        $path = Get-PlanPath $response
        Invoke-WebRequest "$base$path" -Method Post -Body @{ token = $token } | Out-Null
        $page = Wait-Plan $path
        $page | Should -Match 'Plan uitgevoerd'
        $page | Should -Match 'wachtwoorden-\d{8}-\d{6}-\w{6}\.csv'
        (Get-MockUser L00001).Class | Should -Be '1AA'
        # Provider uit de map providers/: moet ook in de runspaces van Pode laden.
        $csv = Import-Csv "$TestDrive/bibliotheek.csv" -Delimiter ';'
        $csv.Count | Should -Be @(Import-Csv "$root/examples/leerlingen.csv" -Delimiter ';').Count
        ($csv | Where-Object Internnummer -EQ L00001).Klas | Should -Be '1AA'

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

    It 'schrijft enkel uit als "volledige lijst" aangevinkt en apart bevestigd is' {
        $list = Join-Path $TestDrive 'kort.csv'
        @(Get-Content "$root/examples/leerlingen.csv")[0..1] | Set-Content $list
        $token = Get-Token
        $safe = (Send-Form '/import' @{ token = $token; InputPath = Get-Item $list }).Content
        $safe | Should -Match 'staan niet in de lijst en blijven zoals ze zijn'
        $safe | Should -Not -Match 'name="massaal"'

        $response = Send-Form '/import' @{ token = $token; InputPath = Get-Item $list; volledig = 'ja' }
        $response.Content | Should -Match 'leerlingen worden uitgeschreven'
        $page = (Invoke-WebRequest "$base$(Get-PlanPath $response)" -Method Post -Body @{ token = $token }).Content
        $page | Should -Match 'Er is niets uitgevoerd'
        @(Get-StateRun -Database $db -Last 10).Count | Should -Be 1
    }

    It 'jaarovergang met keuzelijst en blijvers uit examples/' {
        $token = Get-Token
        $response = Send-Form '/jaarovergang' @{
            token = $token; EffectiveDate = '2027-09-01'
            ChoicePath = Get-Item "$root/examples/keuzes.csv"; RepeaterPath = Get-Item "$root/examples/blijvers.csv"
            'klas:2AA' = 'BLIJVER'; 'keuze:L00004' = '3AA'
        }
        $response.Content | Should -Match 'nog niet beslist'
        $path = Get-PlanPath $response
        Invoke-WebRequest "$base$path" -Method Post -Body @{ token = $token } | Out-Null
        Wait-Plan $path | Should -Match 'rollback-\d{8}-\d{6}-\w{6}\.csv'
        (Get-MockUser L00001).Class | Should -Be '2AB'
        (Get-MockUser L00001).ClassHistory[-1].officialDate | Should -Be '2027-09-01'
        (Get-MockUser L00003).Class | Should -Be '1AB'
        (Get-MockUser L00004).Class | Should -Be '3AA'
        (Get-MockUser L00005).Class | Should -Be '2AA'   # hele klas blijft, L00004 is de uitzondering
        (Invoke-WebRequest "$base/jaarovergang").Content | Should -Match 'Bram Janssens'
    }

    It 'weigert de nieuwe formulieren zonder token' {
        foreach ($path in '/leerling', '/leerlingen/toevoegen', '/jaarovergang/keuzes') {
            (Invoke-WebRequest "$base$path" -Method Post -Body @{ nummer = 'L00001'; actie = 'uitschrijven' } -SkipHttpErrorCheck).StatusCode | Should -Be 403
        }
    }

    It 'leerlingen: zoeken met accent, filter, detail en onbekend nummer' {
        $page = (Invoke-WebRequest "$base/leerlingen?zoek=$([uri]::EscapeDataString('CHLOÉ'))").Content
        $page | Should -Match '1 leerling\(en\) gevonden'
        $page | Should -Match '/leerling\?nummer=L00003'
        (Invoke-WebRequest "$base/leerlingen?status=afwijkend").Content | Should -Match '0 leerling\(en\) gevonden'
        (Invoke-WebRequest "$base/leerling?nummer=L00001").Content | Should -Match 'Klas wijzigen: 1AA naar 2AB'
        (Invoke-WebRequest "$base/leerling?nummer=0000" -SkipHttpErrorCheck).StatusCode | Should -Be 404
    }

    It 'bulkkeuze verwerkt enkel de wachtende leerling' {
        $token = Get-Token
        (Invoke-WebRequest "$base/jaarovergang").Content | Should -Match 'type="date"[^>]*value="2027-09-01"'
        $response = Invoke-WebRequest "$base/jaarovergang/keuzes" -Method Post -Body @{ token = $token; 'keuze:L00001' = '2AA' } -SkipHttpErrorCheck
        $response.StatusCode | Should -Be 400
        $response.Content | Should -Match 'wacht niet'
        $response = Invoke-WebRequest "$base/jaarovergang/keuzes" -Method Post -Body @{ token = $token; 'keuze:L00002' = '2AA' }
        $path = Get-PlanPath $response
        Invoke-WebRequest "$base$path" -Method Post -Body @{ token = $token } | Out-Null
        Wait-Plan $path | Should -Match 'Plan uitgevoerd'
        (Get-MockUser L00002).Class | Should -Be '2AA'
        (Get-MockUser L00002).ClassHistory[-1].officialDate | Should -Be '2027-09-01'
        (Get-StateRun -Database $db -Last 1 -IncludeAudit).Audit.target | Select-Object -Unique | Should -Be 'L00002'
    }

    It 'toevoegen, klas wijzigen en uitschrijven van één leerling, ook na een storing' {
        $token = Get-Token
        function Invoke-Form([string]$Path, [hashtable]$Body) {
            $plan = Get-PlanPath (Invoke-WebRequest "$base$Path" -Method Post -Body ($Body + @{ token = $token }))
            Invoke-WebRequest "$base$plan" -Method Post -Body @{ token = $token } | Out-Null
            Wait-Plan $plan
        }
        function Set-Fault([hashtable]$Fault) { Invoke-WebRequest "$mock/_mock/fault" -Method Post -ContentType 'application/json' -Body ($Fault | ConvertTo-Json) | Out-Null }

        Invoke-Form '/leerlingen/toevoegen' @{ FirstName = 'Zoë'; LastName = "D'Hondt"; ClassCode = '1AA'; BirthDate = '' } | Should -Match 'Plan uitgevoerd'
        (Get-MockUser L00006).Class | Should -Be '1AA'
        (Get-StateStudent -Database $db -InternalNumber L00006).FirstName | Should -Be 'Zoë'

        Set-Fault @{ mode = 'Error' }
        try { Invoke-Form '/leerling' @{ nummer = 'L00006'; actie = 'klas'; klas = '1AB' } | Should -Match "Klas wijzigen L00006 \(Zo&#235;|Klas wijzigen L00006 \(Zoë" }
        finally { Set-Fault @{ mode = 'None' } }
        (Invoke-WebRequest "$base/").Content | Should -Match 'Smartschool: 1 andere klas'

        # Uitschrijven van een ander raakt L00006 niet, al staat daar nog een klaswissel open.
        Invoke-Form '/leerling' @{ nummer = 'L00004'; actie = 'uitschrijven' } | Should -Match 'Plan uitgevoerd'
        (Get-MockUser L00004).Status | Should -Not -Be 'active'
        (Get-MockUser L00006).Class | Should -Be '1AA'
        Invoke-Form '/leerling' @{ nummer = 'L00006'; actie = 'klas'; klas = '1AB' } | Should -Match 'Plan uitgevoerd'
        (Get-MockUser L00006).Class | Should -Be '1AB'
    }

    It 'toont runs met rapport, zonder accesscode of wachtwoorden' {
        $runs = (Invoke-WebRequest "$base/runs").Content
        $run = Get-StateRun -Database $db -Last 1
        $runs | Should -Match $run.RunId
        $page = (Invoke-WebRequest "$base/runs/$($run.RunId)").Content
        $page | Should -Match 'Klas wijzigen'
        $page | Should -Match 'Gestart door beheer op'
        $text = $runs + $page + (Get-Content $log -Raw)
        if ($env:SMARTSCHOOL_ACCESSCODE) { $text | Should -Not -Match ([regex]::Escape($env:SMARTSCHOOL_ACCESSCODE)) }
        foreach ($row in Get-ChildItem (Join-Path $TestDrive 'out') -Filter 'wachtwoorden-*' | Import-Csv -Delimiter ';') {
            $text | Should -Not -Match ([regex]::Escape([Net.WebUtility]::HtmlEncode($row.Startwachtwoord)))
        }
    }
}
