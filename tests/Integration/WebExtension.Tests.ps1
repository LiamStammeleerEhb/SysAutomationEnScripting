# Echte server (Pode), pagina Extensies. Heeft de Smartschool-testapp niet nodig.
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/WebServer.ps1"
    $root = Resolve-Path "$PSScriptRoot/../.."
    $config = Join-Path $TestDrive 'school.psd1'
    "@{ SchoolName = 'Test'; Providers = @{ Smartschool = @{ Enabled = `$false; Url = 'http://127.0.0.1:1/x'; Namespace = 'x' }; Bibliotheek = @{ Enabled = `$true; Type = 'CsvExport'; Path = '$TestDrive/bib.csv' } } }" | Set-Content $config
    $db = Join-Path $TestDrive 'state.sqlite'
    $log = Join-Path $TestDrive 'server.log'
    $base = 'http://127.0.0.1:18093'
    $api = $null
    $password = New-TestUser -Database $db -Username beheer -Role Beheerder
    $server = Start-WebServer -Port 18093 -ConfigPath $config -DatabasePath $db -OutputPath (Join-Path $TestDrive 'out') -Log $log
    $cookies = (Connect-TestUser -Base $base -Username beheer -Password $password).Cookies
    $PSDefaultParameterValues = @{ 'Invoke-WebRequest:WebSession' = { $s = [Microsoft.PowerShell.Commands.WebRequestSession]::new(); $s.Cookies = $cookies; $s } }
    $file = "itest-$([guid]::NewGuid().ToString('N'))"

    function Get-Page([string]$Path, [hashtable]$Headers = @{}) { Invoke-WebRequest "$base$Path" -Headers $Headers -SkipHttpErrorCheck }
    function Send([hashtable]$Body, [hashtable]$Headers = @{}) {
        $Body.token = Get-PageToken (Get-Page '/extensies').Content
        Invoke-WebRequest "$base/extensies" -Method Post -Body $Body -Headers $Headers -SkipHttpErrorCheck
    }
    function Wait-Plan([string]$Path) {
        foreach ($try in 1..120) {
            $page = (Get-Page $Path).Content
            if ($page -notmatch 'wordt uitgevoerd') { return $page }
            Start-Sleep -Milliseconds 250
        }
        throw 'Uitvoering duurt te lang.'
    }
    function New-ImportPlan {
        $form = @{ token = Get-PageToken (Get-Page '/import').Content; InputPath = Get-Item "$root/examples/leerlingen.csv" }
        $response = Invoke-WebRequest "$base/import" -Method Post -Form $form -SkipHttpErrorCheck
        $response.StatusCode | Should -Be 200
        $response.BaseResponse.RequestMessage.RequestUri.AbsolutePath
    }
}

AfterAll {
    if ($api -and -not $api.HasExited) { $api.Kill() }
    if ($server -and -not $server.HasExited) { $server.Kill() }
    if ($file) { Remove-Item "$root/out/extensies/$file.csv" -ErrorAction Ignore }
}

