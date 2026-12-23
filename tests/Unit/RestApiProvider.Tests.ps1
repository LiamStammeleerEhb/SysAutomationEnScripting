BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/Connect-FakeMemberApi.ps1"

    $member = @{ Url = 'https://leden.test'; Secret = 'proef'; ListPath = '/members'; ListField = 'data'; NextField = 'next'; CreatePath = '/members'; UpdatePath = '/members/{id}' }
    function New-Provider([hashtable]$Extra = @{}) {
        $settings = $member.Clone()
        foreach ($k in $Extra.Keys) { $settings[$k] = $Extra[$k] }
        New-RestApiProvider -Settings $settings
    }
    function Invoke-Op($Provider, $Operation, $Arguments = @()) {
        $r = Invoke-ProviderOperation -Provider $Provider -Operation $Operation -ArgumentList $Arguments
        $r.Error | Should -BeNullOrEmpty
        $r.Output
    }
    function Get-OpError($Provider, $Operation, $Arguments = @()) { (Invoke-ProviderOperation -Provider $Provider -Operation $Operation -ArgumentList $Arguments).Error }
    function Get-Body($Request) { [Text.Encoding]::UTF8.GetString($Request.Body) }
    function New-Json($Data) { ConvertTo-Json $Data -Depth 9 -Compress }
    $sara = New-Student -InternalNumber '0101' -FirstName 'Zoë' -LastName "D'Hondt" -ClassCode '1AA'
}
AfterAll { Remove-Module RestApi, MemberApi -ErrorAction Ignore }

