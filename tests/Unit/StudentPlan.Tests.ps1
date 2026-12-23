# Plannen voor één of enkele leerlingen, en de toestand en geschiedenis per leerling.
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
    function New-TestStudent($Id, $First, $Last, $Class) { New-Student -InternalNumber $Id -FirstName $First -LastName $Last -ClassCode $Class }
    function New-Choice($Id, $Class) { [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = "$Id"; ClassCode = $Class } }
    function Invoke-TestPlan($Plan) { $Plan | Invoke-SyncPlan -Database $db -Provider $a, $b -WarningAction SilentlyContinue }
}


Describe 'Leerlingen' {
    BeforeEach {
        $quiet = @{ WarningAction = 'SilentlyContinue' }
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $a = New-FakeProvider -Name 'FakeA'
        $b = New-FakeProvider -Name 'FakeB'
        $config = @{ ClassProgression = @{ '1AA' = '2AA'; '4HA' = @('5HA', '5AD'); '6HA' = $null } }
        $students = @(
            New-TestStudent 1001 'Sara' 'Peeters' '1AA'
            New-TestStudent 1002 'Tom' 'Janssens' '1AA'
            New-TestStudent 1003 'Chloé' 'Maes' '4HA'
            New-TestStudent 1004 'Elif' 'Yilmaz' '4HA'
            New-TestStudent 1005 'Daan' 'Claes' '1AA'
        )
        Invoke-TestPlan (New-SyncPlan -Student $students -Database $db -Provider $a, $b) | Out-Null

        # Onafgewerkt werk bij anderen: 1002 klaswissel mislukt op B, 1005 uitschrijving mislukt op B, 1006 aanmaken mislukt op B.
        $b.Context.FailOn = 'MoveClass', 'DisableAccount', 'NewAccount'
        $students[1].ClassCode = '1AB'
        Invoke-TestPlan (New-SyncPlan -Student (@($students[0..3]) + (New-TestStudent 1006 'Lien' 'Wouters' '1AA')) -Database $db -Provider $a, $b -Full @quiet) | Out-Null
        $b.Context.FailOn = @()
        $a.Context.Calls.Clear(); $b.Context.Calls.Clear()
        $args1 = @{ Database = $db; Provider = @($a, $b); Config = $config; WarningAction = 'SilentlyContinue' }
        function Get-OtherState { @(Get-StateStudent -Database $db; Get-StateAccount -Database $db) | Where-Object InternalNumber -NE '1001' | ConvertTo-Json }
    }

    Context 'Plan voor één leerling' {
        It 'een gewoon plan zou het openstaande werk van de anderen wel meenemen' {
            $plan = New-SyncPlan -Student (Get-StateStudent -Database $db -Status Active) -Database $db -Provider $a, $b @quiet
            $plan.Items.InternalNumber | Sort-Object | Should -Be @('1002', '1005', '1006')
        }

        It 'klas wijzigen raakt enkel die leerling' {
            $before = Get-OtherState
            $plan = New-StudentPlan @args1 -InternalNumber 1001 -ClassCode '1AB'
            $plan.Kind | Should -Be 'Manual'
            $plan.Items | ForEach-Object { "$($_.Provider):$($_.Operation):$($_.InternalNumber):$($_.ClassCode)" } |
                Should -Be @('FakeA:MoveClass:1001:1AB', 'FakeB:MoveClass:1001:1AB')
            $plan.Students.InternalNumber | Should -Be '1001'
            $plan.Leavers | Should -BeNullOrEmpty
            $plan.Warnings | Should -HaveCount 1
            $plan.Warnings[0] | Should -Match 'volgende import.*WISA'

            (Invoke-TestPlan $plan).Status | Should -Be 'Succeeded'
            @($a.Context.Calls) + @($b.Context.Calls) | Should -Be @('MoveClass:1001:1AB', 'MoveClass:1001:1AB')
            (Get-StateStudent -Database $db -InternalNumber 1001).ClassCode | Should -Be '1AB'
            Get-OtherState | Should -Be $before
        }

        It 'uitschrijven raakt enkel die leerling, zonder waarschuwing over een onvolledige lijst' {
            $before = Get-OtherState
            $plan = New-StudentPlan @args1 -InternalNumber 1001 -Leave
            $plan.Items | ForEach-Object { "$($_.Operation):$($_.InternalNumber)" } | Should -Be @('Disable:1001', 'Disable:1001')
            $plan.Items[0].Reason | Should -Be 'Manueel uitgeschreven'
            $plan.Leavers.InternalNumber | Should -Be '1001'
            $plan.Warnings | Should -HaveCount 1
            Invoke-TestPlan $plan | Out-Null
            @($a.Context.Calls) + @($b.Context.Calls) | Should -Be @('DisableAccount:1001', 'DisableAccount:1001')
            (Get-StateStudent -Database $db -InternalNumber 1001).Status | Should -Be 'Left'
            Get-OtherState | Should -Be $before
        }

        It 'toevoegen raakt enkel de nieuwe leerling en weigert een bestaand actief nummer' {
            $before = Get-OtherState
            $plan = New-StudentPlan @args1 -Student (New-TestStudent 2001 'Sara' 'Peeters' '1AA')
            $plan.Items | ForEach-Object { "$($_.Operation):$($_.InternalNumber):$($_.Username)" } | Select-Object -Unique | Should -Be 'Create:2001:sara.peeters2'
            Invoke-TestPlan $plan | Out-Null
            @($a.Context.Calls) + @($b.Context.Calls) | Should -Be @('NewAccount:2001', 'NewAccount:2001')
            Get-StateStudent -Database $db -InternalNumber 1002 | Select-Object -ExpandProperty ClassCode | Should -Be '1AB'
            (Get-OtherState) -replace '(?s).', '' | Should -Be ($before -replace '(?s).', '')
            { New-StudentPlan @args1 -Student (New-TestStudent 1001 'X' 'Y' '1AA') } | Should -Throw '*Sara Peeters*1001*al actief*'
        }

        It 'toevoegen heractiveert een uitgeschreven leerling en zegt dat' {
            Invoke-TestPlan (New-StudentPlan @args1 -InternalNumber 1001 -Leave) | Out-Null
            $plan = New-StudentPlan @args1 -Student (New-TestStudent 1001 'Sara' 'Peeters' '1AB')
            $plan.Items.Reason | Select-Object -Unique | Should -Be 'Heractivatie'
            $plan.Items.Username | Select-Object -Unique | Should -Be 'sara.peeters'
            $plan.Warnings -join '|' | Should -Match 'uitgeschreven.*geheractiveerd'
            $plan.Warnings -join '|' | Should -Not -Match 'Klopt het nummer'
            (New-StudentPlan @args1 -Student (New-TestStudent 1001 'Iemand' 'Anders' '1AB')).Warnings -join '|' | Should -Match 'Sara Peeters.*Klopt het nummer'
        }

        It 'zelfde klas kiezen werkt enkel het openstaande werk van die leerling af' {
            $plan = New-StudentPlan @args1 -InternalNumber 1002 -ClassCode '1AB'
            $plan.Items | ForEach-Object { "$($_.Provider):$($_.Operation):$($_.InternalNumber)" } | Should -Be 'FakeB:MoveClass:1002'
            $plan.Warnings | Should -BeNullOrEmpty
            $plan.StateChanges | Should -Be 0
            $plan = New-StudentPlan @args1 -InternalNumber 1005 -Leave
            $plan.Items | ForEach-Object { "$($_.Provider):$($_.Operation):$($_.InternalNumber)" } | Should -Be 'FakeB:Disable:1005'
        }

        It 'uitschrijven zonder enig account wijzigt enkel de state' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = (New-TestStudent 3001 'Zonder' 'Account' '1AA') } { Set-StateStudent -Database $db -Student $s }
            $plan = New-StudentPlan @args1 -InternalNumber 3001 -Leave
            $plan.Items | Should -BeNullOrEmpty
            $plan.StateChanges | Should -Be 1
            (Invoke-TestPlan $plan).Status | Should -Be 'Succeeded'
            (Get-StateStudent -Database $db -InternalNumber 3001).Status | Should -Be 'Left'
        }

        It 'weigert een onbekend nummer en een klaswissel of uitschrijving van wie al weg is' {
            { New-StudentPlan @args1 -InternalNumber 9999 -ClassCode '1AB' } | Should -Throw '*9999*niet gevonden*'
            Invoke-TestPlan (New-StudentPlan @args1 -InternalNumber 1001 -Leave) | Out-Null
            { New-StudentPlan @args1 -InternalNumber 1001 -ClassCode '1AB' } | Should -Throw '*uitgeschreven*'
            { New-StudentPlan @args1 -InternalNumber 1001 -Leave } | Should -Throw '*al uitgeschreven*'
        }

        It 'New-SyncPlan -InternalNumber houdt anderen uit het plan, ook als ze in de lijst staan' {
            $plan = New-SyncPlan -Student (@($students) + (New-TestStudent 7 'N' 'N' '1AA')) -Database $db -Provider $a, $b -InternalNumber 1002 @quiet
            $plan.Students.InternalNumber | Should -Be '1002'
            $plan.Items.InternalNumber | Select-Object -Unique | Should -Be '1002'
            { New-SyncPlan -Student $students -Database $db -Provider $a -InternalNumber 1001 -Kind JaarOvergang -EffectiveDate '2026-09-01' -Repeater 1002 } | Should -Throw '*Repeater*'
        }
    }

    Context 'Klaskeuze van wachtenden' {
        BeforeEach {
            # 1AB heeft geen mapping: mag een keuze voor 1003 niet blokkeren.
            $config.ClassProgression['1AB'] = '2AB'
            $p = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028
            Invoke-TestPlan (New-SyncPlan -Student @($p | Where-Object Student | ForEach-Object Student) -Database $db -Provider $a, $b -Kind JaarOvergang -EffectiveDate '2027-09-01' -Promotion $p @quiet) | Out-Null
            $config.ClassProgression.Remove('1AB')
            $b.Context.Accounts['1002'].ClassCode = 'X'
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Set-StateAccount -Database $db -Provider FakeB -InternalNumber 1002 -Username tom.janssens -ClassCode '1AA' -Enabled $true }
            $a.Context.Calls.Clear(); $b.Context.Calls.Clear()
        }

        It 'verwerkt enkel de gekozen leerling, met het schooljaar van de registratie' {
            $plan = New-ClassChoicePlan @args1 -Choice (New-Choice 1003 '5AD')
            $plan.Kind | Should -Be 'JaarOvergang'
            $plan.EffectiveDate | Should -Be ([datetime]'2027-09-01')
            $plan.Promotions.InternalNumber | Should -Be '1003'
            ($plan.Items | Where-Object InternalNumber).InternalNumber | Select-Object -Unique | Should -Be '1003'
            $plan.Warnings -join '|' | Should -Match 'WISA'
            Invoke-TestPlan $plan | Out-Null
            $a.Context.Calls | Should -Be @('EnsureClass:5AD', 'MoveClass:1003:5AD')
            $b.Context.Calls | Should -Be @('EnsureClass:5AD', 'MoveClass:1003:5AD')
            (Get-PendingPromotion -Database $db -Config $config).InternalNumber | Should -Be '1004'
        }

        It 'weigert <Naam>' -ForEach @(
            @{ Naam = 'wie niet wacht'; Id = '1001'; Klas = '3AA'; Fout = "*'1001' wacht niet*" }
            @{ Naam = 'een klas die geen doel is'; Id = '1003'; Klas = '6HA'; Fout = '*ongeldig*5HA of 5AD*' }
        ) {
            { New-ClassChoicePlan @args1 -Choice (New-Choice 1004 '5HA'), (New-Choice $Id $Klas) } | Should -Throw $Fout
        }

        It 'blijver: telt als statewijziging, ook zonder platformactie, en wacht daarna niet meer' {
            $a.PSObject.Properties.Remove('EnsureClass')
            $plan = New-ClassChoicePlan -Database $db -Provider $a -Config $config -Repeater 1003 -WarningAction SilentlyContinue
            $plan.Items | Should -BeNullOrEmpty
            $plan.StateChanges | Should -Be 1
            $plan.Promotions.Status | Should -Be 'Repeated'
            $plan | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            (Get-PendingPromotion -Database $db -Config $config).InternalNumber | Should -Be '1004'
            { New-ClassChoicePlan @args1 -Repeater 1003 } | Should -Throw "*'1003' wacht niet*"
            { New-ClassChoicePlan @args1 } | Should -Throw '*minstens één*'
        }

        It 'laatstejaars die nog niet beslist was: uitschrijven raakt enkel die leerling' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Set-StateStudent -Database $db -Student (New-Student -InternalNumber 1004 -FirstName Elif -LastName Yilmaz -ClassCode 6HA) }
            $plan = New-ClassChoicePlan @args1 -Choice (New-Choice 1004 'UITSCHRIJVEN')
            $plan.Leavers.InternalNumber | Should -Be '1004'
            ($plan.Items | Where-Object InternalNumber).InternalNumber | Select-Object -Unique | Should -Be '1004'
            Invoke-TestPlan $plan | Out-Null
            (Get-StateStudent -Database $db -InternalNumber 1004).Status | Should -Be 'Left'
            (Get-PendingPromotion -Database $db -Config $config).InternalNumber | Should -Be '1003'
        }

        It 'weigert een tweede keer' {
            Invoke-TestPlan (New-ClassChoicePlan @args1 -Choice (New-Choice 1003 '5AD')) | Out-Null
            { New-ClassChoicePlan @args1 -Choice (New-Choice 1003 '5HA') } | Should -Throw '*wacht niet*'
        }
    }

    Context 'Get-StudentOverview' {
        It 'meldt per platform hoe het account afwijkt' {
            $o = @{}
            foreach ($s in Get-StudentOverview -Database $db -Provider 'FakeA', 'FakeB') { $o[$s.InternalNumber] = $s }
            $o.Count | Should -Be 6
            $o['1001'].Deviates | Should -BeFalse
            $o['1001'].Username | Should -Be 'sara.peeters'
            $o['1001'].Accounts.Provider | Should -Be @('FakeA', 'FakeB')
            ($o['1002'].Accounts | Where-Object Provider -EQ 'FakeB').Deviation | Should -Be 'OtherClass'
            ($o['1002'].Accounts | Where-Object Provider -EQ 'FakeA').Deviation | Should -BeNullOrEmpty
            ($o['1005'].Accounts | Where-Object Provider -EQ 'FakeB').Deviation | Should -Be 'StillActive'
            $none = $o['1006'].Accounts | Where-Object Provider -EQ 'FakeB'
            $none.Status | Should -Be 'None'
            $none.Deviation | Should -Be 'NoAccount'
        }

        It 'een uitgeschakeld account van een actieve leerling wijkt af; een platform dat uit staat telt niet mee' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Set-StateAccount -Database $db -Provider FakeB -InternalNumber 1001 -Username sara.peeters -ClassCode '1AA' -Enabled $false }
            $s = Get-StudentOverview -Database $db -Provider FakeA, FakeB -InternalNumber 1001
            ($s.Accounts | Where-Object Provider -EQ 'FakeB').Deviation | Should -Be 'Disabled'
            $s = Get-StudentOverview -Database $db -Provider FakeA -InternalNumber 1001
            $s.Deviates | Should -BeFalse
            ($s.Accounts | Where-Object Provider -EQ 'FakeB').Enforced | Should -BeFalse
        }
    }

    Context 'Get-StudentHistory' {
        It 'geeft enkel echte acties van die leerling, nieuwste eerst' {
            New-StudentPlan @args1 -InternalNumber 1002 -Leave | Invoke-SyncPlan -Database $db -Provider $a, $b -WhatIf | Out-Null
            $h = @(Get-StudentHistory -Database $db -InternalNumber 1002)
            $h | ForEach-Object { "$($_.Provider):$($_.Operation):$($_.Status)" } |
                Should -Be @('FakeB:MoveClass:Failed', 'FakeA:MoveClass:Succeeded', 'FakeB:NewAccount:Succeeded', 'FakeA:NewAccount:Succeeded')
            $h[0].Message | Should -Match 'faalt'
            $h[0].RunId | Should -Not -BeNullOrEmpty
            $h[0].FromClass | Should -BeNullOrEmpty   # de audit kent geen klassen
        }

        It 'toont oude en nieuwe klas enkel bij een jaarovergang via de mapping' {
            $config.ClassProgression['1AB'] = '2AB'
            $p = Get-PromotedStudent -Database $db -Config $config -SchoolYear 2027-2028
            Invoke-TestPlan (New-SyncPlan -Student @($p | Where-Object Student | ForEach-Object Student) -Database $db -Provider $a, $b -Kind JaarOvergang -EffectiveDate '2027-09-01' -Promotion $p @quiet) | Out-Null
            $h = @(Get-StudentHistory -Database $db -InternalNumber 1001)
            "$($h[0].Operation) $($h[0].FromClass) $($h[0].ToClass)" | Should -Be 'MoveClass 1AA 2AA'
            $h[-1].FromClass | Should -BeNullOrEmpty
        }
    }
}
