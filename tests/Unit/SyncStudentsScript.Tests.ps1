BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
    $script:Sync = "$PSScriptRoot/../../scripts/Sync-Students.ps1"

    function Invoke-SyncScript {
        param([hashtable]$Extra = @{})
        $params = @{
            InputPath          = $script:InputPath
            ConfigPath         = $script:ConfigPath
            DatabasePath       = $script:DatabasePath
            PasswordExportPath = Join-Path $TestDrive "pw-$([guid]::NewGuid()).csv"
            LogPath            = Join-Path $TestDrive "logs/sync-$([guid]::NewGuid()).log"
        }
        foreach ($key in $Extra.Keys) { $params[$key] = $Extra[$key] }
        $script:HostOutput = & $script:Sync @params 6>&1 3>&1 | Out-String
        $LASTEXITCODE
    }
}

Describe 'Sync-Students.ps1' {
    BeforeEach {
        $script:ConfigPath = Join-Path $TestDrive 'school.psd1'
        "@{ SchoolName = 'Test'; Providers = @{ Fake = @{ Enabled = `$true } } }" | Set-Content $script:ConfigPath
        $script:InputPath = Join-Path $TestDrive 'lijst.csv'
        "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;1AA`n1002;Tom;Janssens;1AB" | Set-Content $script:InputPath
        $script:DatabasePath = Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite"
        $fake = New-FakeProvider -Name 'Fake'
        # Zonder $script: : de mock draait vanuit de scriptscope van Sync-Students.ps1.
        Mock Initialize-AccountProvider { $fake }
    }

    It '-WhatIf wijzigt niets en registreert een preview-run' {
        Invoke-SyncScript @{ WhatIf = $true } | Should -Be 0
        $fake.Context.Calls | Should -BeNullOrEmpty
        $db = Initialize-StateDatabase -Path $script:DatabasePath
        (Get-StateRun -Database $db).Preview | Should -BeTrue
    }

    It '-Force voert uit, exporteert wachtwoorden en schrijft een log' {
        $pw = Join-Path $TestDrive 'pw.csv'
        $log = Join-Path $TestDrive 'logs/run.log'
        Invoke-SyncScript @{ Force = $true; PasswordExportPath = $pw; LogPath = $log } | Should -Be 0
        $fake.Context.Calls | Should -Be @('NewAccount:1001', 'NewAccount:1002')
        (Import-Csv $pw -Delimiter ';').Count | Should -Be 2
        Get-Content $log -Raw | Should -Match 'Succeeded'
        Get-Content $log -Raw | Should -Not -Match ([regex]::Escape((Import-Csv $pw -Delimiter ';')[0].Password))
    }

    It '-JaarOvergang voorziet klassen en registreert de run-soort' {
        Invoke-SyncScript @{ Force = $true; JaarOvergang = $true; EffectiveDate = '2026-09-01' } | Should -Be 0
        $fake.Context.Calls | Should -Be @('EnsureClass:1AA', 'EnsureClass:1AB', 'NewAccount:1001', 'NewAccount:1002')
        $db = Initialize-StateDatabase -Path $script:DatabasePath
        (Get-StateRun -Database $db).Kind | Should -Be 'JaarOvergang'
        $script:HostOutput | Should -Match 'ingangsdatum 2026-09-01'
    }

    It 'vraagt bevestiging en breekt af bij nee' {
        Mock Read-Host { 'n' }
        Invoke-SyncScript | Should -Be 0
        Should -Invoke Read-Host -Times 1 -Exactly
        $fake.Context.Calls | Should -BeNullOrEmpty
    }

    It 'stopt vroeg bij een leeg plan' {
        Invoke-SyncScript @{ Force = $true } | Should -Be 0
        Mock Read-Host { 'j' }
        Invoke-SyncScript | Should -Be 0
        Should -Invoke Read-Host -Times 0 -Exactly
    }

    It 'geeft 1 bij mislukte operaties' {
        $fake = New-FakeProvider -Name 'Fake' -FailOn NewAccount
        Invoke-SyncScript @{ Force = $true } | Should -Be 1
    }

    It 'geeft 2 en wijzigt niets bij ongeldige rijen' {
        "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;1AA`n1002;;Janssens;1AB" | Set-Content $script:InputPath
        Invoke-SyncScript @{ Force = $true } | Should -Be 2
        $fake.Context.Calls | Should -BeNullOrEmpty
    }

    It 'geeft 2 bij ontbrekende config' {
        Invoke-SyncScript @{ Force = $true; ConfigPath = (Join-Path $TestDrive 'bestaat-niet.psd1') } | Should -Be 2
    }
}
