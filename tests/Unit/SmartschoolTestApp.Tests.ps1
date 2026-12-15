# Testapp: opslag, logboek, storingen en webpagina (zonder Pode).
BeforeAll {
    foreach ($module in 'MockHandlers', 'MockStore', 'MockPage') { Import-Module "$PSScriptRoot/../../mock/smartschool/$module.psm1" -Force }

    function Invoke-App([string]$Method, [hashtable]$Parameters = @{}, [string]$Code = 'test-code') {
        $Parameters.accesscode = $Code
        $fields = -join ($Parameters.GetEnumerator() | ForEach-Object { "<$($_.Key)>$([Security.SecurityElement]::Escape($_.Value))</$($_.Key)>" })
        $body = "<e:Envelope xmlns:e=`"http://schemas.xmlsoap.org/soap/envelope/`"><e:Body><$Method>$fields</$Method></e:Body></e:Envelope>"
        Invoke-MockRequest -State $state -Database $db -AccessCode 'test-code' -Body $body
    }
    function Get-Return($Response) { ([xml]$Response.Body).SelectSingleNode("//*[local-name()='return']").InnerText }
    function Add-AppUser([string]$Id, [string]$First = 'Anna') {
        Get-Return (Invoke-App saveUser @{ internnumber = $Id; username = "user$Id"; name = $First; surname = 'Peeters'; basisrol = '1'; passwd1 = 'Geheim123!' }) | Should -Be '0'
    }
}

