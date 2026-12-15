BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
}

Describe 'Import-SyncInput' {
    BeforeEach {
        $config = @{ ColumnMap = @{}; ClassProgression = @{ '1AA' = '2AA' } }
        $db = Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite"
        $list = Join-Path $TestDrive 'lijst.csv'
        "Internnummer;Voornaam;Naam;Klas`n1001;Sara;Peeters;1AA" | Set-Content $list
    }

    It 'geeft argumenten die New-SyncPlan aanvaardt' {
        $planArgs = (Import-SyncInput -Config $config -Database $db -InputPath $list).PlanArguments
        $plan = New-SyncPlan -Database $db -Provider (New-FakeProvider) @planArgs
        $plan.Kind | Should -Be 'Import'
        $plan.Items.Operation | Should -Be 'Create'
    }

    It 'jaarovergang zonder lijst: blijvers zitten in de promoties' {
        $planArgs = (Import-SyncInput -Config $config -Database $db -InputPath $list).PlanArguments
        New-SyncPlan -Database $db -Provider ($p = New-FakeProvider) @planArgs | Invoke-SyncPlan -Database $db -Provider $p | Out-Null
        $in = Import-SyncInput -Config $config -Database $db -Kind JaarOvergang -EffectiveDate '2027-09-01' -Repeater '1001'
        $in.Promotions.Status | Should -Be 'Repeated'
        $in.PlanArguments.ContainsKey('Repeater') | Should -BeFalse
        $in.PlanArguments.Promotion.Count | Should -Be 1
    }

    It 'weigert ongeldige combinaties' {
        { Import-SyncInput -Config $config -Database $db } | Should -Throw '*-InputPath is verplicht*'
        { Import-SyncInput -Config $config -Database $db -InputPath $list -ChoicePath $list } | Should -Throw '*-ChoicePath enkel*'
        { Import-SyncInput -Config $config -Database $db -InputPath $list -Repeater '1' } | Should -Throw '*Blijvers enkel*'
        { Import-SyncInput -Config $config -Database $db -Kind JaarOvergang } | Should -Throw '*-EffectiveDate*'
    }

    It 'ongeldige rijen staan in Data.RowErrors' {
        "Internnummer;Voornaam;Naam;Klas`n1001;;Peeters;1AA" | Set-Content $list
        try { Import-SyncInput -Config $config -Database $db -InputPath $list } catch { $fout = $_.Exception }
        $fout.Data['RowErrors'] | Should -Match 'Rij 2'
    }
}

Describe 'Get-NextEffectiveDate' {
    It 'geeft <Verwacht> vanaf <Datum>' -ForEach @(
        @{ Datum = '2026-12-15'; Verwacht = '2027-09-01' }
        @{ Datum = '2027-08-31'; Verwacht = '2027-09-01' }
        @{ Datum = '2027-09-01'; Verwacht = '2027-09-01' }
        @{ Datum = '2027-09-02'; Verwacht = '2028-09-01' }
    ) { (Get-NextEffectiveDate -Date $Datum).ToString('yyyy-MM-dd') | Should -Be $Verwacht }
}

Describe 'Uitvoering beveiligen' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $fake = New-FakeProvider
        $student = New-Student -InternalNumber 1001 -FirstName Sara -LastName Peeters -ClassCode 1AA
        $plan = New-SyncPlan -Student $student -Database $db -Provider $fake
    }

    It 'vingerafdruk verandert door een run, niet door een preview' {
        $voor = Get-StateFingerprint -Database $db
        $plan | Invoke-SyncPlan -Database $db -Provider $fake -WhatIf | Out-Null
        Get-StateFingerprint -Database $db | Should -Be $voor
        $plan | Invoke-SyncPlan -Database $db -Provider $fake | Out-Null
        Get-StateFingerprint -Database $db | Should -Not -Be $voor
    }

    It '-ExpectedState weigert een verouderd plan zonder run te registreren' {
        $voor = Get-StateFingerprint -Database $db
        $plan | Invoke-SyncPlan -Database $db -Provider $fake -ExpectedState $voor | Out-Null
        { $plan | Invoke-SyncPlan -Database $db -Provider $fake -ExpectedState $voor } | Should -Throw '*gewijzigd sinds het plan*'
        @(Get-StateRun -Database $db).Count | Should -Be 1
    }

    It 'weigert een tweede uitvoering zolang het slot bezet is; preview mag wel' {
        $slot = InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Lock-StateDatabase -Database $db }
        try {
            { $plan | Invoke-SyncPlan -Database $db -Provider $fake } | Should -Throw '*andere uitvoering*'
            $plan | Invoke-SyncPlan -Database $db -Provider $fake -WhatIf | Should -Not -BeNullOrEmpty
        }
        finally { $slot.Dispose() }
        $fake.Context.Calls | Should -BeNullOrEmpty
        ($plan | Invoke-SyncPlan -Database $db -Provider $fake).Status | Should -Be 'Succeeded'
    }

    It 'geeft het slot vrij na een fout' {
        $pad = Join-Path $TestDrive 'slot.csv'
        { $plan | Invoke-SyncPlan -Database $db -Provider $fake -ExpectedState 'X' -PasswordExportPath $pad } | Should -Throw
        ($plan | Invoke-SyncPlan -Database $db -Provider $fake).Status | Should -Be 'Succeeded'
    }
}