Describe 'Extensie REST API' {
    Context 'Instellingen' {
        BeforeAll { Set-FakeRestAnswer @(@{ StatusCode = 200; Text = '[]' }) | Out-Null }

        It 'weigert <Why>' -ForEach @(
            @{ Why = 'HTTP naar een andere computer'; S = @{ Url = 'http://leden.test' }; M = '*HTTPS*' }
            @{ Why = 'een adres dat op localhost lijkt'; S = @{ Url = 'http://localhost.leden.test' }; M = '*HTTPS*' }
            @{ Why = 'geen volledig adres'; S = @{ Url = 'leden' }; M = '*volledig adres*' }
            @{ Why = 'een ander protocol'; S = @{ Url = 'file:///etc/passwd' }; M = '*volledig adres*' }
            @{ Why = 'aanmeldgegevens in het adres'; S = @{ Url = 'https://a:b@leden.test' }; M = '*aanmeldgegevens*' }
            @{ Why = 'Basic zonder gebruikersnaam'; S = @{ Auth = 'Basic' }; M = '*gebruikersnaam*' }
            @{ Why = 'een ongeldige headernaam'; S = @{ Auth = 'Header'; AuthName = "X: y" }; M = '*header*' }
            @{ Why = 'een pad zonder /'; S = @{ ListPath = 'members' }; M = '*beginnen*' }
            @{ Why = 'een pad met ..'; S = @{ ListPath = '/a/../b' }; M = '*pad*' }
            @{ Why = 'wijzigen zonder {id}'; S = @{ UpdatePath = '/members' }; M = '*{id}*' }
            @{ Why = 'een onbekende plaatshouder'; S = @{ UpdatePath = '/members/{nummer}' }; M = '*{nummer}*' }
            @{ Why = '{id} bij aanmaken'; S = @{ CreatePath = '/members/{id}' }; M = '*{id}*' }
            @{ Why = 'internnummer en gebruikersnaam weglaten'; S = @{ Fields = @{ InternalNumber = '-'; Username = '-' } }; M = '*terug te vinden*' }
            @{ Why = 'een pad met {internnummer} zonder dat veld'; S = @{ UpdatePath = '/m/{internnummer}'; Fields = @{ InternalNumber = '-' } }; M = '*{internnummer}*' }
            @{ Why = 'dubbele veldnamen'; S = @{ Fields = @{ LastName = 'username' } }; M = '*twee keer*' }
            @{ Why = 'gelijke statuswaarden'; S = @{ InactiveValue = 'true' }; M = '*gelijk*' }
            @{ Why = 'twee soorten pagina''s'; S = @{ PageParameter = 'page' }; M = '*niet allebei*' }
            @{ Why = 'geen geheim'; S = @{ Secret = $null }; M = '*ontbreekt*' }
        ) { { New-Provider $S } | Should -Throw $M }

        It 'HTTP kan voor <Url>' -ForEach @(@{ Url = 'http://127.0.0.1:8081' }, @{ Url = 'http://localhost:8081/' }) {
            { New-Provider @{ Url = $Url } } | Should -Not -Throw
        }

        It 'het manifest beschrijft precies wat de extensie kent, met dezelfde standaardnamen' {
            $type = Get-ExtensionType | Where-Object Type -EQ 'RestApi'
            $type.Error | Should -BeNullOrEmpty
            $context = (New-RestApiProvider -Settings @{ Url = 'https://leden.test'; Secret = 'x' }).Context
            @($type.Settings.Name | Sort-Object) | Should -Be @($context.Keys | Where-Object { $_ -ne 'Index' } | Sort-Object)
            foreach ($s in $type.Settings | Where-Object { $_.Default -and $_.Kind -ne 'Map' }) { $context[$s.Name] | Should -Be $s.Default -Because $s.Name }
            foreach ($f in ($type.Settings | Where-Object Name -EQ 'Fields').Fields) { $context.Fields[$f.Name] | Should -Be $f.Default -Because $f.Name }
        }
    }

    Context 'Tegen de test-API' {
        BeforeEach {
            $store = New-MemberStore -PageSize 2
            $requests = Connect-FakeMemberApi $store
        }

        It 'aanmelden met <Auth>' -ForEach @(@{ Auth = 'Bearer'; Name = '' }, @{ Auth = 'Header'; Name = '' }, @{ Auth = 'Basic'; Name = 'school' }) {
            { Invoke-Op (New-Provider @{ Auth = $Auth; AuthName = $Name }) GetState } | Should -Not -Throw
            Get-OpError (New-Provider @{ Auth = $Auth; AuthName = $Name; Secret = 'fout-geheim' }) GetState | Should -Match 'fout 401: Ongeldige sleutel'
        }

        It 'leest alle pagina''s en leest de lijst maar één keer per uitvoering' {
            $p = New-Provider
            foreach ($i in 1..5) { Invoke-Op $p NewAccount @((New-Student -InternalNumber "10$i" -FirstName A -LastName B -ClassCode '1AA'), "a.b$i", $null) | Out-Null }
            @($requests | Where-Object Method -EQ 'GET').Count | Should -Be 1
            @(Invoke-Op (New-Provider) GetState).Count | Should -Be 5
        }

        It 'PATCH stuurt enkel de wijziging; PUT ook wat wij niet beheren' {
            $p = New-Provider
            Invoke-Op $p NewAccount @($sara, 'zoe.dhondt', $null) | Out-Null
            Invoke-Op $p MoveClass @('1', '2AA') | Out-Null
            Get-Body $requests[-1] | Should -Be '{"class":"2AA"}'
            Invoke-Op (New-Provider @{ UpdateMethod = 'PUT' }) MoveClass @('1', '3AA') | Out-Null
            $store.Members[0].class | Should -Be '3AA'
            $store.Members[0].first_name | Should -Be 'Zoë'
        }

        It 'uitschakelen via een apart pad' {
            $p = New-Provider @{ DisablePath = '/members/{id}/deactivate' }
            Invoke-Op $p NewAccount @($sara, 'zoe.dhondt', $null) | Out-Null
            Invoke-Op $p DisableAccount @('1') | Out-Null
            $requests[-1].Uri.AbsolutePath | Should -Be '/members/1/deactivate'
            $store.Members[0].active | Should -BeFalse
        }

        It 'neemt nooit een account van iemand anders over' {
            $store.Members.Add([ordered]@{ id = 9; external_id = $null; username = 'zoe.dhondt'; first_name = 'L'; last_name = 'K'; class = $null; active = $true }) | Out-Null
            $p = New-Provider
            (Invoke-Op $p GetState).ExternalId | Should -Be '9'
            Get-OpError $p NewAccount @($sara, 'zoe.dhondt', $null) | Should -Match "'zoe.dhondt' bestaat al"
            $store.Members[0].external_id = '0101'; $store.Members[0].username = 'iemand'
            Get-OpError (New-Provider) NewAccount @($sara, 'zoe.dhondt', $null) | Should -Match 'al bij iemand anders'
            @($requests | Where-Object Method -NE 'GET').Count | Should -Be 0
        }

        It 'weigert een verkeerde veldnaam voor het internnummer in plaats van dubbel aan te maken' {
            $p = New-Provider
            Invoke-Op $p NewAccount @($sara, 'zoe.dhondt', $null) | Out-Null
            $wrong = New-Provider @{ Fields = @{ InternalNumber = 'nummer' } }
            Get-OpError $wrong GetState | Should -Match "Geen enkel record heeft het veld 'nummer'"
            Get-OpError $wrong NewAccount @($sara, 'x.y', $null) | Should -Match 'Geen enkel record'
            $store.Members.Count | Should -Be 1
        }

        It 'werkt zonder veld voor het internnummer: het ID van het programma volstaat' {
            $p = New-Provider @{ Fields = @{ InternalNumber = '-' } }
            $id = (Invoke-Op $p NewAccount @($sara, 'zoe.dhondt', $null)).ExternalId
            $id | Should -Be '1'
            Get-Body ($requests | Where-Object Method -EQ 'POST') | Should -Not -Match '0101'
            Invoke-Op $p MoveClass @($id, '2AA') | Out-Null
            $store.Members[0].class | Should -Be '2AA'
        }

        It 'dubbel nummer in het programma is een fout' {
            foreach ($i in 1, 2) { $store.Members.Add([ordered]@{ id = 7; external_id = "$i"; username = "u$i"; first_name = ''; last_name = 'x'; class = ''; active = $true }) | Out-Null }
            Get-OpError (New-Provider) GetState | Should -Match 'meer dan één keer'
        }
    }

    Context 'Andere API''s' {
        It 'geneste velden, tekst als status, en een veld dat niet bestaat' {
            $requests = Set-FakeRestAnswer @(
                @{ StatusCode = 200; Text = New-Json @(@{ uid = 5; profile = @{ nr = '7'; group = 'x' }; state = 'on' }) }
                @{ StatusCode = 200; Text = New-Json @{ user = @{ uid = 6; profile = @{ nr = '0101' } } } }
                @{ StatusCode = 204; Text = '' }
            )
            $p = New-Provider @{ ListField = ''; NextField = ''; ActiveValue = 'on'; InactiveValue = 'off'; Fields = @{ Id = 'uid'; InternalNumber = 'profile.nr'; ClassCode = 'profile.group'; Status = 'state'; Username = '-' } }
            Invoke-Op $p NewAccount @($sara, 'zoe.dhondt', $null) | Out-Null
            $body = Get-Body $requests[1] | ConvertFrom-Json
            $body.profile.nr | Should -Be '0101'
            $body.profile.group | Should -Be '1AA'
            $body.state | Should -Be 'on'
            $body.PSObject.Properties.Name | Should -Not -Contain 'username'
            Invoke-Op $p DisableAccount @('6') | Out-Null
            $requests[2].Uri.AbsolutePath | Should -Be '/members/6'
            Get-Body $requests[2] | Should -Be '{"state":"off"}'
        }

        It 'volgt paginanummers tot een lege pagina en de Link-header' {
            $requests = Set-FakeRestAnswer @(@{ StatusCode = 200; Text = '[{"id":1,"external_id":"1"}]' }, @{ StatusCode = 200; Text = '[{"id":2,"external_id":"2"}]' }, @{ StatusCode = 200; Text = '[]' })
            @(Invoke-Op (New-Provider @{ ListField = ''; NextField = ''; PageParameter = 'p' }) GetState).Count | Should -Be 2
            $requests.Uri.Query | Should -Be @('?p=1', '?p=2', '?p=3')
            Set-FakeRestAnswer @(@{ StatusCode = 200; Text = '[{"id":1,"external_id":"1"}]'; Link = '<https://leden.test/a>; rel="prev", <https://leden.test/members?c=2>; rel="next"' }, @{ StatusCode = 200; Text = '[{"id":2,"external_id":"2"}]' }) | Out-Null
            @(Invoke-Op (New-Provider @{ ListField = ''; NextField = '' }) GetState).Count | Should -Be 2
        }

        It 'stopt bij <Why>' -ForEach @(
            @{ Why = 'een volgende pagina op een andere server'; A = @(@{ StatusCode = 200; Text = '{"data":[],"next":"https://elders.test/x"}' }); S = @{}; M = 'andere server' }
            @{ Why = 'pagina''s in een lus'; A = @(@{ StatusCode = 200; Text = '{"data":[],"next":"/members"}' }); S = @{}; M = 'herhalen' }
            @{ Why = 'een genegeerd paginanummer'; A = @(@{ StatusCode = 200; Text = '{"data":[{"external_id":"1"}]}' }); S = @{ NextField = ''; PageParameter = 'p' }; M = 'negeert' }
            @{ Why = 'een onvolledige lijst'; A = @(@{ StatusCode = 200; Text = '{"data":[{"external_id":"1"}],"total":30}' }); S = @{}; M = '1 van 30' }
            @{ Why = 'geen lijst'; A = @(@{ StatusCode = 200; Text = '{"items":[]}' }); S = @{}; M = 'Velden in het antwoord: items' }
            @{ Why = 'geen JSON'; A = @(@{ StatusCode = 200; Text = '<html>' }); S = @{}; M = 'geen JSON' }
            @{ Why = 'een doorverwijzing'; A = @(@{ StatusCode = 302; Text = '' }); S = @{}; M = 'verwijst door' }
        ) {
            Set-FakeRestAnswer $A | Out-Null
            Get-OpError (New-Provider $S) GetState | Should -Match $M
        }

        It 'het geheim staat nooit in een foutmelding' {
            Set-FakeRestAnswer @(@{ StatusCode = 403; Text = '{"error":{"message":"sleutel proef-geheim geweigerd"}}' }) | Out-Null
            Get-OpError (New-Provider @{ Secret = 'proef-geheim' }) GetState | Should -Match 'sleutel \*\*\* geweigerd'
            Set-FakeRestAnswer @(@{ Throw = 'proef-geheim onbereikbaar' }) | Out-Null
            Get-OpError (New-Provider @{ Secret = 'proef-geheim' }) GetState | Should -Match 'verbinding mislukt \(\*\*\* onbereikbaar\)'
        }

        It 'wacht en herhaalt bij 429' {
            Mock Start-Sleep { } -ModuleName RestApi
            $requests = Set-FakeRestAnswer @(@{ StatusCode = 429; Text = ''; RetryAfter = '7' }, @{ StatusCode = 200; Text = '{"data":[]}' })
            Invoke-Op (New-Provider) GetState | Should -BeNullOrEmpty
            $requests.Count | Should -Be 2
            Should -Invoke Start-Sleep -ModuleName RestApi -ParameterFilter { $Seconds -eq 7 } -Times 1 -Exactly
        }

        It 'meldt een nieuw account dat zonder internnummer bewaard is' {
            Set-FakeRestAnswer @(@{ StatusCode = 200; Text = '{"data":[]}' }, @{ StatusCode = 201; Text = '{"id":3}' }, @{ StatusCode = 200; Text = '{"data":[{"id":3,"external_id":null}]}' }) | Out-Null
            Get-OpError (New-Provider) NewAccount @($sara, 'zoe.dhondt', $null) | Should -Match 'staat daarna niet in de lijst'
        }
    }
}
