BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"

    function Add-TestStudent($Db, $Id, $Class, $Group = '') {
        $s = New-Student -InternalNumber $Id -FirstName "V$Id" -LastName "N$Id" -ClassCode $Class -GroupCode $Group
        InModuleScope Leerlingenbeheer -Parameters @{ db = $Db; s = $s } { Set-StateStudent -Database $db -Student $s }
    }

    # Wat Invoke-SyncPlan na een jaarovergang in de state zet (zonder providers).
    function Save-TestPromotion($Db, $Promotion) {
        InModuleScope Leerlingenbeheer -Parameters @{ db = $Db; p = $Promotion } {
            $run = Start-StateRun -Database $db -Kind JaarOvergang
            $p | Where-Object Student | ForEach-Object Student | Set-StateStudent -Database $db
            $p | Set-StatePromotion -Database $db -RunId $run
            $run
        }
    }
}

Describe 'ClassProgression in Import-SchoolConfig' {
    BeforeEach { $path = Join-Path $TestDrive "school-$([guid]::NewGuid()).psd1" }

    It 'aanvaardt één doel, meerdere doelen en $null' {
        "@{ SchoolName = 'T'; Providers = @{}; ClassProgression = @{ '1A' = @('2AA','2AB'); '2AA' = '3AA'; '6AD' = `$null } }" | Set-Content $path
        $config = Import-SchoolConfig -Path $path
        $config.ClassProgression['1A'] | Should -Be @('2AA', '2AB')
    }

    It 'weigert <Naam>' -ForEach @(
        @{ Naam = 'een klas die naar zichzelf wijst'; Map = "@{ '2AA' = '2AA' }"; Fout = '*zichzelf*' }
        @{ Naam = 'een dubbel doel'; Map = "@{ '4HA' = @('5HA','5HA') }"; Fout = '*dubbel*' }
        @{ Naam = 'een leeg doel'; Map = "@{ '4HA' = @('5HA','') }"; Fout = '*niet-lege*' }
        @{ Naam = 'geen hashtable'; Map = "'1A'"; Fout = '*hashtable*' }
    ) {
        "@{ SchoolName = 'T'; Providers = @{}; ClassProgression = $Map }" | Set-Content $path
        { Import-SchoolConfig -Path $path } | Should -Throw $Fout
    }
}

Describe 'Import-ClassChoiceList' {
    BeforeEach { $file = Join-Path $TestDrive "keuze-$([guid]::NewGuid()).csv" }

    It 'leest internnummer en klas (genormaliseerd), met ; of ,' {
        "Internnummer;Klas;Opmerking`n1001; 5ha ;x`n1002;5AD;`n;;" | Set-Content $file
        $c = @(Import-ClassChoiceList -Path $file)
        $c | Should -HaveCount 2
        $c[0].ClassCode | Should -Be '5HA'
        $c[0].PSObject.TypeNames | Should -Contain 'Leerlingenbeheer.ClassChoice'
        "Stamboeknummer,Klascode`n1003,2AB" | Set-Content $file
        (Import-ClassChoiceList -Path $file).ClassCode | Should -Be '2AB'
    }

    It 'aanvaardt dezelfde keuze dubbel, weigert tegenstrijdige' {
        "Internnummer;Klas`n1001;5HA`n1001;5HA" | Set-Content $file
        @(Import-ClassChoiceList -Path $file) | Should -HaveCount 1
        "Internnummer;Klas`n1001;5HA`n1001;5AD" | Set-Content $file
        { Import-ClassChoiceList -Path $file } | Should -Throw '*twee klassen*'
    }

    It 'faalt bij ontbrekende kolom of onvolledige regel' {
        "Internnummer;Naam`n1001;X" | Set-Content $file
        { Import-ClassChoiceList -Path $file } | Should -Throw '*kolom Klas*'
        "Internnummer;Klas`n1001;" | Set-Content $file
        { Import-ClassChoiceList -Path $file } | Should -Throw '*regel 2*'
    }
}

