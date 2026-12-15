BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"

    function New-TestStudent($Id, $First, $Last, $Class) {
        New-Student -InternalNumber $Id -FirstName $First -LastName $Last -ClassCode $Class
    }
}

Describe 'Export-StateSnapshot en Import-RepeaterList' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $a = New-FakeProvider -Name 'FakeA'
        $s1 = New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1AA' -GroupCode '1A' -BirthDate '2014-03-14'
        $s2 = New-TestStudent 1002 'Sara' 'Peeters' '1AB'
        New-SyncPlan -Student $s1, $s2 -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
        New-SyncPlan -Student $s1 -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
        $file = Join-Path $TestDrive "snap-$([guid]::NewGuid()).csv"
    }

    It 'schrijft enkel actieve leerlingen, terug te lezen met Import-StudentList' {
        Export-StateSnapshot -Database $db -Path $file | Should -BeOfType [IO.FileInfo]
        $back = @(Import-StudentList -Path $file)
        $back | Should -HaveCount 1
        $back[0].InternalNumber | Should -Be '1001'
        $back[0].FirstName | Should -Be 'Émile'
        $back[0].GroupCode | Should -Be '1A'
        $back[0].BirthDate | Should -Be ([datetime]'2014-03-14')
    }

    It 'gebruikt de kolomnamen uit de config' {
        Export-StateSnapshot -Database $db -Path $file -ColumnMap @{ ClassCode = 'Klasgroep' } | Out-Null
        (Get-Content $file -TotalCount 1) | Should -Match 'Klasgroep'
        (Import-StudentList -Path $file -ColumnMap @{ ClassCode = 'Klasgroep' }).ClassCode | Should -Be '1AA'
    }

    It '-WhatIf schrijft niets en een bestaand bestand wordt niet overschreven' {
        Export-StateSnapshot -Database $db -Path $file -WhatIf
        Test-Path $file | Should -BeFalse
        'x' | Set-Content $file
        { Export-StateSnapshot -Database $db -Path $file } | Should -Throw '*bestaat al*'
    }

    It 'leest blijvers met ; of , en kolomaliassen' {
        "Internnummer;Opmerking`n1001;x`n 1002 ;`n1001;dubbel`n;leeg" | Set-Content $file
        Import-RepeaterList -Path $file | Should -Be @('1001', '1002')
        $f2 = Join-Path $TestDrive "b-$([guid]::NewGuid()).csv"
        "Stamboeknummer,Naam`n1003,X" | Set-Content $f2
        Import-RepeaterList -Path $f2 | Should -Be '1003'
    }

    It 'faalt zonder internnummerkolom' {
        "Naam`nX" | Set-Content $file
        { Import-RepeaterList -Path $file } | Should -Throw '*Internnummer*'
    }
}

Describe 'Initialize-AccountProvider' {
    It 'maakt enkel ingeschakelde providers met bestaande factory' {
        $config = @{
            SchoolName = 'Test'
            Providers  = @{
                Onbekend    = @{ Enabled = $true }
                Smartschool = @{ Enabled = $true; Url = 'http://x/Webservices/V3'; AccessCode = 'x' }
                M365        = @{ Enabled = $false }
            }
        }
        $providers = @(Initialize-AccountProvider -Config $config -WarningVariable warn -WarningAction SilentlyContinue)
        $providers.Name | Should -Be @('Smartschool')
        $warn | Should -Match 'New-OnbekendProvider'
    }
}

