# Logica en pagina's van de webinterface, zonder Pode. De server zelf: tests/Integration/WebInterface.Tests.ps1.
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    Import-Module "$PSScriptRoot/../../web/WebLogic.psm1", "$PSScriptRoot/../../web/WebPage.psm1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"

    # Pagina's en plannen horen bij een aangemelde gebruiker; login en rollen: tests/Unit/WebLogin.Tests.ps1.
    $admin = [pscustomobject]@{ Id = 1; Username = 'beheer'; DisplayName = 'Beheer'; Role = 'Beheerder'; MustChangePassword = $false; SessionVersion = 1 }
    function New-Upload([string]$Name, [string]$Text) { @{ FileName = $Name; Bytes = [Text.Encoding]::UTF8.GetBytes($Text) } }
    function Add-ImportPlan([string]$Text = $script:List, [switch]$Full) { Add-WebPlan -Context $web -User $admin -Kind Import -Full:$Full -Upload @{ InputPath = New-Upload 'lijst.csv' $Text } }
    function Invoke-Approved([string]$Id, [switch]$Leave) {
        Approve-WebPlan -Context $web -User $admin -Id $Id -AllowMassDisable:$Leave | Should -BeTrue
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
        $session = New-WebSession -Context $web -User $admin
        $script:fake = New-FakeProvider -Name 'Fake'
        Mock Initialize-AccountProvider -ModuleName WebLogic { $script:fake }
    }

    It 'voert een massale uitschrijving enkel uit na een aparte bevestiging' {
        Invoke-Approved (Add-ImportPlan "$List`n1003;Lien;Maes;1AB") | Out-Null
        $id = Add-ImportPlan "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;1AA" -Full
        ConvertTo-WebPlanPage -Entry $web.Plans[$id] -Session $session | Should -Match 'name="massaal" value="ja" required'
        Approve-WebPlan -Context $web -User $admin -Id $id | Should -BeFalse
        $web.Plans[$id].Status | Should -Be 'Open'
        ConvertTo-WebPlanPage -Entry $web.Plans[$id] -Session $session | Should -Match 'niets uitgevoerd'
        Approve-WebPlan -Context $web -User $admin -Id $id -AllowMassDisable | Should -BeTrue
        Invoke-WebPlan -Context $web -Id $id
        $web.Plans[$id].Status | Should -Be 'Done'
        @($fake.Context.Accounts.Values | Where-Object Enabled).Count | Should -Be 1
    }

    It 'schrijft zonder de keuze "volledige lijst" niemand uit, en toont wie er ontbreekt' {
        Invoke-Approved (Add-ImportPlan) | Out-Null
        $entry = Invoke-Approved (Add-ImportPlan "Voornaam;Naam;Klas`nSara;Peeters;1AB")
        $entry.Plan.Leavers | Should -BeNullOrEmpty
        @($fake.Context.Accounts.Values | Where-Object Enabled).Count | Should -Be 2
        $entry.Status = 'Open'
        $page = ConvertTo-WebPlanPage -Entry $entry -Session $session
        $page | Should -Match '1 actieve leerling staat niet in de lijst en blijft zoals hij is'
        $page | Should -Not -Match 'massaal'
    }

    It 'vraagt ook voor één uitschrijving uit een volledige lijst een bevestiging' {
        $rows = 1..12 | ForEach-Object { "$(2000 + $_);Kind$([char](64 + $_));Familie$([char](64 + $_));1AA" }
        $head = 'Internnummer;Voornaam;Naam;Klas'
        Invoke-Approved (Add-ImportPlan (@($head) + $rows -join "`n")) | Out-Null
        $id = Add-ImportPlan (@($head) + $rows[0..10] -join "`n") -Full
        $web.Plans[$id].Plan.MassDisable | Should -BeFalse
        ConvertTo-WebPlanPage -Entry $web.Plans[$id] -Session $session | Should -Match '(?s)1 leerling wordt uitgeschreven\..*name="massaal" value="ja" required> Ja, deze leerling mag'
        Approve-WebPlan -Context $web -User $admin -Id $id | Should -BeFalse
        Approve-WebPlan -Context $web -User $admin -Id $id -AllowMassDisable | Should -BeTrue
    }

    It 'importpagina: uitschrijven zit dichtgeklapt onder Anders en staat niet aan' {
        $page = ConvertTo-WebImportPage -Session $session
        $page | Should -Match '(?s)<details class="other"><summary>Anders….*name="volledig" value="ja">'
        $page | Should -Not -Match 'checked'
    }

    It 'aanvaardt enkel de eigen Host-header' {
        foreach ($ok in '127.0.0.1:8090', 'localhost:8090') { Test-WebHost -Context $web -HostHeader $ok | Should -BeTrue }
        foreach ($bad in 'evil.test:8090', '127.0.0.1', 'localhost:80', '127.0.0.1:8090.evil.test', '', $null) { Test-WebHost -Context $web -HostHeader $bad | Should -BeFalse }
    }

    It 'aanvaardt ook de ingestelde namen, met of zonder poort' {
        $named = Initialize-WebContext -ConfigPath $configPath -DatabasePath $db -OutputPath (Join-Path $dir 'out') -Port 8090 -HostName ' Leerlingen.School.Local ', '10.0.0.5', ''
        foreach ($ok in 'leerlingen.school.local', 'LEERLINGEN.school.local:8090', '10.0.0.5:8090', '10.0.0.5', '127.0.0.1:8090') { Test-WebHost -Context $named -HostHeader $ok | Should -BeTrue }
        foreach ($bad in 'leerlingen.school.local:80', 'evil.test', '10.0.0.6:8090', 'school.local', '', ':8090') { Test-WebHost -Context $named -HostHeader $bad | Should -BeFalse }
    }

    It 'aanvaardt enkel het eigen token' {
        $session.Token.Length | Should -Be 64
        Test-WebToken -Session $session -Token $session.Token | Should -BeTrue
        foreach ($bad in '', $null, 'x', $session.Token.Substring(1)) { Test-WebToken -Session $session -Token $bad | Should -BeFalse }
        Test-WebToken -Session (New-WebSession -Context $web -User $admin) -Token $session.Token | Should -BeFalse
        Test-WebToken -Session $null -Token '' | Should -BeFalse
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
        $id = Add-WebPlan -Context $web -User $admin -Kind Import -Upload @{ InputPath = @{ FileName = 'Lijst.XLSX'; Bytes = [IO.File]::ReadAllBytes($xlsx) } }
        $web.Plans[$id].Plan.Items.InternalNumber | Should -Be @('L00001', 'L00002')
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
        $script:fake.Context.Calls | Should -Be @('NewAccount:L00001', 'NewAccount:L00002')

        Approve-WebPlan -Context $web -User $admin -Id $id | Should -BeFalse
        Invoke-WebPlan -Context $web -Id $id
        $script:fake.Context.Calls.Count | Should -Be 2
        @(Get-StateRun -Database $db).Count | Should -Be 1
    }

    It 'weigert een onbekend of leeg plan' {
        Approve-WebPlan -Context $web -User $admin -Id 'bestaat-niet' | Should -BeFalse
        Invoke-Approved (Add-ImportPlan) | Out-Null
        $leeg = Add-ImportPlan
        $web.Plans[$leeg].Plan.Items | Should -BeNullOrEmpty
        Approve-WebPlan -Context $web -User $admin -Id $leeg | Should -BeFalse
    }

    It 'weigert een plan als er intussen een andere run was' {
        $a = Add-ImportPlan
        $b = Add-ImportPlan
        Invoke-Approved $a | Out-Null
        Approve-WebPlan -Context $web -User $admin -Id $b | Should -BeFalse
        $web.Plans[$b].Status | Should -Be 'Refused'
        $web.Plans[$b].Message | Should -Match 'andere run'
    }

    It 'weigert een tweede uitvoering zolang de eerste loopt' {
        $a = Add-ImportPlan
        $b = Add-ImportPlan
        Approve-WebPlan -Context $web -User $admin -Id $a | Should -BeTrue
        Approve-WebPlan -Context $web -User $admin -Id $b | Should -BeFalse
        $web.Plans[$b].Message | Should -Match 'loopt al'
    }

    It 'weigert na een configwijziging of na een uur' {
        $a = Add-ImportPlan
        $b = Add-ImportPlan
        $web.Plans[$a].CreatedAt = [datetime]::UtcNow.AddMinutes(-61)
        Approve-WebPlan -Context $web -User $admin -Id $a | Should -BeFalse
        $web.Plans[$a].Message | Should -Match 'ouder dan een uur'
        Add-Content $configPath '# gewijzigd'
        Approve-WebPlan -Context $web -User $admin -Id $b | Should -BeFalse
        $web.Plans[$b].Message | Should -Match 'configuratie'
    }

    It 'weigert als de state na de goedkeuring nog wijzigt, en laat geen rollback-bestand achter' {
        Invoke-Approved (Add-ImportPlan) | Out-Null
        $id = Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01'
        Approve-WebPlan -Context $web -User $admin -Id $id | Should -BeTrue
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Start-StateRun -Database $db -Kind Manual | Out-Null }
        Invoke-WebPlan -Context $web -Id $id
        $web.Plans[$id].Status | Should -Be 'Refused'
        $web.Plans[$id].Message | Should -Match 'gewijzigd'
        Get-ChildItem $web.OutputPath -Filter 'rollback-*' | Should -BeNullOrEmpty
        $script:fake.Context.Calls | Should -Not -Contain 'MoveClass:L00001:2AA'
    }

    It 'weigert als het script op hetzelfde moment uitvoert' {
        $id = Add-ImportPlan
        Approve-WebPlan -Context $web -User $admin -Id $id | Should -BeTrue
        $slot = InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Lock-StateDatabase -Database $db }
        try { Invoke-WebPlan -Context $web -Id $id } finally { $slot.Dispose() }
        $web.Plans[$id].Status | Should -Be 'Refused'
        $script:fake.Context.Calls | Should -BeNullOrEmpty
    }

    It 'jaarovergang: rollback-bestand, keuzelijst en blijvers; Pending blijft zichtbaar' {
        Invoke-Approved (Add-ImportPlan) | Out-Null
        $entry = Invoke-Approved (Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01')
        $entry.Status | Should -Be 'Done'
        (Import-StudentList $entry.RollbackPath).ClassCode | Should -Be @('1AA', '1AB')
        $overview = Get-WebOverview -Context $web
        $overview.Pending.InternalNumber | Should -Be 'L00002'
        $overview.Pending[0].Targets | Should -Be @('2AB', '2AC')

        $entry = Invoke-Approved (Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01' -Upload @{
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
        $entry = Invoke-Approved (Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01')
        $entry.Status | Should -Be 'Failed'
        $entry.Message | Should -Match 'schijf vol'
        $entry.RunId | Should -BeNullOrEmpty
        $script:fake.Context.Calls | Should -Not -Contain 'MoveClass:L00001:2AA'
    }

    It 'meldt een actie die lukte maar niet in de state raakte; gewone fouten staan enkel in het rapport' {
        Mock Set-StateAccount -ModuleName Leerlingenbeheer { throw 'state op slot' }
        (Invoke-Approved (Add-ImportPlan)).Message | Should -Match "'L00001' uitgevoerd maar state niet bijgewerkt"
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

Describe 'Webinterface: leerlingen' {
    BeforeEach {
        $dir = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $dir | Out-Null
        $configPath = Join-Path $dir 'school.psd1'
        "@{ SchoolName = 'Test'; Providers = @{ Fake = @{ Enabled = `$true }; AD = @{ Enabled = `$false } }; ClassProgression = @{ '1AA' = @('2AA', '2AB'); '1AB' = '2AB'; '2AA' = `$null; '2AB' = `$null } }" |
            Set-Content $configPath
        $db = Join-Path $dir 'state.sqlite'
        $web = Initialize-WebContext -ConfigPath $configPath -DatabasePath $db -OutputPath (Join-Path $dir 'out')
        $session = New-WebSession -Context $web -User $admin
        $script:fake = New-FakeProvider -Name 'Fake'
        Mock Initialize-AccountProvider -ModuleName WebLogic { $script:fake }
        $script:List = "Internnummer;Voornaam;Naam;Klas`n1001;Chloé;Van den Müller;1AA`n1002;Tom;Janssens;1AB`n1003;Sara;<b>Maes</b>;1AA`n1004;Elif;Yilmaz;1AA"
        Invoke-Approved (Add-ImportPlan) | Out-Null
        # L00002 wijkt af: klaswissel mislukt. L00004 wijkt af: uitschrijving mislukt.
        $script:fake.Context.FailOn = 'MoveClass', 'DisableAccount'
        Invoke-Approved (Add-ImportPlan ($script:List -replace '1AB', '1AC' -replace '\n1004.*', '') -Full) -Leave | Out-Null
        $script:fake.Context.FailOn = @()
        $script:fake.Context.Calls.Clear()
    }

    It 'zoekt zonder op hoofdletters of accenten te letten (<Zoek>)' -ForEach @(
        @{ Zoek = 'chloe'; Verwacht = 'L00001' }, @{ Zoek = 'MÜLLER'; Verwacht = 'L00001' }, @{ Zoek = 'muller chloé'; Verwacht = 'L00001' }
        @{ Zoek = '1002'; Verwacht = 'L00002' }, @{ Zoek = 'L00002'; Verwacht = 'L00002' }, @{ Zoek = 'tom.jans'; Verwacht = 'L00002' }, @{ Zoek = 'tom peeters'; Verwacht = $null }, @{ Zoek = '.*'; Verwacht = $null }
    ) { (Get-WebStudentList -Context $web -Search $Zoek).Students | ForEach-Object InternalNumber | Should -Be $Verwacht }

    It 'filtert op klas en status' {
        (Get-WebStudentList -Context $web).Total | Should -Be 3
        (Get-WebStudentList -Context $web -ClassCode '1AC').Students.InternalNumber | Should -Be 'L00002'
        (Get-WebStudentList -Context $web -Status 'uitgeschreven').Students.InternalNumber | Should -Be 'L00004'
        (Get-WebStudentList -Context $web -Status 'afwijkend').Students.InternalNumber | Should -Be @('L00002', 'L00004')
        (Get-WebStudentList -Context $web -Status 'alle').Total | Should -Be 4
        (Get-WebStudentList -Context $web -Status 'onzin' -Page 'x').Total | Should -Be 3
    }

    It 'verdeelt over pagina''s en behoudt de filters in de links' {
        InModuleScope WebLogic { $script:PageSize = 2 }
        try {
            $list = Get-WebStudentList -Context $web -Status 'alle' -Page '2'
            $list.PageCount | Should -Be 2
            $list.Students | Should -HaveCount 2
            (Get-WebStudentList -Context $web -Status 'alle' -Page '99').Page | Should -Be 2
            ConvertTo-WebStudentListPage -List $list | Should -Match 'href="/leerlingen\?status=alle&amp;pagina=1"'
        }
        finally { InModuleScope WebLogic { $script:PageSize = 100 } }
    }

    It 'overzicht telt afwijkingen apart van de gewenste toestand' {
        $overview = Get-WebOverview -Context $web
        $overview.StudentCount | Should -Be 3
        $overview.DeviatingCount | Should -Be 2
        $overview.Deviations | ForEach-Object { "$($_.Provider):$($_.Deviation):$($_.Count)" } | Should -Be @('Fake:OtherClass:1', 'Fake:StillActive:1')
        $page = ConvertTo-WebOverviewPage -Overview $overview
        $page | Should -Match '/leerlingen\?status=afwijkend'
        $page | Should -Match 'Fake: 1 andere klas'
    }

    It 'detail toont de afwijking, de laatste fout en de geschiedenis met link naar de run' {
        $detail = Get-WebStudent -Context $web -InternalNumber 'L00002'
        $detail.LastError.Solved | Should -BeFalse
        $page = ConvertTo-WebStudentPage -Detail $detail -Session $session
        $page | Should -Match 'Fake: het account zit in klas 1AB, gewenst is 1AC'
        $page | Should -Match 'Laatste fout'
        $page | Should -Match 'MoveClass faalt'
        $page | Should -Match "/runs/$($detail.History[0].RunId)"
        $page | Should -Match 'Klas wijzigen'
        $page | Should -Match 'WISA'
        Invoke-Approved (Add-WebStudentPlan -Context $web -User $admin -Action Move -InternalNumber L00002 -ClassCode '1AC') | Out-Null
        $script:fake.Context.Calls | Should -Be 'MoveClass:L00002:1AC'
        (Get-WebStudent -Context $web -InternalNumber 'L00002').LastError.Solved | Should -BeTrue
        (Get-WebOverview -Context $web).DeviatingCount | Should -Be 1
        Get-WebStudent -Context $web -InternalNumber '9999' | Should -BeNullOrEmpty
    }

    It 'klas wijzigen: plan van één leerling, met waarschuwing over WISA' {
        $entry = $web.Plans[(Add-WebStudentPlan -Context $web -User $admin -Action Move -InternalNumber L00001 -ClassCode '1AB' -ReturnUrl '/leerling?nummer=L00001')]
        $entry.Plan.Items.InternalNumber | Should -Be 'L00001'
        $page = ConvertTo-WebPlanPage -Entry $entry -Session $session
        $page | Should -Match 'WISA'
        $page | Should -Match 'Goedkeuren en uitvoeren'
        Invoke-Approved $entry.Id | Out-Null
        $script:fake.Context.Calls | Should -Be 'MoveClass:L00001:1AB'
        $entry.RollbackPath | Should -BeNullOrEmpty
    }

    It 'weigert een klas buiten de keuzelijst en een onvolledig formulier' {
        { Add-WebStudentPlan -Context $web -User $admin -Action Move -InternalNumber L00001 -ClassCode '9ZZ' } | Should -Throw '*Kies een klas uit de lijst*'
        $form = @{ FirstName = ' '; LastName = ''; ClassCode = '1AA'; BirthDate = '' }
        { Add-WebStudentPlan -Context $web -User $admin -Action Add -Form $form } | Should -Throw '*Voornaam, Naam*'
        $form.FirstName = 'A'; $form.LastName = 'B'; $form.BirthDate = '31/02/2014'
        { Add-WebStudentPlan -Context $web -User $admin -Action Add -Form $form } | Should -Throw '*geboortedatum*'
        $form.BirthDate = ''; $form.InternalNumber = 'L00001'
        { Add-WebStudentPlan -Context $web -User $admin -Action Add -Form $form } | Should -Throw '*al actief*'
        $web.Plans.Values | Where-Object Status -EQ 'Open' | Should -BeNullOrEmpty
    }

    It 'toevoegen lukt ook als er nog geen enkele leerling is' {
        $web.DatabasePath = Initialize-StateDatabase -Path (Join-Path $dir 'leeg.sqlite')
        $form = @{ FirstName = 'A'; LastName = 'B'; ClassCode = '2AA'; BirthDate = '' }
        $web.Plans[(Add-WebStudentPlan -Context $web -User $admin -Action Add -Form $form)].Plan.Items.InternalNumber | Should -Be 'L00001'
    }

    It 'toevoegen en heractiveren' {
        $form = @{ FirstName = 'Noé'; LastName = 'Claes'; ClassCode = '2AA'; BirthDate = '2014-03-02' }
        $entry = Invoke-Approved (Add-WebStudentPlan -Context $web -User $admin -Action Add -Form $form)
        $script:fake.Context.Calls | Should -Be 'NewAccount:L00005'
        (Import-Csv $entry.PasswordPath -Delimiter ';').Voornaam | Should -Be 'Noé'
        (Get-StateStudent -Database $db -InternalNumber L00005).BirthDate | Should -Be ([datetime]'2014-03-02')
        $form.InternalNumber = 'L00004'
        $web.Plans[(Add-WebStudentPlan -Context $web -User $admin -Action Add -Form $form)].Warnings -join '|' | Should -Match 'Elif Yilmaz.*Klopt het nummer'
    }

    It 'toevoegen vraagt het als de naam op een bestaande leerling lijkt' {
        $form = @{ InternalNumber = ''; FirstName = 'Elif'; LastName = 'Yilmas'; ClassCode = '1AA'; BirthDate = '' }
        try { Add-WebStudentPlan -Context $web -User $admin -Action Add -Form $form; throw 'geen fout' } catch { $exception = $_.Exception }
        $page = ConvertTo-WebStudentAddPage -Session $session -Class '1AA' -Form $form -Exception $exception
        $page | Should -Match '<input type="radio" name="InternalNumber" value="L00004" required>.*Dezelfde als Elif Yilmaz'
        $page | Should -Match 'value="NIEUW" required>'
        $page | Should -Not -Match 'type="hidden" name="InternalNumber"'
        $form.InternalNumber = 'NIEUW'
        $web.Plans[(Add-WebStudentPlan -Context $web -User $admin -Action Add -Form $form)].Plan.Items.InternalNumber | Should -Be 'L00005'
    }

    It 'import: vragen houden de lijst op de server, tot elk antwoord er is' {
        function New-List([string]$Text) { @{ FileName = 'lijst.csv'; Bytes = [Text.Encoding]::UTF8.GetBytes($Text) } }
        $r = Add-WebImport -Context $web -User $admin -Upload (New-List "Voornaam;Naam;Klas`nChloe;Van den Müller;1AA`nTom;Jansens;1AB`n<i>;Nieuw;1AA")
        $r.Questions.Key | Should -Be @('2', '3')
        $page = ConvertTo-WebQuestionPage -Session $session -Question $r
        $page | Should -Match 'name="rij:2" value="L00001"'
        $page | Should -Match '2 leerlingen uit lijst.csv lijken'
        $r = Add-WebImport -Context $web -User $admin -QuestionId $r.QuestionId -Answer @{ '2' = 'L00001' }
        $r.Questions.Key | Should -Be '3'
        { Add-WebImport -Context $web -User @{ Id = 999; Role = 'Beheerder' } -QuestionId $r.QuestionId } | Should -Throw '*niet meer geldig*'
        $done = Add-WebImport -Context $web -User $admin -QuestionId $r.QuestionId -Answer @{ '3' = 'NIEUW' }
        $entry = $web.Plans[$done.PlanId]
        $entry.Plan.Full | Should -BeFalse
        $entry.Plan.Leavers | Where-Object Status -EQ 'Active' | Should -BeNullOrEmpty   # L00004 was al uitgeschreven: enkel de mislukte actie opnieuw
        $entry.Plan.NewNumbers | Should -Be @('L00005', 'L00006')
        $entry.Matches.How | Should -Be 'Antwoord'
        $web.Questions.Count | Should -Be 0
        ConvertTo-WebPlanPage -Entry $entry -Session $session | Should -Match '(?s)herkend zonder nummer.*Jouw antwoord'
    }

    It 'uitschrijven zonder account is goed te keuren; hetzelfde plan zonder wijziging niet' {
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Set-StateStudent -Database $db -Student (New-Student -InternalNumber 3001 -FirstName A -LastName B -ClassCode 1AA) }
        $entry = $web.Plans[(Add-WebStudentPlan -Context $web -User $admin -Action Leave -InternalNumber 3001)]
        ConvertTo-WebPlanPage -Entry $entry -Session $session | Should -Match '<button>Goedkeuren</button>'
        (Invoke-Approved $entry.Id).Status | Should -Be 'Done'
        (Get-StateStudent -Database $db -InternalNumber 3001).Status | Should -Be 'Left'
        $leeg = Add-WebStudentPlan -Context $web -User $admin -Action Move -InternalNumber L00001 -ClassCode '1AA'
        Approve-WebPlan -Context $web -User $admin -Id $leeg | Should -BeFalse
    }

    It 'klaskeuzes in bulk: enkel wachtenden, enkel geldige doelen, leeg = blijft wachten' {
        Add-Content $configPath ''
        (Get-Content $configPath -Raw) -replace "'1AB' = '2AB'", "'1AB' = '2AB'; '1AC' = '2AB'" | Set-Content $configPath
        Invoke-Approved (Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01') | Out-Null
        $script:fake.Context.Calls.Clear()
        $overview = Get-WebOverview -Context $web
        $overview.Pending.InternalNumber | Should -Be @('L00003', 'L00001')
        $overview.EffectiveDate | Should -Be ([datetime]'2027-09-01')
        $page = ConvertTo-WebPromotionPage -Session $session -Overview $overview
        $page | Should -Match '<select name="keuze:L00001"[^>]*><option value="" selected>Nog niet beslist</option><option value="2AA">Naar 2AA</option><option value="2AB">Naar 2AB</option><option value="BLIJVER">Blijft zitten in 1AA</option></select>'
        $page | Should -Not -Match 'keuze:L00002'

        { Add-WebStudentPlan -Context $web -User $admin -Action Choice -Choice @{ 'L00001' = ''; 'L00003' = '' } } | Should -Throw '*minstens één*'
        { Add-WebStudentPlan -Context $web -User $admin -Action Choice -Choice @{ 'L00002' = '2AB' } } | Should -Throw "*'L00002' wacht niet*"
        { Add-WebStudentPlan -Context $web -User $admin -Action Choice -Choice @{ 'L00001' = '1AB' } } | Should -Throw '*ongeldig*'

        $entry = Invoke-Approved (Add-WebStudentPlan -Context $web -User $admin -Action Choice -Choice @{ 'L00001' = '2AB'; 'L00003' = '' } -ReturnUrl '/jaarovergang')
        $entry.Plan.EffectiveDate | Should -Be ([datetime]'2027-09-01')
        $entry.RollbackPath | Should -Not -BeNullOrEmpty
        $script:fake.Context.Calls | Should -Be @('EnsureClass:2AB', 'MoveClass:L00001:2AB')
        (Get-WebOverview -Context $web).Pending.InternalNumber | Should -Be 'L00003'
        ConvertTo-WebStudentPage -Detail (Get-WebStudent -Context $web -InternalNumber L00003) -Session $session | Should -Match 'Nog niet beslist voor schooljaar 2027-2028'
        ConvertTo-WebStudentPage -Detail (Get-WebStudent -Context $web -InternalNumber L00002) -Session $session | Should -Match 'Klas wijzigen: 1AC naar 2AB'
    }

    It 'blijft zitten: houdt de klas, wacht niet meer en schuift later niet door; de rest blijft wachten' {
        (Get-Content $configPath -Raw) -replace "'1AB' = '2AB'", "'1AB' = '2AB'; '1AC' = '2AB'" | Set-Content $configPath
        Invoke-Approved (Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01') | Out-Null
        $script:fake.Context.Calls.Clear()
        { Add-WebStudentPlan -Context $web -User $admin -Action Choice -Choice @{ 'L00002' = 'BLIJVER' } } | Should -Throw "*'L00002' wacht niet*"

        $entry = Invoke-Approved (Add-WebStudentPlan -Context $web -User $admin -Action Choice -Choice @{ 'L00001' = 'BLIJVER'; 'L00003' = '' } -ReturnUrl '/jaarovergang')
        $entry.Status | Should -Be 'Done'
        $script:fake.Context.Calls | Should -Not -Match 'MoveClass|DisableAccount'
        (Get-StateStudent -Database $db -InternalNumber L00001).ClassCode | Should -Be '1AA'
        (Get-StatePromotion -Database $db -Status Repeated).InternalNumber | Should -Be 'L00001'
        (Get-WebOverview -Context $web).Pending.InternalNumber | Should -Be 'L00003'

        $again = $web.Plans[(Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01')].Plan
        $again.Items | Where-Object InternalNumber -EQ 'L00001' | Should -BeNullOrEmpty
    }

    It 'jaarovergang: beslissing per klas, met uitzonderingen per leerling en lijsten ertussen' {
        (Get-Content $configPath -Raw) -replace "'1AB' = '2AB'", "'1AB' = '2AB'; '1AC' = `$null" | Set-Content $configPath
        Invoke-Approved (Add-ImportPlan ($script:List -replace '1AB', '1AC')) | Out-Null   # 1001, 1003, 1004 in 1AA; 1002 in 1AC (laatste jaar)
        $overview = Get-WebOverview -Context $web
        $overview.Promotable.ClassCode | Should -Be @('1AA', '1AC')
        $page = ConvertTo-WebPromotionPage -Session $session -Overview $overview -Choice @{ 'L00001' = 'BLIJVER' } -ClassDecision @{ '1AA' = '2AB' }
        $page | Should -Match '<select name="klas:1AA"[^>]*><option value="">Nog niet beslist</option><option value="2AA">Naar 2AA</option><option value="2AB" selected>'
        $page | Should -Match '<select name="klas:1AC"[^>]*><option value="" selected>Verlaat de school</option>'
        $page | Should -Match '<select name="keuze:L00001"[^>]*>.*?<option value="BLIJVER" selected>'
        [regex]::Matches($page, '<details open>').Count | Should -Be 1

        $date = @{ Context = $web; User = $admin; Kind = 'JaarOvergang'; EffectiveDate = '2027-09-01' }
        $upload = @{ ChoicePath = @{ FileName = 'k.csv'; Bytes = [Text.Encoding]::UTF8.GetBytes("Internnummer;Klas`n1001;2AA`n1003;2AA") } }
        { Add-WebPlan @date -Choice @{ '7777' = 'ONZEKER' } } | Should -Throw '*7777*'
        { Add-WebPlan @date -ClassDecision @{ '1AA' = '3ZZ' } } | Should -Throw '*ongeldig*'
        $entry = $web.Plans[(Add-WebPlan @date -Upload $upload -Choice @{ 'L00001' = 'BLIJVER'; 'L00002' = 'ONZEKER'; 'L00004' = '' } -ClassDecision @{ '1AA' = '2AB'; '1AC' = '' })]
        $of = @{}
        foreach ($p in $entry.Plan.Promotions) { $of[$p.InternalNumber] = "$($p.Status):$($p.ToClass)" }
        $of['L00001'] | Should -Be 'Repeated:1AA'
        $of['L00002'] | Should -Be 'Pending:'
        $of['L00003'] | Should -Be 'Promoted:2AA'
        $of['L00004'] | Should -Be 'Promoted:2AB'
        $entry.Plan.Leavers | Should -BeNullOrEmpty

        Invoke-Approved $entry.Id | Out-Null
        (Get-StateStudent -Database $db -InternalNumber L00002).Status | Should -Be 'Active'
        $overview = Get-WebOverview -Context $web
        $overview.Promotable | Should -BeNullOrEmpty
        $overview.Pending.InternalNumber | Should -Be 'L00002'
        $page = ConvertTo-WebPromotionPage -Session $session -Overview $overview
        $page | Should -Match 'Alle leerlingen zijn al verwerkt voor 2027-2028, behalve wie hierboven staat'
        $page | Should -Match '<option value="UITSCHRIJVEN">Verlaat de school</option>'
        Invoke-Approved (Add-WebStudentPlan -Context $web -User $admin -Action Choice -Choice @{ 'L00002' = 'UITSCHRIJVEN' }) | Out-Null
        (Get-StateStudent -Database $db -InternalNumber L00002).Status | Should -Be 'Left'
    }

    It 'wie er na de jaarovergang bijkomt, staat op de pagina met een waarschuwing' {
        (Get-Content $configPath -Raw) -replace "'1AB' = '2AB'", "'1AB' = '2AB'; '1AC' = '2AB'" | Set-Content $configPath
        Invoke-Approved (Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01') | Out-Null
        Invoke-Approved (Add-WebStudentPlan -Context $web -User $admin -Action Add -Form @{ FirstName = 'Nieuw'; LastName = 'Kind'; ClassCode = '1AB'; BirthDate = '' }) | Out-Null
        $overview = Get-WebOverview -Context $web
        $overview.Promotable.Students.InternalNumber | Should -Be 'L00005'
        $page = ConvertTo-WebPromotionPage -Session $session -Overview $overview
        $page | Should -Match 'kwamen erbij na de jaarovergang naar 2027-2028'
        $page | Should -Match '<select name="klas:1AB"[^>]*><option value="" selected>Nog niet beslist</option><option value="2AB">Naar 2AB</option><option value="BLIJVER">'
        $script:fake.Context.Calls.Clear()
        Invoke-Approved (Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01') | Out-Null
        $script:fake.Context.Calls | Should -Not -Match 'L00005'
        (Get-WebOverview -Context $web).Pending.InternalNumber | Should -Contain 'L00005'
    }

    It 'samenvatting van een jaarovergang telt leerlingen, geen acties' {
        (Get-Content $configPath -Raw) -replace "'1AB' = '2AB'", "'1AB' = '2AB'; '1AC' = `$null" | Set-Content $configPath
        $upload = @{ RepeaterPath = @{ FileName = 'b.csv'; Bytes = [Text.Encoding]::UTF8.GetBytes("Internnummer`n1003") } }
        $entry = $web.Plans[(Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01' -Upload $upload)]
        $summary = @(Get-WebPlanSummary -Plan $entry.Plan)
        $summary[0..2] | Should -Be @('1 leerling blijft zitten', '1 leerling verlaat de school', '1 leerling is nog niet beslist en blijft voorlopig in de huidige klas')
        $summary[3] | Should -Match 'was al uitgeschreven'   # eerder mislukte uitschrijving uit de opstelling
        $page = ConvertTo-WebPlanPage -Entry $entry -Session $session
        $page | Should -Match '<h2>Samenvatting</h2><ul class="summary"><li>1 leerling blijft zitten</li>'
        $page | Should -Match '<button>Goedkeuren en uitvoeren</button>'
    }

    It 'samenvatting: enkelvoud en meervoud, één keer per leerling over alle platformen' {
        $item = { param($Provider, $Operation, $Id, $Reason) [pscustomobject]@{ Provider = $Provider; Operation = $Operation; InternalNumber = $Id; Reason = $Reason } }
        $plan = @{ Promotions = @(); Repeaters = @(); Leavers = @(@{ InternalNumber = '9'; Status = 'Active' }, @{ InternalNumber = '8'; Status = 'Left' }); Items = @(
                & $item AD EnsureClass $null 'x'; & $item AD MoveClass 1 'x'; & $item SS MoveClass 1 'x'; & $item AD MoveClass 2 'x'
                & $item AD Create 3 'Nieuw account'; & $item SS Create 3 'Nieuw account'; & $item AD Create 4 'Heractivatie') }
        $lines = @(Get-WebPlanSummary -Plan $plan)
        $lines[0..3] | Should -Be @('2 leerlingen veranderen van klas', '1 leerling verlaat de school', '1 leerling krijgt een nieuw account', '1 leerling krijgt het oude account terug')
        $lines[4] | Should -Match '^1 leerling was al uitgeschreven'
        $plan.Promotions = @(@{ InternalNumber = 1; Status = 'Promoted' }, @{ InternalNumber = 2; Status = 'AlreadyDone' })
        @(Get-WebPlanSummary -Plan $plan)[0, 1] | Should -Be @('1 leerling gaat door naar een volgende klas', '1 leerling krijgt een klaswijziging die eerder niet lukte')
    }

    It 'codeert namen, zoekterm en internnummer' {
        $list = Get-WebStudentList -Context $web -Search '"><img src=x>'
        $pages = (ConvertTo-WebStudentListPage -List $list) + (ConvertTo-WebStudentListPage -List (Get-WebStudentList -Context $web)) +
            (ConvertTo-WebStudentPage -Detail (Get-WebStudent -Context $web -InternalNumber L00003) -Session $session) +
            (ConvertTo-WebStudentAddPage -Session $session -Class '1AA' -Form @{ FirstName = '"><img src=x>' } -Exception ([Exception]::new('<img src=x>')))
        $pages | Should -Not -Match '<img|<b>Maes'
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Set-StateStudent -Database $db -Student (New-Student -InternalNumber '1/2?&"<i>' -FirstName A -LastName B -ClassCode 1AA) }
        $page = ConvertTo-WebStudentListPage -List (Get-WebStudentList -Context $web -Search '1/2')
        $page | Should -Match 'nummer=1%2F2%3F%26%22%3Ci%3E"'
        $page | Should -Not -Match '<i>'
    }

    It 'blijft lezen met een kapotte config' {
        Set-Content $configPath '@{ }'
        $list = Get-WebStudentList -Context $web
        $list.Total | Should -Be 3
        ConvertTo-WebStudentListPage -List $list | Should -Match 'Configuratie niet bruikbaar'
        (Get-WebStudent -Context $web -InternalNumber L00001).Student.Deviates | Should -BeFalse
    }

    It 'leest een lijst in Windows-codering en toont de waarschuwing met de eigen bestandsnaam' {
        $bytes = [Text.Encoding]::GetEncoding(1252).GetBytes($script:List)
        $entry = $web.Plans[(Add-WebPlan -Context $web -User $admin -Kind Import -Upload @{ InputPath = @{ FileName = 'wisa.csv'; Bytes = $bytes } })]
        $entry.Warnings -join '|' | Should -Match "'wisa.csv' is geen UTF-8"
        $entry.Warnings -join '|' | Should -Not -Match 'leerlingenbeheer-'
        ($entry.Plan.Students | Where-Object InternalNumber -EQ L00001).FirstName | Should -Be 'Chloé'
    }
}

Describe 'Webinterface: pagina''s' {
    BeforeEach {
        $configPath = Join-Path $TestDrive "school-$([guid]::NewGuid()).psd1"
        "@{ SchoolName = '<b>School</b>'; Providers = @{ Fake = @{ Enabled = `$true } } }" | Set-Content $configPath
        $db = Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite"
        $web = Initialize-WebContext -ConfigPath $configPath -DatabasePath $db -OutputPath (Join-Path $TestDrive "out-$([guid]::NewGuid())")
        $session = New-WebSession -Context $web -User $admin
        $script:fake = New-FakeProvider -Name 'Fake'
        Mock Initialize-AccountProvider -ModuleName WebLogic { $script:fake }
        $script:List = "Internnummer;Voornaam;Naam;Klas`n1001;<script>alert(1)</script>;Peeters;1AA"
    }

    It 'codeert gegevens uit lijst, config en foutmeldingen' {
        $id = Add-WebPlan -Context $web -User $admin -Kind Import -Upload @{ InputPath = New-Upload '"><img src=x>.csv' $script:List }
        $pages = @(
            ConvertTo-WebPlanPage -Entry $web.Plans[$id] -Session $session
            ConvertTo-WebOverviewPage -Overview (Get-WebOverview -Context $web)
            ConvertTo-WebImportPage -Session $session -Exception ([Exception]::new('<img src=x>'))
        ) -join ''
        $pages | Should -Not -Match '<script|<img|<b>School'
        $pages | Should -Match '&lt;script&gt;'
    }

    It 'planpagina: knop enkel als het plan nog uitgevoerd mag worden' {
        $entry = $web.Plans[(Add-ImportPlan)]
        $page = ConvertTo-WebPlanPage -Entry $entry -Session $session
        $page | Should -Match 'Goedkeuren en uitvoeren'
        $page | Should -Match $session.Token
        ConvertTo-WebPlanPage -Entry $entry -Session $session -Problem 'verouderd' | Should -Not -Match '<button'
    }

    It 'resultaat toont het pad van het exportbestand, nooit een wachtwoord' {
        $entry = Invoke-Approved (Add-ImportPlan)
        $password = (Import-Csv $entry.PasswordPath -Delimiter ';').Startwachtwoord
        $run = Get-StateRun -Database $db -RunId $entry.RunId -IncludeAudit
        $report = @(Get-SyncReport -Database $db -RunId $entry.RunId)
        $page = ConvertTo-WebPlanPage -Entry $entry -Session $session -Run $run -Report $report
        $page | Should -Match ([regex]::Escape((Split-Path $entry.PasswordPath -Leaf)))
        $pages = $page + (ConvertTo-WebRunPage -Run $run -Report $report) + (ConvertTo-WebRunListPage -Run $run)
        $pages | Should -Not -Match ([regex]::Escape([Net.WebUtility]::HtmlEncode($password)))
    }

    It 'run met fouten toont de melding per leerling' {
        $script:fake = New-FakeProvider -Name 'Fake' -FailOn NewAccount
        $entry = Invoke-Approved (Add-ImportPlan)
        $run = Get-StateRun -Database $db -RunId $entry.RunId -IncludeAudit
        $page = ConvertTo-WebRunPage -Run $run -Report @(Get-SyncReport -Database $db -RunId $entry.RunId) -Name (Get-WebStudentName -Context $web)
        $page | Should -Match 'Aanmaken L00001 \(&lt;script&gt;alert\(1\)&lt;/script&gt; Peeters\): NewAccount faalt'
        $page | Should -Match 'Mislukt'
        $page | Should -Not -Match '<script'
    }
}