Describe 'Get-PromotedStudent' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $config = @{ ClassProgression = @{ '1A' = '2A'; '4HA' = @('5HA', '5AD'); '6AD' = $null } }
        Add-TestStudent $db 1001 '1A' '1A'
        Add-TestStudent $db 1002 '4HA'
        Add-TestStudent $db 1003 '4HA'
        Add-TestStudent $db 1004 '6AD'
        Add-TestStudent $db 1005 '1A'
        function Get-ById($Result, $Id) { $Result | Where-Object InternalNumber -EQ $Id }
    }

    It 'schuift door: één doel, keuze, geen keuze, laatste jaar' {
        $choice = [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = '1002'; ClassCode = '5AD' }
        $r = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice $choice

        $p = Get-ById $r 1001
        $p.Status | Should -Be 'Promoted'
        $p.ToClass | Should -Be '2A'
        $p.Student.ClassCode | Should -Be '2A'
        $p.Student.GroupCode | Should -Be ''
        $p.SchoolYear | Should -Be '2027-2028'

        (Get-ById $r 1002).Student.ClassCode | Should -Be '5AD'

        $pending = Get-ById $r 1003
        $pending.Status | Should -Be 'Pending'
        $pending.ToClass | Should -BeNullOrEmpty
        $pending.Student.ClassCode | Should -Be '4HA'

        $grad = Get-ById $r 1004
        $grad.Status | Should -Be 'Graduated'
        $grad.Student | Should -BeNullOrEmpty
    }

    It 'blijvers houden klas en groep' {
        $r = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Repeater 1001, 1004
        (Get-ById $r 1001).Status | Should -Be 'Repeated'
        (Get-ById $r 1001).Student.ClassCode | Should -Be '1A'
        (Get-ById $r 1001).Student.GroupCode | Should -Be '1A'
        (Get-ById $r 1004).Student.ClassCode | Should -Be '6AD'
    }

    It 'ONZEKER blijft actief in de klas en schuift nooit vanzelf door, ook niet bij één doel of een laatste jaar' {
        function New-Choice($Id, $Class) { [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = "$Id"; ClassCode = $Class } }
        $r = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice (New-Choice 1001 'ONZEKER'), (New-Choice 1004 'ONZEKER'), (New-Choice 1005 'BLIJVER')
        (Get-ById $r 1001).Status | Should -Be 'Pending'
        (Get-ById $r 1001).Student.ClassCode | Should -Be '1A'
        (Get-ById $r 1004).Status | Should -Be 'Pending'
        (Get-ById $r 1004).Student.ClassCode | Should -Be '6AD'
        (Get-ById $r 1005).Status | Should -Be 'Repeated'
        Save-TestPromotion $db $r | Out-Null

        $pending = @{}
        foreach ($p in Get-PendingPromotion -Database $db -Config $config) { $pending[$p.InternalNumber] = $p }
        $pending.Keys | Sort-Object | Should -Be @('1001', '1002', '1003', '1004')
        $pending['1004'].FinalYear | Should -BeTrue
        $pending['1001'].FinalYear | Should -BeFalse

        $again = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028
        (Get-ById $again 1001).Status | Should -Be 'Pending'
        (Get-ById $again 1004).Status | Should -Be 'Pending'
        $later = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice (New-Choice 1001 '2A'), (New-Choice 1004 'UITSCHRIJVEN')
        (Get-ById $later 1001).Student.ClassCode | Should -Be '2A'
        (Get-ById $later 1004).Status | Should -Be 'Graduated'
    }

    It 'wie er na de jaarovergang bijkwam, schuift niet vanzelf door en wordt niet uitgeschreven' {
        Save-TestPromotion $db (Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028) | Out-Null
        Add-TestStudent $db 2001 '1A'
        Add-TestStudent $db 2002 '6AD'
        Add-TestStudent $db 2003 '1A'
        $choice = [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = '2003'; ClassCode = '2A' }
        $r = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice $choice -WarningVariable w 3>$null
        (Get-ById $r 2001).Status | Should -Be 'Pending'
        (Get-ById $r 2001).Student.ClassCode | Should -Be '1A'
        (Get-ById $r 2002).Status | Should -Be 'Pending'
        (Get-ById $r 2003).Status | Should -Be 'Promoted'
        "$w" | Should -Match '2 leerling\(en\) kwamen erbij.*2001 \(1A\), 2002 \(6AD\)'

        $plan = New-SyncPlan -Student @($r | Where-Object InternalNumber -EQ '2001' | ForEach-Object Student) -InternalNumber 2001 -Promotion $r -Kind JaarOvergang -EffectiveDate '2027-09-01' `
            -Database $db -Provider (New-FakeProvider -Name 'Fake') -Config $config -WarningAction SilentlyContinue
        $plan.StateChanges | Should -Be 1   # beslissing 'nog niet beslist' is te bewaren
    }

    It 'faalt bij <Naam>' -ForEach @(
        @{ Naam = 'uitschrijven buiten een laatste jaar'; Id = '1001'; Klas = 'UITSCHRIJVEN'; Fout = '*enkel in een laatste jaar*' }
        @{ Naam = 'een ongeldige keuze'; Id = '1002'; Klas = '6AD'; Fout = '*ongeldig*5HA of 5AD*' }
        @{ Naam = 'een keuze voor een laatste jaar'; Id = '1004'; Klas = '7AD'; Fout = '*laatste jaar*' }
        @{ Naam = 'een keuze naast het enige doel'; Id = '1001'; Klas = '2B'; Fout = '*ongeldig*' }
    ) {
        $choice = [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = $Id; ClassCode = $Klas }
        { Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice $choice } | Should -Throw $Fout
    }

    It 'faalt bij klassen zonder mapping, met aantallen' {
        Add-TestStudent $db 1006 '3X'
        Add-TestStudent $db 1007 '3X'
        { Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 } | Should -Throw '*3X (2)*'
    }

    It 'faalt zonder ClassProgression' {
        { Get-PromotedStudent -Database $db -Config @{} -SchoolYear 2027-2028 } | Should -Throw '*ClassProgression*'
    }

    It 'negeert keuzes en blijvers zonder actieve leerling (waarschuwing)' {
        $choice = [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = '9999'; ClassCode = '5HA' }
        $r = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice $choice -Repeater 9998 -WarningVariable w 3>$null
        $r | Should -HaveCount 5
        $w | Should -HaveCount 2
    }

    It 'schuift niet opnieuw door wie al verwerkt is; Pending wel' {
        $c1 = [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = '1002'; ClassCode = '5AD' }
        $first = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice $c1
        Save-TestPromotion $db $first | Out-Null
        (Get-StatePromotion -Database $db -Status Pending).InternalNumber | Should -Be '1003'

        $choice = [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = '1003'; ClassCode = '5HA' }
        $second = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice $choice
        $p = Get-ById $second 1001
        $p.Status | Should -Be 'AlreadyDone'
        $p.FromClass | Should -Be '1A'
        $p.Student.ClassCode | Should -Be '2A'
        (Get-ById $second 1003).Status | Should -Be 'Promoted'
        (Get-ById $second 1003).ToClass | Should -Be '5HA'

        # Ander schooljaar = opnieuw doorschuiven (2A zonder mapping).
        { Get-PromotedStudent -Database $db -Config $config -SchoolYear 2028-2029 } | Should -Throw '*2A (2)*'
    }
}

Describe 'Niet dubbel doorschuiven met een andere datum' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        # 2A -> 3A -> 4A: een tweede overgang vindt dus altijd een volgende klas.
        $config = @{ ClassProgression = @{ '1A' = '2A'; '2A' = '3A'; '3A' = '4A'; '4A' = $null; '4HA' = @('5HA', '5AD'); '5HA' = $null; '5AD' = $null } }
        Add-TestStudent $db 1001 '1A'
        Add-TestStudent $db 1002 '3A'
        Add-TestStudent $db 1003 '4HA'
        Save-TestPromotion $db (Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028) | Out-Null
        function New-Choice($Id, $Class) { [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = "$Id"; ClassCode = $Class } }
        function Set-Today([string]$Date) { $script:Today = [datetime]$Date; Mock Get-Today -ModuleName Leerlingenbeheer { $script:Today } }
    }

    It 'een schooljaar vóór het laatst geregistreerde is een harde fout' {
        { Get-PromotedStudent -Database $db -Config $config -SchoolYear 2026-2027 } | Should -Throw '*2026-2027*al verwerkt voor 2027-2028*'
        { Import-SyncInput -Config ($config + @{ ColumnMap = @{} }) -Database $db -Kind JaarOvergang -EffectiveDate '2026-12-16' } | Should -Throw '*2027-2028*'
    }

    It 'waarschuwt met aantallen voor een later schooljaar op <Vandaag>' -ForEach @(
        @{ Vandaag = '2027-08-30' }, @{ Vandaag = '2027-09-02' }, @{ Vandaag = '2028-05-31' }
    ) {
        Set-Today $Vandaag
        $r = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2028-2029 -WarningVariable w 3>$null
        $r | Should -HaveCount 3
        $w | Should -HaveCount 1
        "$w" | Should -Match '2027-2028 loopt nog'
        "$w" | Should -Match '1 leerling\(en\) opnieuw door'
        "$w" | Should -Match '1 .*uitgeschreven'
        "$w" | Should -Match '1 .*wacht'
    }

    It 'de normale overgang een jaar later geeft geen waarschuwing (<Vandaag>)' -ForEach @(
        @{ Vandaag = '2028-06-01' }, @{ Vandaag = '2028-08-25' }, @{ Vandaag = '2028-09-03' }
    ) {
        Set-Today $Vandaag
        $r = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2028-2029 -WarningVariable w 3>$null
        $w | Should -BeNullOrEmpty
        ($r | Where-Object InternalNumber -EQ '1001').ToClass | Should -Be '3A'
    }

    It 'standaarddatum = schooljaar van de wachtenden, daarna de eerstvolgende 1 september' {
        Set-Today '2027-09-02'
        Get-NextEffectiveDate -Database $db -Config $config | Should -Be ([datetime]'2027-09-01')
        $done = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 -Choice (New-Choice 1003 '5HA')
        Save-TestPromotion $db $done | Out-Null
        Get-NextEffectiveDate -Database $db -Config $config | Should -Be ([datetime]'2028-09-01')
    }

    It 'Get-PendingPromotion geeft naam, schooljaar en geldige doelen' {
        $p = Get-PendingPromotion -Database $db -Config $config
        $p | Should -HaveCount 1
        $p.InternalNumber | Should -Be '1003'
        $p.LastName | Should -Be 'N1003'
        $p.SchoolYear | Should -Be '2027-2028'
        $p.Targets | Should -Be @('5HA', '5AD')
    }

    It 'een wachtende die intussen al in een doelklas zit, wacht niet meer en schuift niet nog eens door' {
        Add-TestStudent $db 1003 '5HA'
        Get-PendingPromotion -Database $db -Config $config | Should -BeNullOrEmpty
        (Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 | Where-Object InternalNumber -EQ '1003').Status | Should -Be 'AlreadyDone'
    }

    It 'een wachtende die naar een andere klas ging, schuift nooit vanzelf door' {
        Add-TestStudent $db 1003 '2A'
        $r = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028
        ($r | Where-Object InternalNumber -EQ '1003').Status | Should -Be 'Pending'
        Save-TestPromotion $db $r | Out-Null
        (Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028 | Where-Object InternalNumber -EQ '1003').Status | Should -Be 'Pending'
        (Get-PendingPromotion -Database $db -Config $config).Targets | Should -Be '3A'
    }
}

Describe 'Get-SchoolYear' {
    It '<Datum> valt in <Jaar>' -ForEach @(
        @{ Datum = '2027-09-01'; Jaar = '2027-2028' }
        @{ Datum = '2027-08-31'; Jaar = '2026-2027' }
        @{ Datum = '2028-01-15'; Jaar = '2027-2028' }
    ) {
        Get-SchoolYear ([datetime]$Datum) | Should -Be $Jaar
    }
}

Describe 'Invoke-JaarOvergang en Undo-Promotion' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $fake = New-FakeProvider -Name 'Fake'
        $config = @{ ClassProgression = @{ '1A' = '2A'; '4HA' = @('5HA', '5AD'); '6AD' = $null } }
        $students = @(
            New-Student -InternalNumber 1001 -FirstName A -LastName B -ClassCode 1A
            New-Student -InternalNumber 1002 -FirstName C -LastName D -ClassCode 4HA
            New-Student -InternalNumber 1003 -FirstName E -LastName F -ClassCode 6AD
        )
        New-SyncPlan -Student $students -Database $db -Provider $fake | Invoke-SyncPlan -Database $db -Provider $fake | Out-Null
        $fake.Context.Calls.Clear()
        $rollback = Join-Path $TestDrive "rb-$([guid]::NewGuid()).csv"
        $date = [datetime]'2027-09-01'
    }

    It 'plan bevat promoties en waarschuwt voor openstaande keuzes' {
        $p = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028
        $plan = New-SyncPlan -Student @($p | Where-Object Student | ForEach-Object Student) -Database $db -Provider $fake `
            -Kind JaarOvergang -EffectiveDate $date -Promotion $p 3>$null
        $plan.Promotions | Should -HaveCount 3
        $plan.Warnings | Should -Contain '1 leerling(en) wachten op een klaskeuze en blijven voorlopig in hun klas: 4HA (1).'
        @($plan.Leavers).InternalNumber | Should -Be '1003'
        $plan.Items | Where-Object InternalNumber -EQ '1002' | Should -BeNullOrEmpty
    }

    It '-Promotion enkel bij jaarovergang' {
        $p = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028
        { New-SyncPlan -Student @() -Database $db -Provider $fake -Promotion $p } | Should -Throw '*JaarOvergang*'
    }

    It '-WhatIf wijzigt niets' {
        $run = Invoke-JaarOvergang -Database $db -Provider $fake -Config $config -EffectiveDate $date -WhatIf 3>$null
        $run.Preview | Should -BeTrue
        $fake.Context.Calls | Should -BeNullOrEmpty
        Get-StatePromotion -Database $db | Should -BeNullOrEmpty
        Test-Path $rollback | Should -BeFalse
    }

    It '-WhatIf toont dezelfde acties als de echte run, ook EnsureClass' {
        $format = { '{0}|{1}' -f $_.Operation, $_.Target }
        $preview = Invoke-JaarOvergang -Database $db -Provider $fake -Config $config -EffectiveDate $date -WhatIf 3>$null
        $run = Invoke-JaarOvergang -Database $db -Provider $fake -Config $config -EffectiveDate $date -RollbackPath $rollback -Confirm:$false 3>$null
        $expected = @($run.Audit | ForEach-Object $format)
        $expected | Should -Contain 'EnsureClass|2A'
        @($preview.Audit | ForEach-Object $format) | Should -Be $expected
    }

    It 'vereist een rollback-pad buiten -WhatIf' {
        { Invoke-JaarOvergang -Database $db -Provider $fake -Config $config -EffectiveDate $date -Confirm:$false } | Should -Throw '*RollbackPath*'
    }

    It 'voert uit, registreert en is idempotent; Undo-Promotion maakt opnieuw doorschuiven mogelijk' {
        $run = Invoke-JaarOvergang -Database $db -Provider $fake -Config $config -EffectiveDate $date -RollbackPath $rollback -Confirm:$false 3>$null
        $run.Status | Should -Be 'Succeeded'
        $fake.Context.Calls | Should -Contain 'MoveClass:1001:2A'
        $fake.Context.Calls | Should -Contain 'DisableAccount:1003'
        (Import-StudentList -Path $rollback).ClassCode | Should -Be @('1A', '4HA', '6AD')
        $rows = @(Get-StatePromotion -Database $db -SchoolYear 2027-2028)
        $rows.Status | Should -Be @('Promoted', 'Pending', 'Graduated')
        $rows[0].RunId | Should -Be $run.RunId

        # Tweede run met keuze: 1001 niet opnieuw doorgeschoven (2A heeft geen mapping), 1002 wel.
        $fake.Context.Calls.Clear()
        $choice = [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = '1002'; ClassCode = '5AD' }
        $rb2 = Join-Path $TestDrive "rb2-$([guid]::NewGuid()).csv"
        $run2 = Invoke-JaarOvergang -Database $db -Provider $fake -Config $config -EffectiveDate $date -Choice $choice -RollbackPath $rb2 -Confirm:$false
        $fake.Context.Calls | Where-Object { $_ -like 'MoveClass*' } | Should -Be 'MoveClass:1002:5AD'
        (Get-StatePromotion -Database $db -Status Pending) | Should -BeNullOrEmpty

        Undo-Promotion -Database $db -RunId $run2.RunId -Confirm:$false | Should -Be 1
        (Get-StatePromotion -Database $db -SchoolYear 2027-2028).InternalNumber | Should -Be @('1001', '1003')
        Undo-Promotion -Database $db -RunId 'onbekend' -Confirm:$false 3>$null | Should -Be 0
    }

    It 'Undo-Promotion -WhatIf verwijdert niets' {
        $run = Invoke-JaarOvergang -Database $db -Provider $fake -Config $config -EffectiveDate $date -RollbackPath $rollback -Confirm:$false 3>$null
        Undo-Promotion -Database $db -RunId $run.RunId -WhatIf | Should -Be 0
        Get-StatePromotion -Database $db -RunId $run.RunId | Should -HaveCount 3
    }
}
