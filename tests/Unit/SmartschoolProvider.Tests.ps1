BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    $settings = @{ Enabled = $true; Url = 'http://mock/Webservices/V3'; AccessCode = 'x' }
    $student = New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1AA' -BirthDate '2013-09-03'
}

Describe 'New-SmartschoolProvider' {
    Context 'Configuratie' {
        It 'vereist Url' {
            { New-SmartschoolProvider -Settings @{ AccessCode = 'x' } } | Should -Throw '*Url*'
        }

        It 'neemt AccessCode uit de omgeving als de config er geen heeft' {
            $env:SMARTSCHOOL_ACCESSCODE = 'uit-env'
            try { (New-SmartschoolProvider -Settings @{ Url = 'http://x' }).Context.AccessCode | Should -Be 'uit-env' }
            finally { Remove-Item Env:SMARTSCHOOL_ACCESSCODE }
        }

        It 'weigert zonder AccessCode' {
            Remove-Item Env:SMARTSCHOOL_ACCESSCODE -ErrorAction Ignore
            { New-SmartschoolProvider -Settings @{ Url = 'http://x' } } | Should -Throw '*AccessCode*'
        }

        It 'weigert ongeldige DisableMethod' {
            { New-SmartschoolProvider -Settings ($settings + @{ DisableMethod = 'Delete' }) } | Should -Throw '*DisableMethod*'
        }

        It 'heeft standaardwaarden' {
            $c = (New-SmartschoolProvider -Settings $settings).Context
            $c.RootGroup | Should -Be 'Leerlingen'
            $c.BaseRole | Should -Be '1'
            $c.DisableMethod | Should -Be 'Unregister'
            $c.ForcePasswordChange | Should -BeTrue
        }
    }

    Context 'Operaties' {
        BeforeEach {
            Mock -ModuleName Leerlingenbeheer Invoke-SmartschoolCall { '0' }
            Mock -ModuleName Leerlingenbeheer Get-SmartschoolStudent { }
            $p = New-SmartschoolProvider -Settings $settings
        }

        It 'GetState filtert op basisrol en mapt velden' {
            Mock -ModuleName Leerlingenbeheer Invoke-SmartschoolCall {
                '[{"internnummer":"1001","gebruikersnaam":"e.d","basisrol":"1","status":"active","klas":"1AA"},' +
                '{"internnummer":"T1","gebruikersnaam":"leerkracht","basisrol":"3","status":"active","klas":""},' +
                '{"internnummer":"1002","gebruikersnaam":"x.y","basisrol":"1","status":"unregistered","klas":"2AB"}]'
            } -ParameterFilter { $Method -eq 'getAllAccountsExtended' }
            $state = (Invoke-ProviderOperation $p GetState).Output
            $state.Count | Should -Be 2
            $state[0].ClassCode | Should -Be '1AA'
            $state[0].Enabled | Should -BeTrue
            $state[1].Enabled | Should -BeFalse
            Should -Invoke -ModuleName Leerlingenbeheer Invoke-SmartschoolCall -ParameterFilter {
                $Parameters.code -eq 'Leerlingen' -and $Parameters.recursive -eq '1'
            }
        }

        It 'NewAccount: saveUser in API-volgorde, klas met datum, wachtwoord met wissel' {
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', (ConvertTo-SecureString 'Start1234!' -AsPlainText -Force), '2026-09-01'
            $r.Status | Should -Be 'Succeeded'
            $r.Output.Username | Should -Be 'emile.dubois'
            Should -Invoke -ModuleName Leerlingenbeheer Invoke-SmartschoolCall -Times 1 -ParameterFilter {
                $Method -eq 'saveUser' -and
                @($Parameters.Keys)[0] -eq 'internnumber' -and @($Parameters.Keys)[-1] -eq 'untis' -and
                $Parameters.name -eq 'Émile' -and $Parameters.surname -eq 'Dubois' -and
                $Parameters.birthday -eq '2013-09-03' -and $Parameters.passwd1 -eq 'Start1234!'
            }
            Should -Invoke -ModuleName Leerlingenbeheer Invoke-SmartschoolCall -Times 1 -ParameterFilter {
                $Method -eq 'saveUserToClass' -and $Parameters.class -eq '1AA' -and $Parameters.officialDate -eq '2026-09-01'
            }
            Should -Invoke -ModuleName Leerlingenbeheer Invoke-SmartschoolCall -Times 1 -ParameterFilter {
                $Method -eq 'savePassword' -and $Parameters.changePasswordAtNextLogin -eq 1
            }
        }

        It 'NewAccount zonder wachtwoord roept savePassword niet aan' {
            Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'e.d', $null | Out-Null
            Should -Invoke -ModuleName Leerlingenbeheer Invoke-SmartschoolCall -Times 0 -ParameterFilter { $Method -eq 'savePassword' }
        }

        It 'NewAccount zet het account als laatste stap op actief (heractivatie)' {
            $script:methods = [Collections.Generic.List[string]]::new()
            Mock -ModuleName Leerlingenbeheer Invoke-SmartschoolCall { $script:methods.Add("$Method $($Parameters['accountStatus'])".Trim()); '0' }
            $pw = ConvertTo-SecureString 'Start1234!' -AsPlainText -Force
            (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'e.d', $pw).Status | Should -Be 'Succeeded'
            $script:methods | Should -Be @('saveUser', 'savePassword', 'saveUserToClass', 'setAccountStatus active')
        }

        It 'DisableAccount: standaard unregisterStudent, of setAccountStatus bij Inactive' {
            Invoke-ProviderOperation $p DisableAccount -ArgumentList '1001', '2027-06-30' | Out-Null
            Should -Invoke -ModuleName Leerlingenbeheer Invoke-SmartschoolCall -Times 1 -ParameterFilter {
                $Method -eq 'unregisterStudent' -and $Parameters.officialDate -eq '2027-06-30'
            }
            $inactive = New-SmartschoolProvider -Settings ($settings + @{ DisableMethod = 'Inactive' })
            Invoke-ProviderOperation $inactive DisableAccount -ArgumentList '1001' | Out-Null
            Should -Invoke -ModuleName Leerlingenbeheer Invoke-SmartschoolCall -Times 1 -ParameterFilter {
                $Method -eq 'setAccountStatus' -and $Parameters.accountStatus -eq 'inactive'
            }
        }

        It 'MoveClass gebruikt vandaag als er geen datum is' {
            Invoke-ProviderOperation $p MoveClass -ArgumentList '1001', '2AA' | Out-Null
            $today = (Get-Date).ToString('yyyy-MM-dd')
            Should -Invoke -ModuleName Leerlingenbeheer Invoke-SmartschoolCall -Times 1 -ParameterFilter {
                $Method -eq 'saveUserToClass' -and $Parameters.class -eq '2AA' -and $Parameters.officialDate -eq $today
            }
        }

        It 'fout van Smartschool wordt Failed-resultaat' {
            Mock -ModuleName Leerlingenbeheer Invoke-SmartschoolCall { throw 'Smartschool saveUser: fout 9 - bezet.' }
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'e.d', $null
            $r.Status | Should -Be 'Failed'
            $r.Error | Should -Match 'fout 9'
        }
    }
}