Describe 'Smartschool-testapp' {
    BeforeEach {
        $db = Join-Path $TestDrive "app-$([guid]::NewGuid()).sqlite"
        $state = Initialize-MockStore -Database $db
    }

    Context 'Opslag' {
        It 'bewaart gebruikers, klas, historiek en nieuwe klassen na een herstart' {
            Add-AppUser 9001
            Invoke-App saveUserToClass @{ userIdentifier = 'user9001'; class = '1AA'; officialDate = '2026-09-01' } | Out-Null
            Invoke-App saveUserToClass @{ userIdentifier = '9001'; class = '2AB'; officialDate = '2027-09-01' } | Out-Null
            Invoke-App savePassword @{ userIdentifier = '9001'; password = 'Start1234!'; changePasswordAtNextLogin = '1' } | Out-Null
            Invoke-App unregisterStudent @{ userIdentifier = '9001'; officialDate = '2027-06-30' } | Out-Null
            Invoke-App saveClass @{ code = '7ZZ'; name = '7ZZ'; desc = ''; parent = 'Leerlingen' } | Out-Null

            $again = Initialize-MockStore -Database $db
            $user = $again.Users['9001']
            $user.Class | Should -Be '2AB'
            $user.Status | Should -Be 'unregistered'
            $user.UnregisteredAt | Should -Be '2027-06-30'
            $user.MustChangePassword | Should -BeTrue
            $user.ClassHistory.Count | Should -Be 2
            $user.ClassHistory[1].officialDate | Should -Be '2027-09-01'
            $again.Classes['7ZZ'].type | Should -Be 'K'
            $again.Classes.Count | Should -Be $state.Classes.Count
        }

        It 'een geweigerde wijziging komt niet in de database' {
            Add-AppUser 9001
            Get-Return (Invoke-App saveUserToClass @{ userIdentifier = '9001'; class = 'bestaatniet' }) | Should -Be '7'
            (Initialize-MockStore -Database $db).Users['9001'].Class | Should -Be ''
        }

        It '-Reset wist alles behalve de seed' {
            Add-AppUser 9001
            $fresh = Initialize-MockStore -Database $db -Reset
            $fresh.Users.Count | Should -Be 0
            $fresh.Classes.ContainsKey('1AA') | Should -BeTrue
            Get-MockCall -Database $db | Should -BeNullOrEmpty
        }

        It 'bevat alle klassen uit de voorbeeldconfig' {
            $progression = (Import-PowerShellDataFile "$PSScriptRoot/../../config/school.example.psd1").ClassProgression
            foreach ($class in $progression.Keys) { $state.Classes.ContainsKey($class) | Should -BeTrue -Because $class }
        }
    }

    Context 'Logboek' {
        It 'logt methode, doel en resultaat, nieuwste eerst' {
            Add-AppUser 9001
            Invoke-App getUserDetails @{ userIdentifier = '404' } | Out-Null
            Invoke-App delUser @{ userIdentifier = '9001' } | Out-Null
            $calls = @(Get-MockCall -Database $db)
            $calls.method | Should -Be @('delUser', 'getUserDetails', 'saveUser')
            $calls[0].result | Should -BeLike 'SOAP-fout*'
            $calls[1].result | Should -Be 'Fout 6: Gebruiker niet gevonden'
            $calls[2].result | Should -Be 'OK'
            $calls[2].target | Should -Be '9001'
        }

        It 'bewaart nergens een wachtwoord of accesscode' {
            Add-AppUser 9001
            Invoke-App getAllGroupsAndClasses @{} 'verkeerde-code' | Out-Null
            $content = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($db))
            $content | Should -Match 'user9001'
            $content | Should -Not -Match 'Geheim123|test-code|verkeerde-code'
        }

        It 'ongeldige XML wordt een SOAP-fout, geen crash' {
            (Invoke-MockRequest -State $state -Database $db -AccessCode 'test-code' -Body '').StatusCode | Should -Be 500
        }
    }

    Context 'Storingen' {
        It 'Error geeft HTTP 500 en wijzigt niets; None herstelt' {
            Set-MockFault -State $state -Mode Error
            (Invoke-App saveUser @{ internnumber = '1'; username = 'a'; name = 'A'; surname = 'B'; basisrol = '1' }).StatusCode | Should -Be 500
            $state.Users.Count | Should -Be 0
            Set-MockFault -State $state -Mode None
            Add-AppUser 1
        }

        It 'ErrorCode enkel voor de gekozen methode; codelijst blijft bereikbaar' {
            Set-MockFault -State $state -Mode ErrorCode -ErrorCode 9 -Method saveUserToClass
            Add-AppUser 1
            Get-Return (Invoke-App saveUserToClass @{ userIdentifier = '1'; class = '1AA' }) | Should -Be '9'
            Set-MockFault -State $state -Mode ErrorCode -ErrorCode 9
            Get-Return (Invoke-App returnJsonErrorCodes) | Should -Match 'Gebruikersnaam'
        }

        It 'Slow wacht en voert daarna gewoon uit' {
            Set-MockFault -State $state -Mode Slow -DelaySeconds 1
            (Measure-Command { Add-AppUser 1 }).TotalSeconds | Should -BeGreaterThan 0.9
        }

        It 'weigert een onbekende foutcode' {
            { Set-MockFault -State $state -Mode ErrorCode -ErrorCode 999 } | Should -Throw '*999*'
        }
    }

    Context 'Webpagina' {
        It 'werkt zonder leerlingen' {
            ConvertTo-MockPage -State $state | Should -Match 'Nog geen leerlingen'
        }

        It 'toont klassen, uitgeschreven leerlingen, storing en logboek' {
            Add-AppUser 9001; Add-AppUser 9002 'Bram'
            Invoke-App saveUserToClass @{ userIdentifier = '9001'; class = '1AA' } | Out-Null
            Invoke-App unregisterStudent @{ userIdentifier = '9002' } | Out-Null
            Set-MockFault -State $state -Mode Slow -DelaySeconds 4
            $page = ConvertTo-MockPage -State $state -Call @(Get-MockCall -Database $db)
            $page | Should -Match '<h3>1AA <span class="muted">\(1\)'
            $page | Should -Match '<strong>1</strong> uitgeschreven'
            $page | Should -Match '4 seconden later'
            $page | Should -Match 'unregisterStudent'
            $page | Should -Not -Match 'Geheim123'
        }

        It 'codeert HTML uit de gegevens' {
            Add-AppUser 9001 '<script>alert(1)</script>'
            $page = ConvertTo-MockPage -State $state -Call @(Get-MockCall -Database $db)
            $page | Should -Not -Match '<script>'
            $page | Should -Match '&lt;script&gt;'
        }
    }
}
