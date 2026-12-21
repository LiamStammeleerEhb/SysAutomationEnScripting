# Gebruikers van de webinterface: hash, blokkering, laatste beheerder, en het script New-WebUser.ps1.
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    function ConvertTo-Secret([string]$Text) { $s = [securestring]::new(); foreach ($c in $Text.ToCharArray()) { $s.AppendChar($c) }; $s }
    function ConvertFrom-Secret([securestring]$Secret) { [Net.NetworkCredential]::new('', $Secret).Password }
    function Invoke-Sql([string]$Query) { InModuleScope Leerlingenbeheer -Parameters @{ db = $db; q = $Query } { Invoke-StateQuery -Database $db -Query $q } }
    $good = ConvertTo-Secret 'Juist-paard-batterij'
    $bad = ConvertTo-Secret 'Fout-paard-batterij'
}

Describe 'Wachtwoordhash' {
    It 'PBKDF2-SHA256 met minstens 600.000 iteraties en een eigen salt per keer' {
        InModuleScope Leerlingenbeheer -Parameters @{ good = $good; bad = $bad } {
            $a, $b = 1..2 | ForEach-Object { ConvertTo-PasswordHash -Password $good }
            $a | Should -Not -Be $b
            $algorithm, $iterations, $salt, $digest = $a.Split('$')
            $algorithm | Should -Be 'pbkdf2-sha256'
            [int]$iterations | Should -BeGreaterOrEqual 600000
            [Convert]::FromBase64String($salt).Length | Should -Be 16
            [Convert]::FromBase64String($digest).Length | Should -Be 32
            Test-PasswordHash -Password $good -Hash $a | Should -BeTrue
            Test-PasswordHash -Password $good -Hash $b | Should -BeTrue
            Test-PasswordHash -Password $bad -Hash $a | Should -BeFalse
            Test-PasswordHash -Password ([securestring]::new()) -Hash $a | Should -BeFalse
            { Test-PasswordHash -Password $good -Hash 'tekst' } | Should -Throw '*Onbekend formaat*'
        }
    }

    It 'rekent zoals de standaard (bekende PBKDF2-SHA256-testvector)' {
        InModuleScope Leerlingenbeheer -Parameters @{ secret = ConvertTo-Secret 'password' } {
            [Convert]::ToHexString((Get-PasswordDigest -Password $secret -Salt ([Text.Encoding]::UTF8.GetBytes('salt')) -Iterations 4096)) |
                Should -Be 'C5E478D59288C841AA530DB6845C4C8D962893A001CE4E11A4963873AA98134A'
        }
    }
}

