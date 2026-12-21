BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"

    function Get-Provider([hashtable]$Settings) {
        Initialize-AccountProvider -Config @{ Providers = @{ Bibliotheek = @{ Enabled = $true; Type = 'CsvExport' } + $Settings } }
    }
    $student = New-Student -InternalNumber '1001' -FirstName 'Zoë' -LastName 'Peeters' -ClassCode '1AA'
}

Describe 'Providers laden uit een map' {
    It 'laadt hetzelfde type meermaals, met de naam uit de config' {
        $providers = @(Initialize-AccountProvider -Config @{ Providers = @{
                    Bibliotheek = @{ Enabled = $true; Type = 'CsvExport'; Path = "$TestDrive/twee/a.csv" }
                    Kopieer     = @{ Enabled = $true; Type = 'CsvExport'; Path = "$TestDrive/twee/b.csv" }
                    Uit         = @{ Enabled = $false; Type = 'BestaatNiet' }
                }
            })
        $providers.Name | Should -Be @('Bibliotheek', 'Kopieer')
        Invoke-ProviderOperation $providers[0] NewAccount -ArgumentList $student, 'zoe.peeters', $null | Out-Null
        (Invoke-ProviderOperation $providers[1] GetState).Output | Should -BeNullOrEmpty
        "$TestDrive/twee/a.csv" | Should -Exist
        "$TestDrive/twee/b.csv" | Should -Not -Exist
    }

    It 'stopt bij een ingeschakelde provider die niet bestaat' {
        { Initialize-AccountProvider -Config @{ Providers = @{ Onbekend = @{ Enabled = $true } } } } | Should -Throw "*'Onbekend' bestaat niet*"
    }

    It 'laadt een eigen provider uit -ProviderPath en weigert een module zonder de juiste functie' {
        foreach ($type in 'Eigen', 'Kapot') { New-Item -ItemType Directory "$TestDrive/extra/$type" -Force | Out-Null }
        'function New-EigenProvider { param([hashtable]$Settings) New-AccountProvider -Name x -Context $Settings -GetState {} -NewAccount {} -DisableAccount {} -MoveClass {} }' |
            Set-Content "$TestDrive/extra/Eigen/Eigen.psm1"
        'function Get-Iets { }' | Set-Content "$TestDrive/extra/Kapot/Kapot.psm1"
        foreach ($type in 'Eigen', 'Kapot') { "@{ RootModule = '$type.psm1'; ModuleVersion = '1.0'; FunctionsToExport = '*' }" | Set-Content "$TestDrive/extra/$type/$type.psd1" }
        try {
            (Initialize-AccountProvider -ProviderPath "$TestDrive/extra" -Config @{ Providers = @{ Eigen = @{ Enabled = $true } } }).Name | Should -Be 'Eigen'
            { Initialize-AccountProvider -ProviderPath "$TestDrive/extra" -Config @{ Providers = @{ Kapot = @{ Enabled = $true } } } } | Should -Throw '*New-KapotProvider*'
        }
        finally { Remove-Module Eigen, Kapot -ErrorAction Ignore }
    }

    It 'weigert een pad als Type' {
        "@{ SchoolName = 'X'; Providers = @{ A = @{ Enabled = `$true; Type = '../weg' } } }" | Set-Content "$TestDrive/type.psd1"
        { Import-SchoolConfig -Path "$TestDrive/type.psd1" } | Should -Throw '*Type*'
        { Initialize-AccountProvider -Config @{ Providers = @{ A = @{ Enabled = $true; Type = '../weg' } } } } | Should -Throw '*ongeldig type*'
    }
}

