# Logica en pagina's van de webinterface, zonder Pode. De server zelf: tests/Integration/WebInterface.Tests.ps1.
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    Import-Module "$PSScriptRoot/../../web/WebLogic.psm1", "$PSScriptRoot/../../web/WebPage.psm1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"

    function New-Upload([string]$Name, [string]$Text) { @{ FileName = $Name; Bytes = [Text.Encoding]::UTF8.GetBytes($Text) } }
    function Add-ImportPlan([string]$Text = $script:List) { Add-WebPlan -Context $web -Kind Import -Upload @{ InputPath = New-Upload 'lijst.csv' $Text } }
    function Invoke-Approved([string]$Id) {
        Approve-WebPlan -Context $web -Id $Id | Should -BeTrue
        Invoke-WebPlan -Context $web -Id $Id
        $web.Plans[$Id]
    }
    function Get-TempUpload { Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'leerlingenbeheer-*' }
}

Describe 'Webinterface: logica' {
    BeforeEach {
        $script:List = "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;1AA`n1002;Tom;Janssens;1AB"
        $dir = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $dir | Out-Null
        $configPath = Join-Path $dir 'school.psd1'
        "@{ SchoolName = 'Test'; Providers = @{ Fake = @{ Enabled = `$true }; AD = @{ Enabled = `$false } }; ClassProgression = @{ '1AA' = '2AA'; '1AB' = @('2AB', '2AC') } }" |
            Set-Content $configPath
        $db = Join-Path $dir 'state.sqlite'
        $web = Initialize-WebContext -ConfigPath $configPath -DatabasePath $db -OutputPath (Join-Path $dir 'out') -Port 8090
        $script:fake = New-FakeProvider -Name 'Fake'
        Mock Initialize-AccountProvider -ModuleName WebLogic { $script:fake }
    }

    It 'aanvaardt enkel de eigen Host-header' {
        foreach ($ok in '127.0.0.1:8090', 'localhost:8090') { Test-WebHost -Context $web -HostHeader $ok | Should -BeTrue }
        foreach ($bad in 'evil.test:8090', '127.0.0.1', 'localhost:80', '127.0.0.1:8090.evil.test', '', $null) { Test-WebHost -Context $web -HostHeader $bad | Should -BeFalse }
    }

    It 'aanvaardt enkel het eigen token' {
        $web.Token.Length | Should -Be 64
        Test-WebToken -Context $web -Token $web.Token | Should -BeTrue
        foreach ($bad in '', $null, 'x', $web.Token.Substring(1)) { Test-WebToken -Context $web -Token $bad | Should -BeFalse }
    }

    It 'weigert uploads met verkeerd type, inhoud of grootte' {
        $csv = [Text.Encoding]::UTF8.GetBytes('a;b')
        { Save-WebUpload -FileName 'x.ps1' -Bytes $csv -Extension '.csv' } | Should -Throw '*ongeldig type*'
        { Save-WebUpload -FileName 'x.xlsx' -Bytes $csv -Extension '.csv' } | Should -Throw '*ongeldig type*'
        { Save-WebUpload -FileName 'x.xlsx' -Bytes $csv -Extension '.csv', '.xlsx' } | Should -Throw '*geen geldig Excel*'
        { Save-WebUpload -FileName 'x.csv' -Bytes ([byte[]](0x50, 0x4B, 3, 4, 0)) -Extension '.csv' } | Should -Throw '*geen CSV*'
        { Save-WebUpload -FileName 'x.csv' -Bytes ([byte[]]@()) -Extension '.csv' } | Should -Throw '*leeg*'
        { Save-WebUpload -FileName 'x.csv' -Bytes ([byte[]]::new(5MB + 1)) -Extension '.csv' } | Should -Throw '*te groot*'
    }

    It 'gebruikt de opgegeven bestandsnaam nooit als pad en ruimt uploads op' {
        $path = Save-WebUpload -FileName '../../etc/geheim.csv' -Bytes ([Text.Encoding]::UTF8.GetBytes('a')) -Extension '.csv'
        Split-Path $path -Leaf | Should -Match '^leerlingenbeheer-[0-9a-f-]{36}\.csv$'
        (Split-Path $path -Parent).TrimEnd('/\') | Should -Be ([IO.Path]::GetTempPath().TrimEnd('/\'))
        Remove-Item $path

        Add-ImportPlan | Out-Null
        { Add-ImportPlan 'Verkeerd;Kolommen' } | Should -Throw
        Get-TempUpload | Should -BeNullOrEmpty
    }

    It 'maakt een plan zonder iets te wijzigen' {
        $voor = Get-StateFingerprint -Database $db
        $entry = $web.Plans[(Add-ImportPlan)]
        $entry.Status | Should -Be 'Open'
        $entry.Plan.Items.Count | Should -Be 2
        Get-StateFingerprint -Database $db | Should -Be $voor
        $script:fake.Context.Calls | Should -BeNullOrEmpty
        Get-StateRun -Database $db | Should -BeNullOrEmpty
    }

    It 'stopt bij ongeldige rijen, met de rijen en zonder tijdelijk pad' {
        try { Add-ImportPlan "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;1AA`n1002;;Janssens;1AB"; throw 'geen fout' }
        catch { $fout = $_.Exception }
        $fout.Message | Should -Be "1 ongeldige rij(en) in 'lijst.csv'; corrigeer de lijst."
        $fout.Data['RowErrors'] | Should -Match 'Rij 3'
        $web.Plans.Count | Should -Be 0
    }

    It 'leest ook een Excel-lijst' {
        $xlsx = Join-Path $TestDrive "lijst-$([guid]::NewGuid()).xlsx"
        $script:List | ConvertFrom-Csv -Delimiter ';' | Export-Excel -Path $xlsx
        $id = Add-WebPlan -Context $web -Kind Import -Upload @{ InputPath = @{ FileName = 'Lijst.XLSX'; Bytes = [IO.File]::ReadAllBytes($xlsx) } }
        $web.Plans[$id].Plan.Items.InternalNumber | Should -Be @('1001', '1002')
    }

    It 'toont ook waarschuwingen over de invoer' {
        $id = Add-ImportPlan "$script:List`n1002;Tom;Dubbel;1AB"
        $web.Plans[$id].Warnings | Should -Match "'1002' komt dubbel voor"
    }

    It 'goedkeuren voert het plan precies één keer uit' {
        $id = Add-ImportPlan
        $entry = Invoke-Approved $id
        $entry.Status | Should -Be 'Done'
        $entry.RunId | Should -Not -BeNullOrEmpty
        @(Import-Csv $entry.PasswordPath -Delimiter ';').Count | Should -Be 2
        $entry.RollbackPath | Should -BeNullOrEmpty
        $script:fake.Context.Calls | Should -Be @('NewAccount:1001', 'NewAccount:1002')

        Approve-WebPlan -Context $web -Id $id | Should -BeFalse
        Invoke-WebPlan -Context $web -Id $id
        $script:fake.Context.Calls.Count | Should -Be 2
        @(Get-StateRun -Database $db).Count | Should -Be 1
    }

    It 'weigert een onbekend of leeg plan' {
        Approve-WebPlan -Context $web -Id 'bestaat-niet' | Should -BeFalse
        Invoke-Approved (Add-ImportPlan) | Out-Null
        $leeg = Add-ImportPlan
        $web.Plans[$leeg].Plan.Items | Should -BeNullOrEmpty
        Approve-WebPlan -Context $web -Id $leeg | Should -BeFalse
    }

    It 'weigert een plan als er intussen een andere run was' {
        $a = Add-ImportPlan
        $b = Add-ImportPlan
        Invoke-Approved $a | Out-Null
        Approve-WebPlan -Context $web -Id $b | Should -BeFalse
        $web.Plans[$b].Status | Should -Be 'Refused'
        $web.Plans[$b].Message | Should -Match 'andere run'
    }

    It 'weigert een tweede uitvoering zolang de eerste loopt' {
        $a = Add-ImportPlan
        $b = Add-ImportPlan
        Approve-WebPlan -Context $web -Id $a | Should -BeTrue
        Approve-WebPlan -Context $web -Id $b | Should -BeFalse
        $web.Plans[$b].Message | Should -Match 'loopt al'
    }

    It 'weigert na een configwijziging of na een uur' {
        $a = Add-ImportPlan
        $b = Add-ImportPlan
        $web.Plans[$a].CreatedAt = [datetime]::UtcNow.AddMinutes(-61)
        Approve-WebPlan -Context $web -Id $a | Should -BeFalse
        $web.Plans[$a].Message | Should -Match 'ouder dan een uur'
        Add-Content $configPath '# gewijzigd'
        Approve-WebPlan -Context $web -Id $b | Should -BeFalse
        $web.Plans[$b].Message | Should -Match 'configuratie'
    }

    It 'weigert als de state na de goedkeuring nog wijzigt, en laat geen rollback-bestand achter' {
        Invoke-Approved (Add-ImportPlan) | Out-Null
        $id = Add-WebPlan -Context $web -Kind JaarOvergang -EffectiveDate '2027-09-01'
        Approve-WebPlan -Context $web -Id $id | Should -BeTrue
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Start-StateRun -Database $db -Kind Manual | Out-Null }
        Invoke-WebPlan -Context $web -Id $id
        $web.Plans[$id].Status | Should -Be 'Refused'
        $web.Plans[$id].Message | Should -Match 'gewijzigd'
        Get-ChildItem $web.OutputPath -Filter 'rollback-*' | Should -BeNullOrEmpty
        $script:fake.Context.Calls | Should -Not -Contain 'MoveClass:1001:2AA'
    }

    It 'weigert als het script op hetzelfde moment uitvoert' {
        $id = Add-ImportPlan
        Approve-WebPlan -Context $web -Id $id | Should -BeTrue
        $slot = InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Lock-StateDatabase -Database $db }
        try { Invoke-WebPlan -Context $web -Id $id } finally { $slot.Dispose() }
        $web.Plans[$id].Status | Should -Be 'Refused'
        $script:fake.Context.Calls | Should -BeNullOrEmpty
    }

    It 'jaarovergang: rollback-bestand, keuzelijst en blijvers; Pending blijft zichtbaar' {
        Invoke-Approved (Add-ImportPlan) | Out-Null
        $entry = Invoke-Approved (Add-WebPlan -Context $web -Kind JaarOvergang -EffectiveDate '2027-09-01')
        $entry.Status | Should -Be 'Done'
        (Import-StudentList $entry.RollbackPath).ClassCode | Should -Be @('1AA', '1AB')
        $overview = Get-WebOverview -Context $web
        $overview.Pending.InternalNumber | Should -Be '1002'
        $overview.Pending[0].Targets | Should -Be @('2AB', '2AC')

        $entry = Invoke-Approved (Add-WebPlan -Context $web -Kind JaarOvergang -EffectiveDate '2027-09-01' -Upload @{
                ChoicePath   = New-Upload 'zelfde.csv' "Internnummer;Klas`n1002;2AC"
                RepeaterPath = New-Upload 'zelfde.csv' "Internnummer`n9999"
            })
        $entry.Status | Should -Be 'Done'
        $entry.Warnings -join '|' | Should -Match "'9999' genegeerd"
        (Get-StateStudent -Database $db).ClassCode | Should -Be @('2AA', '2AC')
        (Get-WebOverview -Context $web).Pending | Should -BeNullOrEmpty
    }

    It 'jaarovergang voert niets uit als het rollback-bestand niet lukt' {
        Invoke-Approved (Add-ImportPlan) | Out-Null
        Mock Export-StateSnapshot -ModuleName WebLogic { throw 'schijf vol' }
        $entry = Invoke-Approved (Add-WebPlan -Context $web -Kind JaarOvergang -EffectiveDate '2027-09-01')
        $entry.Status | Should -Be 'Failed'
        $entry.Message | Should -Match 'schijf vol'
        $entry.RunId | Should -BeNullOrEmpty
        $script:fake.Context.Calls | Should -Not -Contain 'MoveClass:1001:2AA'
    }

    It 'meldt een actie die lukte maar niet in de state raakte; gewone fouten staan enkel in het rapport' {
        Mock Set-StateAccount -ModuleName Leerlingenbeheer { throw 'state op slot' }
        (Invoke-Approved (Add-ImportPlan)).Message | Should -Match "'1001' uitgevoerd maar state niet bijgewerkt"
        $script:fake = New-FakeProvider -Name 'Fake' -FailOn NewAccount
        $entry = Invoke-Approved (Add-ImportPlan)
        $entry.Status | Should -Be 'Done'
        $entry.Message | Should -BeNullOrEmpty
    }

    It 'overzicht toont providers en meldt een kapotte config' {
        $overview = Get-WebOverview -Context $web
        ($overview.Providers | Where-Object Name -EQ 'AD').Enabled | Should -BeFalse
        Set-Content $configPath '@{ }'
        (Get-WebOverview -Context $web).ConfigError | Should -Match 'SchoolName'
        Remove-Item $configPath
        (Get-WebOverview -Context $web).ConfigError | Should -Match 'bestaat niet'
        { Add-ImportPlan } | Should -Throw '*bestaat niet*'
    }
}

