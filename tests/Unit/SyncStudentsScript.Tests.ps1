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
            RollbackPath       = $script:RollbackPath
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
        $script:RollbackPath = Join-Path $TestDrive "rollback-$([guid]::NewGuid()).csv"
        $fake = New-FakeProvider -Name 'Fake'
        # Zonder $script: : de mock draait vanuit de scriptscope van Sync-Students.ps1.
        Mock Initialize-AccountProvider { $fake }
    }

    It '-WhatIf wijzigt niets en registreert een preview-run' {
        Invoke-SyncScript @{ WhatIf = $true } | Should -Be 0
        $fake.Context.Calls | Should -BeNullOrEmpty
        $db = Initialize-StateDatabase -Path $script:DatabasePath
        (Get-StateRun -Database $db).Preview | Should -BeTrue
        (Get-StateRun -Database $db).Initiator | Should -Be ([Environment]::UserName)
    }

    It '-Force voert uit, exporteert wachtwoorden en schrijft een log' {
        $pw = Join-Path $TestDrive 'pw.csv'
        $log = Join-Path $TestDrive 'logs/run.log'
        Invoke-SyncScript @{ Force = $true; PasswordExportPath = $pw; LogPath = $log } | Should -Be 0
        $fake.Context.Calls | Should -Be @('NewAccount:L00001', 'NewAccount:L00002')
        (Import-Csv $pw -Delimiter ';').Count | Should -Be 2
        Get-Content $log -Raw | Should -Match 'Succeeded'
        Get-Content $log -Raw | Should -Not -Match ([regex]::Escape((Import-Csv $pw -Delimiter ';')[0].Startwachtwoord))
    }

    It '-Partial schrijft niemand uit; een twijfelgeval stopt met uitleg en exitcode 2' {
        Invoke-SyncScript @{ Force = $true } | Should -Be 0
        "Voornaam;Naam;Klas`nLien;Maes;1AA" | Set-Content $script:InputPath
        Invoke-SyncScript @{ Force = $true } | Should -Be 0
        $script:HostOutput | Should -Match '2 actieve leerling\(en\) staan niet in de lijst en blijven'
        $db = Initialize-StateDatabase -Path $script:DatabasePath
        @(Get-StateStudent -Database $db -Status Active).Count | Should -Be 3
        "Voornaam;Naam;Klas`nSara;Peters;1AA" | Set-Content $script:InputPath
        $before = Get-StateFingerprint -Database $db
        Invoke-SyncScript @{ Force = $true } | Should -Be 2
        $script:HostOutput | Should -Match 'Rij 2: Sara Peters, 1AA lijkt op Sara Peeters, 1AA \(L00001\)'
        Get-StateFingerprint -Database $db | Should -Be $before
    }

    It '-JaarOvergang voorziet klassen en registreert de run-soort' {
        Invoke-SyncScript @{ Force = $true; JaarOvergang = $true; EffectiveDate = '2026-09-01' } | Should -Be 0
        $fake.Context.Calls | Should -Be @('EnsureClass:1AA', 'EnsureClass:1AB', 'NewAccount:L00001', 'NewAccount:L00002')
        $db = Initialize-StateDatabase -Path $script:DatabasePath
        (Get-StateRun -Database $db).Kind | Should -Be 'JaarOvergang'
        $script:HostOutput | Should -Match 'ingangsdatum 2026-09-01'
    }

    It '-JaarOvergang schrijft een rollback-bestand met de state vóór de run' {
        Invoke-SyncScript @{ Force = $true } | Should -Be 0
        "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;2AA`n1002;Tom;Janssens;2AB" | Set-Content $script:InputPath
        $blijvers = Join-Path $TestDrive 'blijvers.csv'
        "Internnummer`n1002" | Set-Content $blijvers
        Invoke-SyncScript @{ Force = $true; JaarOvergang = $true; EffectiveDate = '2026-09-01'; RepeaterPath = $blijvers } | Should -Be 0
        (Import-StudentList -Path $script:RollbackPath).ClassCode | Should -Be @('1AA', '1AB')
        $script:HostOutput | Should -Match 'Blijvers'
        $script:HostOutput | Should -Match 'Rollback-bestand'
        $db = Initialize-StateDatabase -Path $script:DatabasePath
        (Get-StateStudent -Database $db).ClassCode | Should -Be @('2AA', '1AB')
    }

    It '-JaarOvergang zonder -InputPath schuift door via de klasmapping, met keuzelijst' {
        Invoke-SyncScript @{ Force = $true } | Should -Be 0
        "@{ SchoolName = 'Test'; Providers = @{ Fake = @{ Enabled = `$true } }; ClassProgression = @{ '1AA' = '2AA'; '1AB' = @('2AB','2AC') } }" |
            Set-Content $script:ConfigPath
        Invoke-SyncScript @{ Force = $true; InputPath = $null; JaarOvergang = $true; EffectiveDate = '2026-09-01' } | Should -Be 0
        $script:HostOutput | Should -Match 'wachten op een klaskeuze'
        $script:HostOutput | Should -Match 'Undo-Promotion'
        $db = Initialize-StateDatabase -Path $script:DatabasePath
        (Get-StateStudent -Database $db).ClassCode | Should -Be @('2AA', '1AB')
        (Get-StatePromotion -Database $db -SchoolYear 2026-2027).Status | Should -Be @('Promoted', 'Pending')

        $keuze = Join-Path $TestDrive 'keuze.csv'
        "Internnummer;Klas`n1002;2AC" | Set-Content $keuze
        $script:RollbackPath = Join-Path $TestDrive "rollback-$([guid]::NewGuid()).csv"
        Invoke-SyncScript @{ Force = $true; InputPath = $null; JaarOvergang = $true; EffectiveDate = '2026-09-01'; ChoicePath = $keuze } | Should -Be 0
        (Get-StateStudent -Database $db).ClassCode | Should -Be @('2AA', '2AC')
    }

    It '-JaarOvergang zonder datum neemt het schooljaar van wie nog wacht' {
        Invoke-SyncScript @{ Force = $true } | Should -Be 0
        "@{ SchoolName = 'Test'; Providers = @{ Fake = @{ Enabled = `$true } }; ClassProgression = @{ '1AA' = '2AA'; '2AA' = '3AA'; '1AB' = @('2AB','2AC') } }" |
            Set-Content $script:ConfigPath
        Invoke-SyncScript @{ Force = $true; InputPath = $null; JaarOvergang = $true; EffectiveDate = '2030-09-01' } | Should -Be 0
        $keuze = Join-Path $TestDrive 'keuze-later.csv'
        "Internnummer;Klas`n1002;2AC" | Set-Content $keuze
        $script:RollbackPath = Join-Path $TestDrive "rollback-$([guid]::NewGuid()).csv"
        Invoke-SyncScript @{ Force = $true; InputPath = $null; JaarOvergang = $true; ChoicePath = $keuze } | Should -Be 0
        $script:HostOutput | Should -Match 'ingangsdatum 2030-09-01'
        (Get-StateStudent -Database $script:DatabasePath).ClassCode | Should -Be @('2AA', '2AC')
    }

    It 'geeft 2 bij een klas zonder mapping of zonder -InputPath buiten jaarovergang' {
        Invoke-SyncScript @{ Force = $true } | Should -Be 0
        "@{ SchoolName = 'Test'; Providers = @{ Fake = @{ Enabled = `$true } }; ClassProgression = @{ '1AA' = '2AA' } }" | Set-Content $script:ConfigPath
        Invoke-SyncScript @{ Force = $true; InputPath = $null; JaarOvergang = $true } | Should -Be 2
        $script:HostOutput | Should -Match '1AB \(1\)'
        Invoke-SyncScript @{ Force = $true; InputPath = $null } | Should -Be 2
    }

    It '-WhatIf schrijft geen rollback-bestand' {
        Invoke-SyncScript @{ WhatIf = $true; JaarOvergang = $true; EffectiveDate = '2026-09-01' } | Should -Be 0
        Test-Path $script:RollbackPath | Should -BeFalse
    }

    It 'geeft 2 bij blijvers zonder jaarovergang' {
        Invoke-SyncScript @{ Force = $true; Repeater = '1001' } | Should -Be 2
        $fake.Context.Calls | Should -BeNullOrEmpty
    }

    It 'stopt met 2 bij een massale uitschrijving, ook met -Force, tenzij met -AllowMassDisable' {
        "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;1AA`n1002;Tom;Janssens;1AB`n1003;Lien;Maes;1AB" | Set-Content $script:InputPath
        Invoke-SyncScript @{ Force = $true } | Should -Be 0
        "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;1AA" | Set-Content $script:InputPath
        Invoke-SyncScript @{ Force = $true; Full = $true } | Should -Be 2
        $script:HostOutput | Should -Match '2 leerling\(en\) worden uitgeschreven'
        $script:HostOutput | Should -Match 'GESTOPT'
        @($fake.Context.Accounts.Values | Where-Object Enabled).Count | Should -Be 3
        Invoke-SyncScript @{ WhatIf = $true; Full = $true } | Should -Be 0
        Invoke-SyncScript @{ Force = $true; Full = $true; AllowMassDisable = $true } | Should -Be 0
        @($fake.Context.Accounts.Values | Where-Object Enabled).Count | Should -Be 1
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