Describe 'Sync-kern' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $a = New-FakeProvider -Name 'FakeA'
        $b = New-FakeProvider -Name 'FakeB'
        $students = @(
            New-TestStudent 1001 'Émile' 'Dubois' '1AA'
            New-TestStudent 1002 'Emile' 'Dubois' '1AB'
            New-TestStudent 1003 'Sara' 'Peeters' '1AA'
        )
    }

    Context 'New-SyncPlan' {
        It 'plant Create per leerling en provider met unieke gebruikersnamen' {
            $plan = New-SyncPlan -Student $students -Database $db -Provider $a, $b
            $plan.Items.Count | Should -Be 6
            $plan.Items.Operation | Sort-Object -Unique | Should -Be 'Create'
            $names = $plan.Items | Where-Object Provider -EQ 'FakeA' | Sort-Object InternalNumber | ForEach-Object Username
            $names | Should -Be @('emile.dubois', 'emile.dubois2', 'sara.peeters')
            # Zelfde naam op elke provider.
            ($plan.Items | Where-Object InternalNumber -EQ '1002').Username | Sort-Object -Unique | Should -Be 'emile.dubois2'
        }

        It 'gebruikt Username-formaat uit config' {
            $plan = New-SyncPlan -Student $students[2] -Database $db -Provider $a -Config @{ Username = @{ Format = '{f}{last}' } }
            $plan.Items[0].Username | Should -Be 'speeters'
        }

        It 'wijzigt niets' {
            New-SyncPlan -Student $students -Database $db -Provider $a | Out-Null
            $a.Context.Calls.Count | Should -Be 0
            Get-StateStudent -Database $db | Should -BeNullOrEmpty
        }

        It 'plant MoveClass, Disable en niets voor ongewijzigd' {
            New-SyncPlan -Student $students -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            $students[0].ClassCode = '2AA'
            $plan = New-SyncPlan -Student $students[0], $students[1] -Database $db -Provider $a
            $plan.Items.Count | Should -Be 2
            ($plan.Items | Where-Object Operation -EQ 'MoveClass').InternalNumber | Should -Be '1001'
            ($plan.Items | Where-Object Operation -EQ 'Disable').InternalNumber | Should -Be '1003'
            $plan.Leavers.InternalNumber | Should -Be '1003'

            $full = New-SyncPlan -Student $students[0], $students[1] -Database $db -Provider $a -IncludeNoChange
            ($full.Items | Where-Object Operation -EQ 'NoChange').InternalNumber | Should -Be '1002'
        }

        It 'plant heractivatie als Create met bestaande gebruikersnaam' {
            New-SyncPlan -Student $students -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            New-SyncPlan -Student $students[0], $students[2] -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            $plan = New-SyncPlan -Student $students -Database $db -Provider $a
            $plan.Items | Should -HaveCount 1
            $plan.Items[0].Operation | Should -Be 'Create'
            $plan.Items[0].Reason | Should -Be 'Heractivatie'
            $plan.Items[0].Username | Should -Be 'emile.dubois2'
        }

        It 'meldt drift met -CompareLive' {
            New-SyncPlan -Student $students -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            $a.Context.Accounts.Remove('1001')
            $a.Context.Accounts['9999'] = [pscustomobject]@{ InternalNumber = '9999'; Username = 'x'; ClassCode = '1AA'; Enabled = $true }
            $a.Context.Accounts['1003'].ClassCode = '6ZZ'
            $plan = New-SyncPlan -Student $students -Database $db -Provider $a -CompareLive -WarningAction SilentlyContinue
            $plan.Warnings.Count | Should -Be 3
            $plan.Warnings -join "`n" | Should -Match "'1001' staat in state maar niet"
            $plan.Warnings -join "`n" | Should -Match "'9999' staat in provider maar niet"
            $plan.Warnings -join "`n" | Should -Match "'1003' state=1AA"
        }
    }

    Context 'Jaarovergang' {
        BeforeEach {
            New-SyncPlan -Student $students -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            $a.Context.Calls.Clear()
            $next = @(
                New-TestStudent 1001 'Émile' 'Dubois' '2AA'
                New-TestStudent 1002 'Emile' 'Dubois' '2AB'
                New-TestStudent 1004 'Lien' 'Maes' '1AA'
            )
            $plain = New-AccountProvider -Name 'Plain' -GetState {} -NewAccount {} -DisableAccount {} -MoveClass {}
        }

        It 'vereist EffectiveDate' {
            { New-SyncPlan -Student $next -Database $db -Provider $a -Kind JaarOvergang } | Should -Throw '*EffectiveDate*'
        }

        It 'plant EnsureClass per klas, enkel voor providers die het ondersteunen' {
            $plan = New-SyncPlan -Student $next -Database $db -Provider $a, $plain -Kind JaarOvergang -EffectiveDate '2026-09-01'
            $plan.Kind | Should -Be 'JaarOvergang'
            $ensure = @($plan.Items | Where-Object Operation -EQ 'EnsureClass')
            $ensure.Provider | Sort-Object -Unique | Should -Be 'FakeA'
            $ensure.ClassCode | Should -Be @('1AA', '2AA', '2AB')
        }

        It 'een gewone import plant geen EnsureClass' {
            $plan = New-SyncPlan -Student $next -Database $db -Provider $a
            $plan.Kind | Should -Be 'Import'
            $plan.Items.Operation | Should -Not -Contain 'EnsureClass'
        }

        It 'voert klassen eerst uit, met datum, zonder state voor klassen' {
            $a.MoveClass = { param($Context, $InternalNumber, $ClassCode, $EffectiveDate) $Context.Calls.Add("MoveClass:${InternalNumber}:$ClassCode@$($EffectiveDate.ToString('yyyy-MM-dd'))") }
            $run = New-SyncPlan -Student $next -Database $db -Provider $a -Kind JaarOvergang -EffectiveDate '2026-09-01' |
                Invoke-SyncPlan -Database $db -Provider $a
            $run.Kind | Should -Be 'JaarOvergang'
            $run.Status | Should -Be 'Succeeded'
            $a.Context.Calls | Should -Be @(
                'EnsureClass:1AA', 'EnsureClass:2AA', 'EnsureClass:2AB',
                'NewAccount:1004', 'MoveClass:1001:2AA@2026-09-01', 'MoveClass:1002:2AB@2026-09-01', 'DisableAccount:1003')
            @(Get-StateAccount -Database $db).InternalNumber | Should -Not -Contain '1AA'
            ($run.Audit | Where-Object operation -EQ 'EnsureClass').target | Should -Be @('1AA', '2AA', '2AB')
        }

        It 'blijver houdt zijn klas uit de state' {
            $plan = New-SyncPlan -Student $next -Database $db -Provider $a -Kind JaarOvergang -EffectiveDate '2026-09-01' -Repeater 1001
            $plan.Items | Where-Object InternalNumber -EQ '1001' | Should -BeNullOrEmpty
            ($plan.Students | Where-Object InternalNumber -EQ '1001').ClassCode | Should -Be '1AA'
            $plan.Repeaters | Should -HaveCount 1
            $r = $plan.Repeaters[0]
            $r.Status | Should -Be 'Kept'
            $r.CurrentClass | Should -Be '1AA'
            $r.ListedClass | Should -Be '2AA'
            # Klas van de blijver wordt ook voorzien; de lijstklas 2AA niet meer.
            ($plan.Items | Where-Object Operation -EQ 'EnsureClass').ClassCode | Should -Be @('1AA', '2AB')
        }

        It 'blijver die niet in de lijst staat, blijft actief' {
            $plan = New-SyncPlan -Student $next -Database $db -Provider $a -Kind JaarOvergang -EffectiveDate '2026-09-01' -Repeater 1003 -WarningAction SilentlyContinue
            $plan.Items | Where-Object InternalNumber -EQ '1003' | Should -BeNullOrEmpty
            $plan.Leavers | Should -BeNullOrEmpty
            $plan.Repeaters[0].Status | Should -Be 'KeptNotListed'
            $plan.Warnings -join "`n" | Should -Match "Blijver '1003' staat niet in de lijst"
        }

        It 'meldt blijvers die niet in de state staan' {
            $plan = New-SyncPlan -Student $next -Database $db -Provider $a -Kind JaarOvergang -EffectiveDate '2026-09-01' -Repeater 1004, 9999 -WarningAction SilentlyContinue
            ($plan.Repeaters | Sort-Object InternalNumber).Status | Should -Be @('NotInState', 'NotInState')
            ($plan.Items | Where-Object InternalNumber -EQ '1004').Operation | Should -Be 'Create'
            $plan.Warnings -join "`n" | Should -Match "'9999'.*genegeerd"
            $plan.Warnings -join "`n" | Should -Match "'1004'.*volgens de lijst"
        }

        It 'blijvers enkel bij een jaarovergang' {
            { New-SyncPlan -Student $next -Database $db -Provider $a -Repeater 1001 } | Should -Throw '*JaarOvergang*'
        }

        It 'apply houdt de klas van een blijver in de state' {
            New-SyncPlan -Student $next -Database $db -Provider $a -Kind JaarOvergang -EffectiveDate '2026-09-01' -Repeater 1001 |
                Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            (Get-StateStudent -Database $db -InternalNumber 1001).ClassCode | Should -Be '1AA'
            (Get-StateAccount -Database $db | Where-Object InternalNumber -EQ '1001').ClassCode | Should -Be '1AA'
        }

        It 'rollback-bestand zet een jaarovergang terug als gewone import' {
            $file = Join-Path $TestDrive "rollback-$([guid]::NewGuid()).csv"
            $before = Get-StateStudent -Database $db -Status Active | Select-Object InternalNumber, ClassCode
            Export-StateSnapshot -Database $db -Path $file | Out-Null
            New-SyncPlan -Student $next -Database $db -Provider $a -Kind JaarOvergang -EffectiveDate '2026-09-01' |
                Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            $a.Context.Calls.Clear()

            $plan = New-SyncPlan -Student (Import-StudentList -Path $file) -Database $db -Provider $a
            ($plan.Items | ForEach-Object { "$($_.Operation):$($_.InternalNumber)" } | Sort-Object) |
                Should -Be @('Create:1003', 'Disable:1004', 'MoveClass:1001', 'MoveClass:1002')
            $plan | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            Get-StateStudent -Database $db -Status Active | Select-Object InternalNumber, ClassCode |
                ConvertTo-Json | Should -Be ($before | ConvertTo-Json)
        }

        It 'waarschuwt voor een ingangsdatum in de toekomst, enkel als een platform zonder ingangsdatum meedoet' {
            $arguments = @{ Student = $next; Database = $db; Kind = 'JaarOvergang'; EffectiveDate = [datetime]::Today.AddDays(30); WarningAction = 'SilentlyContinue' }
            (New-SyncPlan @arguments -Provider $a).Warnings -join "`n" | Should -Not -Match 'toekomst'
            $ad = New-AccountProvider -Name 'AD' -NoEffectiveDate -GetState {} -NewAccount {} -DisableAccount {} -MoveClass {}
            (New-SyncPlan @arguments -Provider $a, $ad).Warnings -join "`n" | Should -Match 'toekomst, maar AD voert'
        }
    }

    Context 'Waarschuwing massale uitschrijving' {
        It 'waarschuwt boven 30% vanaf 10 actieve leerlingen' {
            $many = 1..10 | ForEach-Object { New-TestStudent (2000 + $_) 'Leerling' "Nummer$_" '1AA' }
            New-SyncPlan -Student $many -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            (New-SyncPlan -Student $many[0..6] -Database $db -Provider $a).Warnings | Should -BeNullOrEmpty
            $plan = New-SyncPlan -Student $many[0..5] -Database $db -Provider $a -WarningAction SilentlyContinue
            $plan.Warnings -join "`n" | Should -Match '4 van 10 .*40%'
        }
    }

    Context 'Waarschuwing ontbrekende klas of te korte lijst' {
        BeforeEach {
            $school = @(
                1..20 | ForEach-Object { New-TestStudent (3000 + $_) 'Leerling' "Groot$_" '2AA' }
                1..3 | ForEach-Object { New-TestStudent (3100 + $_) 'Leerling' "Klein$_" '1AA' }
                New-TestStudent 3200 'Leerling' 'Alleen' '1AB'
                1..2 | ForEach-Object { New-TestStudent (3300 + $_) 'Leerling' "Laatste$_" '6HA' }
            )
            New-SyncPlan -Student $school -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            function Get-PlanWarning([hashtable]$Arguments) { (New-SyncPlan -Database $db -Provider $a @Arguments -WarningAction SilentlyContinue).Warnings -join "`n" }
        }

        It 'waarschuwt als een klas volledig uit de lijst verdwijnt' {
            $text = Get-PlanWarning @{ Student = @($school | Where-Object ClassCode -NotIn '1AA', '1AB') }
            $text | Should -Match '1AA \(3\)'
            $text | Should -Not -Match '1AB'   # één leerling: kan een gewone vertrekker zijn
        }

        It 'waarschuwt niet als er iemand van de klas overblijft' {
            Get-PlanWarning @{ Student = @($school | Where-Object InternalNumber -NotIn '3101', '3102') } | Should -BeNullOrEmpty
        }

        It 'jaarovergang: geen waarschuwing voor laatstejaars, wel voor een andere klas' {
            $config = @{ ClassProgression = @{ '6HA' = $null; '1AA' = '2AA'; '1AB' = '2AA'; '2AA' = '3AA' } }
            $arguments = @{ Kind = 'JaarOvergang'; EffectiveDate = [datetime]'2026-09-01'; Config = $config }
            Get-PlanWarning ($arguments + @{ Student = @($school | Where-Object ClassCode -NE '6HA') }) | Should -BeNullOrEmpty
            Get-PlanWarning ($arguments + @{ Student = @($school | Where-Object ClassCode -NotIn '6HA', '1AA') }) | Should -Match '1AA \(3\)'
            Get-PlanWarning @{ Student = @($school | Where-Object ClassCode -NE '6HA'); Config = $config } | Should -Match '6HA \(2\)'
        }

        It 'waarschuwt ook bij minder dan 10 leerlingen als de meesten vertrekken' {
            $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
            New-SyncPlan -Student $students -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            Get-PlanWarning @{ Student = $students[0] } | Should -Match '2 van 3 actieve'
            Get-PlanWarning @{ Student = $students[0, 1] } | Should -BeNullOrEmpty
        }
    }

    Context 'Waarschuwing onbekende klas' {
        It 'meldt klassen buiten ClassProgression en state, enkel met een mapping' {
            New-SyncPlan -Student $students[0] -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            $list = $students[0], (New-TestStudent 5 'A' 'B' '1AAA'), (New-TestStudent 6 'A' 'C' '2AA')
            $config = @{ ClassProgression = @{ '1AB' = @('2AA', '2AB') } }
            $plan = New-SyncPlan -Student $list -Database $db -Provider $a -Config $config -WarningAction SilentlyContinue
            $plan.Warnings | Should -HaveCount 1
            $plan.Warnings[0] | Should -Match '1AAA \(1\)'
            (New-SyncPlan -Student $list -Database $db -Provider $a).Warnings | Should -BeNullOrEmpty
        }
    }

    Context 'Invoke-SyncPlan' {
        It 'maakt accounts aan en registreert state en audit' {
            $run = New-SyncPlan -Student $students -Database $db -Provider $a, $b | Invoke-SyncPlan -Database $db -Provider $a, $b
            $run.Status | Should -Be 'Succeeded'
            $run.Succeeded | Should -Be 6
            $a.Context.Accounts.Count | Should -Be 3
            @(Get-StateAccount -Database $db -Provider FakeB).Count | Should -Be 3
            @(Get-StateStudent -Database $db -Status Active).Count | Should -Be 3
        }

        It '-WhatIf: preview-run, geen provider- of state-wijzigingen' {
            $plan = New-SyncPlan -Student $students -Database $db -Provider $a
            $run = Invoke-SyncPlan -Plan $plan -Database $db -Provider $a -WhatIf
            $run.Preview | Should -BeTrue
            $run.Skipped | Should -Be 3
            $a.Context.Calls.Count | Should -Be 0
            Get-StateAccount -Database $db | Should -BeNullOrEmpty
            Get-StateStudent -Database $db | Should -BeNullOrEmpty
        }

        It 'fout bij één provider stopt de andere niet; volgende run herstelt' {
            $broken = New-FakeProvider -Name 'FakeB' -FailOn NewAccount
            $plan = New-SyncPlan -Student $students -Database $db -Provider $a, $broken
            $run = Invoke-SyncPlan -Plan $plan -Database $db -Provider $a, $broken -WarningAction SilentlyContinue
            $run.Status | Should -Be 'PartiallyFailed'
            $run.Succeeded | Should -Be 3
            $run.Failed | Should -Be 3
            Get-StateAccount -Database $db -Provider FakeB | Should -BeNullOrEmpty

            $retry = New-SyncPlan -Student $students -Database $db -Provider $a, $b
            $retry.Items.Provider | Sort-Object -Unique | Should -Be 'FakeB'
        }

        It 'ontbrekende provider wordt Failed in de audit' {
            $plan = New-SyncPlan -Student $students[0] -Database $db -Provider $a, $b
            $run = Invoke-SyncPlan -Plan $plan -Database $db -Provider $a -WarningAction SilentlyContinue
            ($run.Audit | Where-Object provider -EQ 'FakeB').message | Should -Match 'niet geladen'
        }

        It 'zet uitgeschreven leerlingen op Left en schakelt accounts uit' {
            New-SyncPlan -Student $students -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            New-SyncPlan -Student $students[0] -Database $db -Provider $a | Invoke-SyncPlan -Database $db -Provider $a | Out-Null
            @(Get-StateStudent -Database $db -Status Left).InternalNumber | Should -Be @('1002', '1003')
            $a.Context.Accounts['1003'].Enabled | Should -BeFalse
            (Get-StateAccount -Database $db -InternalNumber 1003).Enabled | Should -BeFalse
        }

        It 'geeft EffectiveDate door aan de provider' {
            $p = New-AccountProvider -Name 'Dated' -Context @{ Dates = [Collections.Generic.List[object]]::new() } `
                -GetState { } -DisableAccount { } -MoveClass { } `
                -NewAccount { param($Context, $Student, $Username, $Password, $EffectiveDate) $Context.Dates.Add($EffectiveDate) }
            New-SyncPlan -Student $students[0] -Database $db -Provider $p -EffectiveDate '2027-09-01' -WarningAction SilentlyContinue |
                Invoke-SyncPlan -Database $db -Provider $p | Out-Null
            $p.Context.Dates[0] | Should -Be ([datetime]'2027-09-01')
        }

        It 'exporteert wachtwoorden eenmalig, nooit in state of audit' {
            $export = Join-Path $TestDrive "pw-$([guid]::NewGuid()).csv"
            $plan = New-SyncPlan -Student $students -Database $db -Provider $a, $b
            $run = Invoke-SyncPlan -Plan $plan -Database $db -Provider $a, $b -PasswordExportPath $export
            $rows = @(Import-Csv $export -Delimiter ';')
            $rows.Count | Should -Be 3
            $rows[0].PSObject.Properties.Name | Should -Be @('Klas', 'Naam', 'Voornaam', 'Internnummer', 'Gebruikersnaam', 'Startwachtwoord')
            $rows | ForEach-Object { "$($_.Klas) $($_.Naam) $($_.Voornaam)" } | Should -Be @('1AA Dubois Émile', '1AA Peeters Sara', '1AB Dubois Emile')
            [IO.File]::ReadAllBytes($export)[0..2] | Should -Be @(0xEF, 0xBB, 0xBF)   # BOM voor Excel
            $rows[0].Startwachtwoord.Length | Should -Be 12

            $dbText = [IO.File]::ReadAllText($db)
            foreach ($r in $rows) {
                $dbText.Contains($r.Startwachtwoord) | Should -BeFalse
                ($run.Audit.message -join ' ').Contains($r.Startwachtwoord) | Should -BeFalse
            }
            { Invoke-SyncPlan -Plan $plan -Database $db -Provider $a -PasswordExportPath $export } | Should -Throw '*bestaat al*'
        }

        It 'exporteert geen wachtwoord voor mislukte accounts' {
            $export = Join-Path $TestDrive "pw-$([guid]::NewGuid()).csv"
            $broken = New-FakeProvider -Name 'FakeA' -FailOn NewAccount
            New-SyncPlan -Student $students -Database $db -Provider $broken |
                Invoke-SyncPlan -Database $db -Provider $broken -PasswordExportPath $export -WarningAction SilentlyContinue | Out-Null
            Test-Path $export | Should -BeFalse
        }
    }

    Context 'Get-SyncReport' {
        It 'vat de laatste run samen per provider' {
            $broken = New-FakeProvider -Name 'FakeB' -FailOn NewAccount
            New-SyncPlan -Student $students -Database $db -Provider $a, $broken |
                Invoke-SyncPlan -Database $db -Provider $a, $broken -WarningAction SilentlyContinue | Out-Null
            $report = Get-SyncReport -Database $db
            $report.Provider | Should -Be @('FakeA', 'FakeB')
            ($report | Where-Object Provider -EQ 'FakeA').Succeeded | Should -Be 3
            $failed = $report | Where-Object Provider -EQ 'FakeB'
            $failed.Failed | Should -Be 3
            $failed.Errors[0] | Should -Match 'NewAccount 1001: NewAccount faalt'
        }
    }
}

Describe 'New-StudentPassword' {
    It 'begint nooit met een leesteken (Excel leest + en - als formule)' {
        InModuleScope Leerlingenbeheer {
            foreach ($n in 1..300) {
                $plain = ConvertFrom-SecureString (New-StudentPassword) -AsPlainText
                $plain[0] | Should -Match '[A-Za-z0-9]'
                $plain | Should -Match '[!?#%+-]'
                $plain.Length | Should -Be 12
            }
        }
    }

    It 'heeft de gevraagde lengte, elke tekenklasse en geen verwarrende tekens' {
        InModuleScope Leerlingenbeheer {
            1..20 | ForEach-Object {
                $plain = ConvertFrom-SecureString (New-StudentPassword -Length 10) -AsPlainText
                $plain.Length | Should -Be 10
                $plain | Should -MatchExactly '[A-Z]'
                $plain | Should -MatchExactly '[a-z]'
                $plain | Should -Match '[2-9]'
                $plain | Should -Match '[!?#%+-]'
                $plain | Should -Not -MatchExactly '[0O1lI]'
            }
        }
    }
}
