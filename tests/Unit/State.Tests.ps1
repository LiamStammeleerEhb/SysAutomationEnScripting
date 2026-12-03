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
                (Invoke-StateQuery -Database $db -Query 'PRAGMA user_version').user_version | Should -Be 1
            }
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
