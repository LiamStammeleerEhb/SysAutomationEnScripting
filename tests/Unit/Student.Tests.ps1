BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
}

Describe 'New-Student' {
    It 'normaliseert spaties en klascode' {
        $s = New-Student -InternalNumber ' 1001 ' -FirstName '  Jan   Pieter ' -LastName 'van  den Berg' -ClassCode ' 1aa '
        $s.InternalNumber | Should -Be '1001'
        $s.FirstName | Should -Be 'Jan Pieter'
        $s.LastName | Should -Be 'van den Berg'
        $s.ClassCode | Should -Be '1AA'
        $s.PSTypeNames | Should -Contain 'Leerlingenbeheer.Student'
    }

    It 'weigert lege naam' {
        { New-Student -InternalNumber 1 -FirstName '   ' -LastName 'X' -ClassCode '1A' } | Should -Throw
    }

    It 'weigert internnummer met spatie in het midden' {
        { New-Student -InternalNumber '10 01' -FirstName 'A' -LastName 'B' -ClassCode '1A' } | Should -Throw
    }
}

Describe 'Import-StudentList' {
    It 'leest CSV met ; en Nederlandse kolomnamen' {
        $path = Join-Path $TestDrive 'lijst.csv'
        @'
Internnummer;Voornaam;Naam;Klas;Geboortedatum
1001;Émile;Dubois;1AA;03/09/2013
1002;Lena;Peeters;1AB;2013-01-15
'@ | Set-Content -Path $path -Encoding utf8
        $students = @(Import-StudentList -Path $path)
        $students.Count | Should -Be 2
        $students[0].FirstName | Should -Be 'Émile'
        $students[0].BirthDate | Should -Be ([datetime]'2013-09-03')
        $students[1].ClassCode | Should -Be '1AB'
    }

    It 'detecteert , als scheidingsteken' {
        $path = Join-Path $TestDrive 'komma.csv'
        "FirstName,LastName,InternalNumber,ClassCode`nA,B,1,2A" | Set-Content -Path $path
        (Import-StudentList -Path $path).InternalNumber | Should -Be '1'
    }

    It 'slaat dubbele internnummers over met waarschuwing' {
        $path = Join-Path $TestDrive 'dubbel.csv'
        "Internnummer;Voornaam;Naam;Klas`n1;A;B;1A`n1;C;D;1B" | Set-Content -Path $path
        $students = @(Import-StudentList -Path $path -WarningVariable warn -WarningAction SilentlyContinue)
        $students.Count | Should -Be 1
        $warn | Should -Not -BeNullOrEmpty
    }

    It 'meldt ongeldige rij en gaat verder' {
        $path = Join-Path $TestDrive 'fout.csv'
        "Internnummer;Voornaam;Naam;Klas`n1;;B;1A`n2;C;D;1B" | Set-Content -Path $path
        $students = @(Import-StudentList -Path $path -ErrorVariable err -ErrorAction SilentlyContinue)
        $students.Count | Should -Be 1
        $err[0].ToString() | Should -Match 'Rij 2'
    }

    It 'gebruikt extra kolomnamen uit ColumnMap' {
        $path = Join-Path $TestDrive 'custom.csv'
        "Nr;Voornaam;Naam;Klas 2026`n5;A;B;3A" | Set-Content -Path $path
        $s = Import-StudentList -Path $path -ColumnMap @{ InternalNumber = 'Nr'; ClassCode = 'Klas 2026' }
        $s.ClassCode | Should -Be '3A'
    }

    It 'faalt op ontbrekende verplichte kolom' {
        $path = Join-Path $TestDrive 'mist.csv'
        "Voornaam;Naam;Klas`nA;B;1A" | Set-Content -Path $path
        { Import-StudentList -Path $path } | Should -Throw '*InternalNumber*'
    }

    It 'leest Excel' {
        $path = Join-Path $TestDrive 'lijst.xlsx'
        [pscustomobject]@{ Internnummer = 7; Voornaam = 'A'; Naam = 'B'; Klas = '2B' } | Export-Excel -Path $path
        (Import-StudentList -Path $path).InternalNumber | Should -Be '7'
    }
}