Describe 'CsvExport' {
    BeforeEach { $path = Join-Path $TestDrive "$([guid]::NewGuid())/lijst.csv" }

    It 'schrijft UTF-8 met BOM, gesorteerd per klas en naam' {
        $p = Get-Provider @{ Path = $path }
        $second = New-Student -InternalNumber '1002' -FirstName 'Tom' -LastName 'Claes' -ClassCode '1AA'
        foreach ($s in $student, $second) { (Invoke-ProviderOperation $p NewAccount -ArgumentList $s, "u$($s.InternalNumber)", $null).Error | Should -BeNullOrEmpty }
        [IO.File]::ReadAllBytes($path)[0..2] | Should -Be @(0xEF, 0xBB, 0xBF)
        Get-Content $path | Should -Be @(
            'Internnummer;Gebruikersnaam;Naam;Voornaam;Klas;Status'
            '1002;u1002;Claes;Tom;1AA;Actief'
            '1001;u1001;Peeters;Zoë;1AA;Actief')
        "$path.tmp" | Should -Not -Exist
    }

    It 'gebruikt eigen kolomnamen en scheidingsteken, ook bij het teruglezen' {
        $p = Get-Provider @{ Path = $path; Delimiter = ','; Columns = @{ InternalNumber = 'id'; ClassCode = 'class' } }
        Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'zoe', $null | Out-Null
        (Get-Content $path)[0] | Should -Be 'id,Gebruikersnaam,Naam,Voornaam,class,Status'
        (Invoke-ProviderOperation $p GetState).Output.InternalNumber | Should -Be '1001'
    }

    It 'relatief pad telt vanaf de projectmap, niet vanaf de huidige map' {
        Push-Location $TestDrive
        try { (Get-Provider @{ Path = './out/x.csv' }).Context.Path | Should -Be ([IO.Path]::GetFullPath("$PSScriptRoot/../../out/x.csv")) }
        finally { Pop-Location }
    }

    It 'weigert ongeldige instellingen: <Fout>' -ForEach @(
        @{ Settings = @{}; Fout = "*'Path' ontbreekt*" }
        @{ Settings = @{ Path = 'x.csv'; Delimiter = ';;' }; Fout = '*één teken*' }
        @{ Settings = @{ Path = 'x.csv'; Columns = @{ Klas = 'x' } }; Fout = "*onbekend veld 'Klas'*" }
        @{ Settings = @{ Path = 'x.csv'; Columns = @{ ClassCode = 'Naam' } }; Fout = '*dubbele kolomnaam*' }
    ) {
        { Get-Provider $Settings } | Should -Throw $Fout
    }

    It 'laat een bestand met andere kolommen of een andere codering ongemoeid' {
        New-Item -ItemType Directory (Split-Path $path) | Out-Null
        $p = Get-Provider @{ Path = $path }
        foreach ($bytes in [Text.Encoding]::UTF8.GetBytes("iets;anders`n1;2`n"), [Text.Encoding]::Latin1.GetBytes("Internnummer;Gebruikersnaam;Naam;Voornaam;Klas;Status`n1;a;Zoë;b;c;Actief`n")) {
            [IO.File]::WriteAllBytes($path, $bytes)
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'zoe', $null
            $r.Status | Should -Be 'Failed'
            $r.Error | Should -Match 'niet overschreven'
            [IO.File]::ReadAllBytes($path) | Should -Be $bytes
        }
    }

    It 'een vergrendeld bestand laat enkel dit platform mislukken; een nieuwe run herstelt het' {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "lock-$([guid]::NewGuid()).sqlite")
        $csv = Get-Provider @{ Path = $path }
        $fake = New-FakeProvider
        New-Item -ItemType Directory (Split-Path $path) | Out-Null
        $lock = [IO.File]::Open($path, 'Create', 'ReadWrite', 'None')
        try {
            $run = New-SyncPlan -Student $student -Database $db -Provider $csv, $fake | Invoke-SyncPlan -Database $db -Provider $csv, $fake -WarningAction SilentlyContinue
        }
        finally { $lock.Dispose() }
        $run.Status | Should -Be 'PartiallyFailed'
        (Get-StateAccount -Database $db).Provider | Should -Be 'Fake'
        $plan = New-SyncPlan -Student $student -Database $db -Provider $csv, $fake
        $plan.Items.Provider | Should -Be 'Bibliotheek'
        ($plan | Invoke-SyncPlan -Database $db -Provider $csv, $fake).Status | Should -Be 'Succeeded'
    }
}

Describe 'Platform zonder wachtwoorden (NoPassword)' {
    It 'later toegevoegd platform: geen wachtwoordbestand; samen met een ander platform wel, maar nooit in de CSV' {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "pw-$([guid]::NewGuid()).sqlite")
        $path = Join-Path $TestDrive "pw-$([guid]::NewGuid()).csv"
        $csv = Get-Provider @{ Path = $path }
        $fake = New-FakeProvider
        $first = Join-Path $TestDrive 'pw1.csv'
        New-SyncPlan -Student $student -Database $db -Provider $csv, $fake | Invoke-SyncPlan -Database $db -Provider $csv, $fake -PasswordExportPath $first | Out-Null
        $passwords = @(Import-Csv $first -Delimiter ';')
        $passwords.Count | Should -Be 1
        (Get-Content $path -Raw).Contains($passwords[0].Startwachtwoord) | Should -BeFalse

        $later = Get-Provider @{ Path = "$path.later.csv" }
        $later.Name = 'Later'
        $second = Join-Path $TestDrive 'pw2.csv'
        $run = New-SyncPlan -Student $student -Database $db -Provider $later | Invoke-SyncPlan -Database $db -Provider $later -PasswordExportPath $second
        $run.Status | Should -Be 'Succeeded'
        $second | Should -Not -Exist
    }
}