Describe 'Webgebruikers' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $user = New-WebUser -Database $db -Username 'An.Peeters' -Role Beheerder -Password $good
    }

    It 'gebruikersnaam is uniek zonder op hoofdletters te letten en heeft geldige tekens' {
        { New-WebUser -Database $db -Username 'an.peeters' -Role Medewerker } | Should -Throw '*bestaat al*'
        foreach ($name in '', 'a', 'met spatie', "an`n", 'é.peeters', '<b>x</b>') { { New-WebUser -Database $db -Username "x$name;" -Role Medewerker } | Should -Throw '*2 tot 64*' }
        (Get-WebUser -Database $db -Username 'AN.PEETERS').Id | Should -Be $user.Id
        @(Get-WebUser -Database $db).Count | Should -Be 1
    }

    It 'weigert een wachtwoord onder de 12 tekens' {
        { New-WebUser -Database $db -Username kort -Role Medewerker -Password (ConvertTo-Secret '12345678901') } | Should -Throw '*12 tekens*'
        { Set-WebUserPassword -Database $db -Id $user.Id -Password (ConvertTo-Secret '12345678901') } | Should -Throw '*12 tekens*'
        Get-WebUser -Database $db -Username kort | Should -BeNullOrEmpty
    }

    It 'schrijft niets bij -WhatIf' {
        New-WebUser -Database $db -Username nieuw -Role Medewerker -WhatIf
        Set-WebUserPassword -Database $db -Id $user.Id -WhatIf
        Get-WebUser -Database $db -Username nieuw | Should -BeNullOrEmpty
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $good | Should -Not -BeNullOrEmpty
    }

    It 'aanmelden: juist wachtwoord geeft de gebruiker, al de rest niets' {
        (Confirm-WebUserLogin -Database $db -Username ' an.PEETERS ' -Password $good).Id | Should -Be $user.Id
        (Get-WebUser -Database $db).LastLoginAt | Should -Not -BeNullOrEmpty
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $bad | Should -BeNullOrEmpty
        Confirm-WebUserLogin -Database $db -Username onbekend -Password $good | Should -BeNullOrEmpty
        Confirm-WebUserLogin -Database $db -Username '' -Password $good | Should -BeNullOrEmpty
        New-WebUser -Database $db -Username tweede -Role Beheerder | Out-Null
        Set-WebUser -Database $db -Id $user.Id -Active $false
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $good | Should -BeNullOrEmpty
    }

    It 'doet hetzelfde rekenwerk voor een onbekende, een foute en een geblokkeerde gebruiker' {
        Mock Get-PasswordDigest -ModuleName Leerlingenbeheer { , [byte[]]::new(32) }
        Confirm-WebUserLogin -Database $db -Username onbekend -Password $bad
        Should -Invoke Get-PasswordDigest -ModuleName Leerlingenbeheer -Times 1 -Exactly -ParameterFilter { $Iterations -eq 600000 }
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $bad
        Should -Invoke Get-PasswordDigest -ModuleName Leerlingenbeheer -Times 2 -Exactly -ParameterFilter { $Iterations -eq 600000 }
        Invoke-Sql "UPDATE web_users SET failed_attempts = 5, locked_until = '2999-01-01T00:00:00.0000000Z'"
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $bad
        Should -Invoke Get-PasswordDigest -ModuleName Leerlingenbeheer -Times 3 -Exactly -ParameterFilter { $Iterations -eq 600000 }
    }

    It 'blokkeert na 5 pogingen 15 minuten, ook voor het juiste wachtwoord' {
        foreach ($i in 1..4) { Confirm-WebUserLogin -Database $db -Username an.peeters -Password $bad }
        (Get-WebUser -Database $db).Locked | Should -BeFalse
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $bad
        $locked = Get-WebUser -Database $db
        $locked.Locked | Should -BeTrue
        ($locked.LockedUntil - [datetime]::UtcNow).TotalMinutes | Should -BeGreaterThan 14
        ($locked.LockedUntil - [datetime]::UtcNow).TotalMinutes | Should -BeLessOrEqual 15
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $good | Should -BeNullOrEmpty
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $bad
        (Get-WebUser -Database $db).LockedUntil | Should -Be $locked.LockedUntil

        # Verlopen: de teller begint opnieuw.
        Invoke-Sql "UPDATE web_users SET locked_until = '2020-01-01T00:00:00.0000000Z'"
        (Get-WebUser -Database $db).Locked | Should -BeFalse
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $bad
        (Get-WebUser -Database $db).FailedAttempts | Should -Be 1
        (Get-WebUser -Database $db).Locked | Should -BeFalse
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $good | Should -Not -BeNullOrEmpty
        (Get-WebUser -Database $db).FailedAttempts | Should -Be 0
    }

    It 'ontgrendelen en een nieuw wachtwoord heffen de blokkering op' {
        $lock = "UPDATE web_users SET failed_attempts = 5, locked_until = '2999-01-01T00:00:00.0000000Z'"
        Invoke-Sql $lock
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $good | Should -BeNullOrEmpty
        Unlock-WebUser -Database $db -Id $user.Id
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $good | Should -Not -BeNullOrEmpty
        Invoke-Sql $lock
        $reset = Set-WebUserPassword -Database $db -Id $user.Id
        $reset.MustChangePassword | Should -BeTrue
        $reset.SessionVersion | Should -BeGreaterThan $user.SessionVersion
        $reset.TemporaryPassword.Length | Should -BeGreaterOrEqual 12
        Confirm-WebUserLogin -Database $db -Username an.peeters -Password $good | Should -BeNullOrEmpty
        (Confirm-WebUserLogin -Database $db -Username an.peeters -Password $reset.TemporaryPassword).MustChangePassword | Should -BeTrue
        { Unlock-WebUser -Database $db -Id 99 } | Should -Throw '*bestaat niet*'
        { Set-WebUserPassword -Database $db -Id 99 } | Should -Throw '*bestaat niet*'
    }

    It 'de laatste actieve beheerder blijft beheerder en actief' {
        New-WebUser -Database $db -Username medewerker -Role Medewerker | Out-Null
        { Set-WebUser -Database $db -Id $user.Id -Active $false } | Should -Throw '*laatste actieve beheerder*'
        { Set-WebUser -Database $db -Id $user.Id -Role Medewerker } | Should -Throw '*laatste actieve beheerder*'
        $second = New-WebUser -Database $db -Username tweede -Role Beheerder
        Set-WebUser -Database $db -Id $second.Id -Active $false
        # Een inactieve beheerder telt niet mee.
        { Set-WebUser -Database $db -Id $user.Id -Role Medewerker } | Should -Throw '*laatste actieve beheerder*'
        Set-WebUser -Database $db -Id $second.Id -Active $true
        Set-WebUser -Database $db -Id $user.Id -Role Medewerker
        (Get-WebUser -Database $db -Id $user.Id).Role | Should -Be 'Medewerker'
        { Set-WebUser -Database $db -Id $second.Id -Active $false } | Should -Throw '*laatste actieve beheerder*'
        { Set-WebUser -Database $db -Id 99 -Active $false } | Should -Throw '*bestaat niet*'
    }

    It 'naam wijzigen: ingekort, leeg = gebruikersnaam, zonder parameter ongewijzigd; gebruikersnaam blijft' {
        $other = New-WebUser -Database $db -Username Bo.Janssens -DisplayName 'Bo' -Role Medewerker
        Set-WebUser -Database $db -Id $other.Id -DisplayName '  Bo Janssens  '
        (Get-WebUser -Database $db -Id $other.Id).DisplayName | Should -Be 'Bo Janssens'
        Set-WebUser -Database $db -Id $other.Id -Role Beheerder
        (Get-WebUser -Database $db -Id $other.Id).DisplayName | Should -Be 'Bo Janssens'
        Set-WebUser -Database $db -Id $other.Id -DisplayName ''
        $after = Get-WebUser -Database $db -Id $other.Id
        $after.DisplayName | Should -Be 'Bo.Janssens'
        $after.Username | Should -Be 'Bo.Janssens'
        $after.SessionVersion | Should -Be $other.SessionVersion -Because 'een andere naam meldt niemand af'
        { Set-WebUser -Database $db -Id $other.Id -DisplayName ('x' * 101) } | Should -Throw '*100 tekens*'
        Set-WebUser -Database $db -Id $other.Id -DisplayName 'Iets' -WhatIf
        (Get-WebUser -Database $db -Id $other.Id).DisplayName | Should -Be 'Bo.Janssens'
    }

    It 'verwijderen: enkel niet actief en zonder runs (ook niet met andere hoofdletters)' {
        $other = New-WebUser -Database $db -Username weg -Role Medewerker
        { Remove-WebUser -Database $db -Id $other.Id -Confirm:$false } | Should -Throw '*eerst*'
        Set-WebUser -Database $db -Id $other.Id -Active $false
        Remove-WebUser -Database $db -Id $other.Id -WhatIf
        Get-WebUser -Database $db -Id $other.Id | Should -Not -BeNullOrEmpty
        Remove-WebUser -Database $db -Id $other.Id -Confirm:$false
        Get-WebUser -Database $db -Id $other.Id | Should -BeNullOrEmpty
        { Remove-WebUser -Database $db -Id $other.Id -Confirm:$false } | Should -Throw '*bestaat niet*'

        $busy = New-WebUser -Database $db -Username Bezig -Role Medewerker
        (Get-WebUser -Database $db -Id $busy.Id).HasRuns | Should -BeFalse
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Start-StateRun -Database $db -Kind Import -Initiator 'bezig' | Out-Null }
        (Get-WebUser -Database $db -Id $busy.Id).HasRuns | Should -BeTrue
        Set-WebUser -Database $db -Id $busy.Id -Active $false
        { Remove-WebUser -Database $db -Id $busy.Id -Confirm:$false } | Should -Throw '*startte runs*'
        Get-WebUser -Database $db -Id $busy.Id | Should -Not -BeNullOrEmpty
    }

    It 'wijzigen van gebruikers verandert de vingerafdruk van de state niet' {
        $voor = Get-StateFingerprint -Database $db
        $other = New-WebUser -Database $db -Username tweede -Role Beheerder
        Set-WebUser -Database $db -Id $other.Id -Role Medewerker
        Set-WebUserPassword -Database $db -Id $other.Id | Out-Null
        Get-StateFingerprint -Database $db | Should -Be $voor
    }

    It 'toont nergens een wachtwoord of hash' {
        $new = New-WebUser -Database $db -Username nieuw -Role Medewerker
        $hashes = (Invoke-Sql 'SELECT password_hash FROM web_users').password_hash
        $errors = foreach ($action in { New-WebUser -Database $db -Username nieuw -Role Medewerker -Password $good }, { Set-WebUserPassword -Database $db -Id 99 -Password $good }) {
            try { & $action } catch { $_ | Format-List * -Force | Out-String }
        }
        $text = (Get-WebUser -Database $db | Format-List * | Out-String) + ($new | Format-List * | Out-String) + ($new | ConvertTo-Json) + ($errors -join '')
        foreach ($secret in @($hashes) + 'Juist-paard-batterij' + (ConvertFrom-Secret $new.TemporaryPassword)) { $text | Should -Not -Match ([regex]::Escape($secret)) }
        (Get-WebUser -Database $db)[0].PSObject.Properties.Name | Should -Not -Contain 'TemporaryPassword'
    }
}

