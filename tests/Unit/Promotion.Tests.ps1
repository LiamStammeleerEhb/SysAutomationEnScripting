BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force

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

    It 'faalt bij <Naam>' -ForEach @(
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