Describe 'Extensies via de webinterface' {
    It 'toevoegen, testen, aanzetten, importeren en downloaden' {
        (Get-Page '/extensies/toevoegen?soort=CsvExport').Content | Should -Match 'veld:Columns:LastName'
        $bad = Send @{ actie = 'toevoegen'; soort = 'CsvExport'; naam = 'Refter'; 'veld:Path' = '../x'; 'veld:Delimiter' = ';' }
        $bad.StatusCode | Should -Be 400
        $bad.Content | Should -Match 'value="Refter"'

        (Send @{ actie = 'toevoegen'; soort = 'CsvExport'; naam = 'Refter'; 'veld:Path' = $file; 'veld:Delimiter' = "`t"; 'veld:Columns:LastName' = 'Achternaam' }).StatusCode | Should -Be 200
        (Get-Page '/extensies/bestand?naam=Refter').StatusCode | Should -Be 404
        (Send @{ actie = 'testen'; naam = 'Refter' }).Content | Should -Match 'Refter werkt: 0 account'
        Send @{ actie = 'aan'; naam = 'Refter' } | Out-Null
        (Get-Extension -Database $db -ConfigPath $config -Name Refter).Enabled | Should -BeTrue

        $plan = New-ImportPlan
        $token = Get-PageToken (Get-Page $plan).Content
        Invoke-WebRequest "$base$plan" -Method Post -Body @{ token = $token } | Out-Null
        Wait-Plan $plan | Out-Null
        $download = Get-Page '/extensies/bestand?naam=Refter'
        "$($download.Headers['Content-Disposition'])" | Should -Be "attachment; filename=`"$file.csv`""
        [Text.Encoding]::UTF8.GetString($download.RawContentStream.ToArray()) | Should -Match "Gebruikersnaam`tAchternaam`t"
        (Send @{ actie = 'verwijderen'; naam = 'Refter' }).Content | Should -Match 'historiek'
    }

    It 'een wijziging maakt een open plan ongeldig' {
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Invoke-StateQuery -Database $db -Query "UPDATE students SET class_code = 'XX' WHERE rowid = (SELECT min(rowid) FROM students)" | Out-Null }
        $plan = New-ImportPlan
        Send @{ actie = 'uit'; naam = 'Bibliotheek' } | Out-Null
        (Get-Page $plan).Content | Should -Match 'extensie zijn gewijzigd'
    }

    It 'geheim: bewaard en nooit terug getoond, geweigerd achter een proxy zonder HTTPS' {
        $value = "Proef-$([guid]::NewGuid())"
        $form = @{ actie = 'geheim'; naam = 'Smartschool'; sleutel = 'AccessCode'; geheim = $value }
        $refused = Send $form.Clone() @{ 'X-Forwarded-Proto' = 'http' }
        $refused.StatusCode | Should -Be 400
        $refused.Content | Should -Not -Match $value
        (Get-Page '/extensies/bewerken?naam=Smartschool' @{ 'X-Forwarded-Proto' = 'http' }).Content | Should -Not -Match 'type="password"'
        $ok = Send $form.Clone()
        $ok.StatusCode | Should -Be 200
        $ok.Content | Should -Match 'Ingesteld'
        $ok.Content | Should -Not -Match $value
        Get-Content $log, "$log.err" -Raw | Should -Not -Match $value
        # Testen gebruikt het geheim echt: niet meer 'geen AccessCode', wel een mislukte verbinding.
        (Send @{ actie = 'testen'; naam = 'Smartschool' }).Content | Should -Match 'verbinding mislukt'
    }

    It 'REST API: toevoegen, geheim, testen, importeren en uitschrijven tegen de test-API' {
        $value = "Proef-$([guid]::NewGuid())"
        $env:REST_MOCK_KEY = $value
        $script:api = Start-Process pwsh -PassThru -RedirectStandardOutput "$TestDrive/api.log" -RedirectStandardError "$TestDrive/api.err" -ArgumentList '-NoLogo', '-NonInteractive', '-File', "`"$root/mock/rest/server.ps1`"", '-Port', 18094, '-PageSize', 3
        $env:REST_MOCK_KEY = $null
        foreach ($try in 1..60) { try { Invoke-WebRequest 'http://127.0.0.1:18094/_mock/health' -TimeoutSec 2 | Out-Null; break } catch { Start-Sleep -Milliseconds 500 } }

        (Get-Page '/extensies/toevoegen?soort=RestApi').Content | Should -Match 'Nummer in het programma'
        (Send @{ actie = 'toevoegen'; soort = 'RestApi'; naam = 'Leden'; 'veld:Url' = 'http://10.0.0.1'; 'veld:ListPath' = '/members'; 'veld:CreatePath' = '/members'; 'veld:UpdatePath' = '/members/{id}' }).Content | Should -Match 'gebruik HTTPS'
        $added = Send @{ actie = 'toevoegen'; soort = 'RestApi'; naam = 'Leden'; 'veld:Url' = 'http://127.0.0.1:18094'; 'veld:Auth' = 'Bearer'; 'veld:ListPath' = '/members'; 'veld:ListField' = 'data'; 'veld:NextField' = 'next'
                'veld:CreatePath' = '/members'; 'veld:UpdatePath' = '/members/{id}' }
        $added.BaseResponse.RequestMessage.RequestUri.PathAndQuery | Should -Be '/extensies/bewerken?naam=Leden'
        $added.Content | Should -Match 'name="geheim"'
        (Send @{ actie = 'aan'; naam = 'Leden' }).Content | Should -Match 'Vul eerst'
        Send @{ actie = 'geheim'; naam = 'Leden'; sleutel = 'Secret'; geheim = 'verkeerd' } | Out-Null
        (Send @{ actie = 'testen'; naam = 'Leden' }).Content | Should -Match 'fout 401'
        Send @{ actie = 'geheim'; naam = 'Leden'; sleutel = 'Secret'; geheim = $value } | Out-Null
        (Send @{ actie = 'testen'; naam = 'Leden' }).Content | Should -Match 'Leden werkt: 0 account'
        Send @{ actie = 'aan'; naam = 'Leden' } | Out-Null

        $plan = New-ImportPlan
        Invoke-WebRequest "$base$plan" -Method Post -Body @{ token = Get-PageToken (Get-Page $plan).Content } | Out-Null
        Wait-Plan $plan | Out-Null
        $count = @(Get-StateStudent -Database $db -Status Active).Count
        $count | Should -BeGreaterThan 3
        (Send @{ actie = 'testen'; naam = 'Leden' }).Content | Should -Match "Leden werkt: $count account"

        $number = @(Get-StateStudent -Database $db -Status Active)[0].InternalNumber
        $leave = Invoke-WebRequest "$base/leerling" -Method Post -Body @{ token = Get-PageToken (Get-Page '/extensies').Content; nummer = $number; actie = 'uitschrijven' }
        $path = $leave.BaseResponse.RequestMessage.RequestUri.AbsolutePath
        Invoke-WebRequest "$base$path" -Method Post -Body @{ token = Get-PageToken $leave.Content } | Out-Null
        Wait-Plan $path | Out-Null
        (Get-StateAccount -Database $db -Provider Leden -InternalNumber $number).Enabled | Should -BeFalse
        $members = (Invoke-RestMethod 'http://127.0.0.1:18094/members' -Headers @{ 'X-Api-Key' = $value }).data
        ($members | Where-Object external_id -EQ $number).active | Should -BeFalse
        Get-Content $log, "$log.err" -Raw | Should -Not -Match $value
    }

    It 'onbekende naam geeft 404' {
        (Get-Page '/extensies/bewerken?naam=x').StatusCode | Should -Be 404
        (Get-Page '/extensies/toevoegen?soort=x').StatusCode | Should -Be 404
        (Get-Page '/extensies/bestand?naam=..%2Fx').StatusCode | Should -Be 404
    }
}