Describe 'Webinterface: pagina''s' {
    BeforeEach {
        $configPath = Join-Path $TestDrive "school-$([guid]::NewGuid()).psd1"
        "@{ SchoolName = '<b>School</b>'; Providers = @{ Fake = @{ Enabled = `$true } } }" | Set-Content $configPath
        $db = Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite"
        $web = Initialize-WebContext -ConfigPath $configPath -DatabasePath $db -OutputPath (Join-Path $TestDrive "out-$([guid]::NewGuid())")
        $script:fake = New-FakeProvider -Name 'Fake'
        Mock Initialize-AccountProvider -ModuleName WebLogic { $script:fake }
        $script:List = "Internnummer;Voornaam;Naam;Klas`n1001;<script>alert(1)</script>;Peeters;1AA"
    }

    It 'codeert gegevens uit lijst, config en foutmeldingen' {
        $id = Add-WebPlan -Context $web -Kind Import -Upload @{ InputPath = New-Upload '"><img src=x>.csv' $script:List }
        $pages = @(
            ConvertTo-WebPlanPage -Entry $web.Plans[$id] -Token $web.Token
            ConvertTo-WebOverviewPage -Overview (Get-WebOverview -Context $web)
            ConvertTo-WebImportPage -Token $web.Token -Exception ([Exception]::new('<img src=x>'))
        ) -join ''
        $pages | Should -Not -Match '<script|<img|<b>School'
        $pages | Should -Match '&lt;script&gt;'
    }

    It 'planpagina: knop enkel als het plan nog uitgevoerd mag worden' {
        $entry = $web.Plans[(Add-ImportPlan)]
        $page = ConvertTo-WebPlanPage -Entry $entry -Token $web.Token
        $page | Should -Match 'Goedkeuren en 1 actie'
        $page | Should -Match $web.Token
        ConvertTo-WebPlanPage -Entry $entry -Token $web.Token -Problem 'verouderd' | Should -Not -Match '<button'
    }

    It 'resultaat toont het pad van het exportbestand, nooit een wachtwoord' {
        $entry = Invoke-Approved (Add-ImportPlan)
        $password = (Import-Csv $entry.PasswordPath -Delimiter ';').Startwachtwoord
        $run = Get-StateRun -Database $db -RunId $entry.RunId -IncludeAudit
        $report = @(Get-SyncReport -Database $db -RunId $entry.RunId)
        $page = ConvertTo-WebPlanPage -Entry $entry -Token $web.Token -Run $run -Report $report
        $page | Should -Match ([regex]::Escape((Split-Path $entry.PasswordPath -Leaf)))
        $pages = $page + (ConvertTo-WebRunPage -Run $run -Report $report) + (ConvertTo-WebRunListPage -Run $run)
        $pages | Should -Not -Match ([regex]::Escape([Net.WebUtility]::HtmlEncode($password)))
    }

    It 'run met fouten toont de melding per leerling' {
        $script:fake = New-FakeProvider -Name 'Fake' -FailOn NewAccount
        $entry = Invoke-Approved (Add-ImportPlan)
        $run = Get-StateRun -Database $db -RunId $entry.RunId -IncludeAudit
        $page = ConvertTo-WebRunPage -Run $run -Report @(Get-SyncReport -Database $db -RunId $entry.RunId)
        $page | Should -Match 'NewAccount 1001: NewAccount faalt'
        $page | Should -Match 'Mislukt'
    }
}
