BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
    $student = New-Student -InternalNumber 1 -FirstName 'A' -LastName 'B' -ClassCode '1A'
}

Describe 'New-AccountProvider' {
    It 'vereist alle contractoperaties' {
        { New-AccountProvider -Name 'X' -GetState {} -NewAccount {} -DisableAccount {} } | Should -Throw
    }

    It 'weigert ongeldige naam' {
        { New-AccountProvider -Name '1 X' -GetState {} -NewAccount {} -DisableAccount {} -MoveClass {} } | Should -Throw
    }
}

Describe 'Invoke-ProviderOperation' {
    It 'voert de volledige levenscyclus uit op de fake provider' {
        $p = New-FakeProvider
        (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'a.b', $null).Status | Should -Be 'Succeeded'
        (Invoke-ProviderOperation $p MoveClass -ArgumentList '1', '2A').Status | Should -Be 'Succeeded'
        (Invoke-ProviderOperation $p DisableAccount -ArgumentList '1').Status | Should -Be 'Succeeded'
        $state = (Invoke-ProviderOperation $p GetState).Output
        $state.ClassCode | Should -Be '2A'
        $state.Enabled | Should -BeFalse
    }

    It 'vangt fouten op als resultaat i.p.v. exception' {
        $p = New-FakeProvider -FailOn NewAccount
        $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'a.b', $null -Target '1'
        $r.Status | Should -Be 'Failed'
        $r.Error | Should -Match 'faalt'
        $r.Target | Should -Be '1'
    }

    It 'EnsureClass is optioneel; zonder implementatie Failed' {
        $p = New-AccountProvider -Name 'X' -GetState {} -NewAccount {} -DisableAccount {} -MoveClass {}
        $r = Invoke-ProviderOperation $p EnsureClass -ArgumentList '1AA'
        $r.Status | Should -Be 'Failed'
        $r.Error | Should -Match 'ondersteunt EnsureClass niet'
        (Invoke-ProviderOperation (New-FakeProvider) EnsureClass -ArgumentList '1AA').Status | Should -Be 'Succeeded'
    }

    It 'voert niets uit bij -WhatIf, behalve GetState' {
        $p = New-FakeProvider
        (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'a.b', $null -WhatIf).Status | Should -Be 'Skipped'
        (Invoke-ProviderOperation $p GetState -WhatIf).Status | Should -Be 'Succeeded'
        $p.Context.Calls | Should -Be @('GetState')
    }
}

Describe 'Import-SchoolConfig' {
    It 'laadt het voorbeeld en vult standaardwaarden aan' {
        $config = Import-SchoolConfig -Path "$PSScriptRoot/../../config/school.example.psd1"
        $config.Providers.Smartschool.Enabled | Should -BeTrue
        $config.Username.Format | Should -Be '{first}.{last}'
    }

    It 'weigert provider zonder Enabled' {
        $path = Join-Path $TestDrive 'bad.psd1'
        "@{ SchoolName = 'X'; Providers = @{ AD = @{} } }" | Set-Content $path
        { Import-SchoolConfig -Path $path } | Should -Throw '*Enabled*'
    }
}
