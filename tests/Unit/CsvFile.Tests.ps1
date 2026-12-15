# Codering van CSV-invoer: UTF-8 (met of zonder BOM), anders Windows-1252 met een waarschuwing.
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    [Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
    $ansi = [Text.Encoding]::GetEncoding(1252)
    $utf8 = [Text.UTF8Encoding]::new($false)
    $bom = [Text.UTF8Encoding]::new($true)
    function Write-List([string]$Text, [Text.Encoding]$Encoding) {
        $path = Join-Path $TestDrive "lijst-$([guid]::NewGuid()).csv"
        [IO.File]::WriteAllText($path, $Text, $Encoding)
        $path
    }
}

Describe 'Codering van CSV-bestanden' {
    It 'leest <Naam> met de juiste namen en gebruikersnaam' -ForEach @(
        @{ Naam = 'UTF-8 zonder BOM'; Codering = 'utf8'; Waarschuwing = $false }
        @{ Naam = 'UTF-8 met BOM'; Codering = 'bom'; Waarschuwing = $false }
        @{ Naam = 'Windows-1252'; Codering = 'ansi'; Waarschuwing = $true }
    ) {
        $path = Write-List "Internnummer;Voornaam;Naam;Klas`r`n1001;Chloé;Müller-D`u{2019}Hondt;1AA`r`n" (Get-Variable $Codering -ValueOnly)
        $s = Import-StudentList -Path $path -WarningVariable w -ErrorVariable e 3>$null
        $e | Should -BeNullOrEmpty   # Import-SyncInput ziet elke fout als een ongeldige rij
        $s.FirstName | Should -Be 'Chloé'
        $s.LastName | Should -Be "Müller-D`u{2019}Hondt"
        [bool]$w | Should -Be $Waarschuwing
        if ($Waarschuwing) { "$w" | Should -Match 'Windows-1252' }
        InModuleScope Leerlingenbeheer -Parameters @{ s = $s } { Get-StudentUsername -Student $s -MaxLength 30 } | Should -Be 'chloe.mullerdhondt'
    }

    It 'geldt ook voor blijvers en keuzes, ook met accenten in de kolomkop' {
        $path = Write-List "Internnummer;Klas;Réden`n1001;2AB;één`n" $ansi
        Import-RepeaterList -Path $path -WarningVariable w1 3>$null | Should -Be '1001'
        "$w1" | Should -Match 'Windows-1252'
        (Import-ClassChoiceList -Path $path -WarningVariable w2 3>$null).ClassCode | Should -Be '2AB'
        "$w2" | Should -Match 'Windows-1252'
        $path = Write-List "Internnummer;Réden`n1001;één`n" $ansi
        (Import-ClassChoiceList -Path $path -ColumnMap @{ ClassCode = 'Réden' } 3>$null).ClassCode | Should -Be 'ÉÉN'
    }

    It 'behoudt velden met een regeleinde en komma als scheidingsteken; leeg bestand geeft niets' {
        $path = Write-List "Internnummer,Voornaam,Naam,Klas,Nota`n1,Zoë,Maes,1AA,`"regel 1`nregel 2`"`n2,Bo,Claes,1AB,x`n" $bom
        (Import-StudentList -Path $path).InternalNumber | Should -Be @('1', '2')
        Import-StudentList -Path (Write-List '' $utf8) | Should -BeNullOrEmpty
        Import-RepeaterList -Path (Write-List '' $bom) | Should -BeNullOrEmpty
    }
}

Describe 'Foutmeldingen van de leerlingenlijst' {
    It 'noemt velden in het Nederlands' {
        { Import-StudentList -Path (Write-List "Voornaam;Klas`nA;1A" $utf8) } | Should -Throw '*Internnummer, Naam*'
        Import-StudentList -Path (Write-List "Internnummer;Voornaam;Naam;Klas`n1;;;1A`n10 01;A;B;1A" $utf8) -ErrorVariable err -ErrorAction SilentlyContinue | Out-Null
        "$($err[0])" | Should -Be 'Rij 2: lege verplichte velden: Voornaam, Naam.'
        "$($err[1])" | Should -Be "Rij 3: internnummer '10 01' bevat een spatie."
    }
}
