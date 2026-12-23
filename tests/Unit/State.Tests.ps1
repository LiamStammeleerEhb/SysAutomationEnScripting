BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
}

Describe 'State-database' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $student = New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1AA' -BirthDate '2013-09-03'
    }

    Context 'Initialize-StateDatabase' {
        It 'is idempotent en zet de schemaversie' {
            { Initialize-StateDatabase -Path $db } | Should -Not -Throw
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } {
                (Invoke-StateQuery -Database $db -Query 'PRAGMA user_version').user_version | Should -Be 5
            }
        }

        It 'werkt een database van versie 2 bij zonder verlies' {
            $old = Join-Path $TestDrive 'v2.sqlite'
            InModuleScope Leerlingenbeheer -Parameters @{ old = $old } {
                foreach ($file in '001-*.sql', '002-*.sql') {
                    $sql = Get-Content (Get-ChildItem (Join-Path (Split-Path (Get-Command Initialize-StateDatabase).ScriptBlock.File) 'Sql') -Filter $file).FullName -Raw
                    Invoke-StateQuery -Database $old -Query "$sql; PRAGMA user_version = $([int]$file.Substring(0, 3));" | Out-Null
                }
                Invoke-StateQuery -Database $old -Query @'
INSERT INTO students (internal_number, first_name, last_name, class_code, created_at, updated_at) VALUES ('1001', 'Sara', 'Peeters', '1AA', '2026-12-01T10:00:00.0000000Z', '2026-12-01T10:00:00.0000000Z');
INSERT INTO accounts VALUES ('1001', 'AD', 'sara.peeters', '1AA', 1, '2026-12-01T10:00:00.0000000Z');
INSERT INTO runs VALUES ('oud', 'Import', 0, 'Succeeded', '2026-12-01T10:00:00.0000000Z', '2026-12-01T10:01:00.0000000Z');
INSERT INTO audit (run_id, timestamp, provider, operation, target, status) VALUES ('oud', '2026-12-01T10:00:00.0000000Z', 'AD', 'NewAccount', '1001', 'Succeeded');
INSERT INTO promotions VALUES ('1001', '2026-2027', '0A', '1AA', 'Promoted', 'oud', '2026-12-01T10:00:00.0000000Z');
'@ | Out-Null
            }
            Initialize-StateDatabase -Path $old | Out-Null
            (Get-StateStudent -Database $old).FirstName | Should -Be 'Sara'
            # Eigen nummer overal in de plaats van het lijstnummer; dat blijft bekend, en de oude database blijft bestaan.
            $s = Get-StateStudent -Database $old
            $s.InternalNumber, $s.ListNumber | Should -Be @('L00001', '1001')
            (Get-StateAccount -Database $old).InternalNumber | Should -Be 'L00001'
            (Get-StateAccount -Database $old).ExternalId | Should -BeNullOrEmpty
            (Get-StatePromotion -Database $old).InternalNumber | Should -Be 'L00001'
            (Get-StudentHistory -Database $old -InternalNumber 'L00001').Operation | Should -Be 'NewAccount'
            Get-ChildItem "$old*" | Select-Object -ExpandProperty Name | Should -Contain 'v2.sqlite.v2.bak'
            InModuleScope Leerlingenbeheer -Parameters @{ old = $old } { (Invoke-StateQuery -Database "$old.v2.bak" -Query 'SELECT internal_number FROM students').internal_number } | Should -Be '1001'
            (Get-StateAccount -Database $old).Username | Should -Be 'sara.peeters'
            (Get-StatePromotion -Database $old).Status | Should -Be 'Promoted'
            $run = Get-StateRun -Database $old -IncludeAudit
            $run.Succeeded | Should -Be 1
            $run.Initiator | Should -BeNullOrEmpty
            Get-WebUser -Database $old | Should -BeNullOrEmpty
            $voor = Get-StateFingerprint -Database $old
            New-WebUser -Database $old -Username beheer -Role Beheerder | Out-Null
            Get-StateFingerprint -Database $old | Should -Be $voor
        }

        It 'maakt een ontbrekende map aan' {
            $path = Join-Path $TestDrive 'sub/dir/state.sqlite'
            Initialize-StateDatabase -Path $path | Out-Null
            Test-Path $path | Should -BeTrue
        }
    }

    Context 'Leerlingen' {
        It 'slaat op en leest terug als Student-object' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $student } { Set-StateStudent -Database $db -Student $s }
            $read = Get-StateStudent -Database $db -InternalNumber 1001
            $read.FirstName | Should -Be 'Émile'
            $read.BirthDate | Should -Be ([datetime]'2013-09-03')
            $read.Status | Should -Be 'Active'
            $read.PSTypeNames | Should -Contain 'Leerlingenbeheer.Student'
        }

        It 'upsert wijzigt bestaande rij en filtert op status' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $student } {
                Set-StateStudent -Database $db -Student $s
                $s.ClassCode = '2AA'
                Set-StateStudent -Database $db -Student $s -Status Left
            }
            @(Get-StateStudent -Database $db).Count | Should -Be 1
            (Get-StateStudent -Database $db -Status Left).ClassCode | Should -Be '2AA'
            Get-StateStudent -Database $db -Status Active | Should -BeNullOrEmpty
        }

        It 'schrijft niets bij -WhatIf' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $student } { Set-StateStudent -Database $db -Student $s -WhatIf }
            Get-StateStudent -Database $db | Should -BeNullOrEmpty
        }

        It 'aanvaardt leerling zonder geboortedatum' {
            $s2 = New-Student -InternalNumber 1002 -FirstName 'A' -LastName 'B' -ClassCode '1A'
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $s2 } { Set-StateStudent -Database $db -Student $s }
            (Get-StateStudent -Database $db -InternalNumber 1002).BirthDate | Should -BeNullOrEmpty
        }
    }

    Context 'Accounts' {
        BeforeEach {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $student } { Set-StateStudent -Database $db -Student $s }
        }

        It 'registreert per provider en werkt bij' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } {
                Set-StateAccount -Database $db -Provider AD -InternalNumber 1001 -Username 'emile.dubois' -ClassCode '1AA' -Enabled $true
                Set-StateAccount -Database $db -Provider Smartschool -InternalNumber 1001 -Username 'emile.dubois' -ClassCode '1AA' -Enabled $true
                Set-StateAccount -Database $db -Provider AD -InternalNumber 1001 -Username 'emile.dubois' -ClassCode '1AA' -Enabled $false
            }
            @(Get-StateAccount -Database $db).Count | Should -Be 2
            (Get-StateAccount -Database $db -Provider AD).Enabled | Should -BeFalse
        }

        It 'weigert account voor onbekende leerling (foreign key)' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } {
                { Set-StateAccount -Database $db -Provider AD -InternalNumber 9999 -Username 'x' -ClassCode '1A' -Enabled $true } | Should -Throw
            }
        }

        It 'weigert dubbele gebruikersnaam binnen één provider (case-insensitive)' {
            $s2 = New-Student -InternalNumber 1002 -FirstName 'A' -LastName 'B' -ClassCode '1A'
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $s2 } {
                Set-StateStudent -Database $db -Student $s
                Set-StateAccount -Database $db -Provider AD -InternalNumber 1001 -Username 'emile.dubois' -ClassCode '1AA' -Enabled $true
                { Set-StateAccount -Database $db -Provider AD -InternalNumber 1002 -Username 'Emile.Dubois' -ClassCode '1A' -Enabled $true } | Should -Throw
            }
        }
    }

    Context 'Runs en audit' {
        It 'leidt de eindstatus af uit de audit' {
            $p = New-FakeProvider -FailOn MoveClass
            $ok = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'a', $null -Target 1001
            $bad = Invoke-ProviderOperation $p MoveClass -ArgumentList '1001', '2AA' -Target 1001
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db; results = @($ok, $bad) } {
                $run = Start-StateRun -Database $db -Kind Import
                $results | Add-StateAuditEntry -Database $db -RunId $run
                Complete-StateRun -Database $db -RunId $run | Should -Be 'PartiallyFailed'
            }
            $report = Get-StateRun -Database $db -Last 1 -IncludeAudit
            $report.Succeeded | Should -Be 1
            $report.Failed | Should -Be 1
            $report.Audit[1].message | Should -Match 'faalt'
            $report.FinishedAt | Should -Not -BeNullOrEmpty
        }

        It 'markeert preview-runs en weigert dubbel afsluiten' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } {
                $run = Start-StateRun -Database $db -Kind JaarOvergang -Preview
                Complete-StateRun -Database $db -RunId $run | Should -Be 'Succeeded'
                { Complete-StateRun -Database $db -RunId $run } | Should -Throw '*al afgesloten*'
            }
            (Get-StateRun -Database $db).Preview | Should -BeTrue
        }
    }
}