Describe 'New-WebUser.ps1' {
    BeforeEach {
        $script:DatabasePath = Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite"
        $script:Answers = @{ 'Wachtwoord (minstens 12 tekens)' = $good; 'Herhaal het wachtwoord' = $good; 'Nieuw wachtwoord instellen en ontgrendelen? (j/n)' = 'j' }
        $answers = $script:Answers
        Mock Read-Host { $answers["$Prompt"] }
        function Invoke-UserScript([hashtable]$Extra = @{}) {
            $script:HostOutput = & "$PSScriptRoot/../../scripts/New-WebUser.ps1" -Username beheer -DatabasePath $script:DatabasePath @Extra 6>&1 | Out-String
            $LASTEXITCODE
        }
    }

    It 'maakt een beheerder met een eigen wachtwoord en vraagt dat verborgen' {
        Invoke-UserScript | Should -Be 0
        Should -Invoke Read-Host -Times 2 -Exactly -ParameterFilter { $AsSecureString }
        $user = Get-WebUser -Database $script:DatabasePath
        $user.Role | Should -Be 'Beheerder'
        $user.MustChangePassword | Should -BeFalse
        Confirm-WebUserLogin -Database $script:DatabasePath -Username beheer -Password $good | Should -Not -BeNullOrEmpty
        $script:HostOutput | Should -Not -Match 'Juist-paard'
    }

    It 'zet een geblokkeerde beheerder terug, enkel na bevestiging' {
        Invoke-UserScript | Out-Null
        foreach ($i in 1..5) { Confirm-WebUserLogin -Database $script:DatabasePath -Username beheer -Password $bad }
        $script:Answers['Nieuw wachtwoord instellen en ontgrendelen? (j/n)'] = 'n'
        Invoke-UserScript | Should -Be 0
        (Get-WebUser -Database $script:DatabasePath).Locked | Should -BeTrue
        $script:Answers['Nieuw wachtwoord instellen en ontgrendelen? (j/n)'] = 'j'
        Invoke-UserScript | Should -Be 0
        Confirm-WebUserLogin -Database $script:DatabasePath -Username beheer -Password $good | Should -Not -BeNullOrEmpty
    }

    It 'weigert twee verschillende of te korte wachtwoorden' {
        $script:Answers['Herhaal het wachtwoord'] = $bad
        Invoke-UserScript | Should -Be 1
        $script:HostOutput | Should -Match 'niet gelijk'
        $script:Answers['Herhaal het wachtwoord'] = $script:Answers['Wachtwoord (minstens 12 tekens)'] = ConvertTo-Secret 'kort'
        Invoke-UserScript | Should -Be 1
        Get-WebUser -Database $script:DatabasePath | Should -BeNullOrEmpty
    }
}
