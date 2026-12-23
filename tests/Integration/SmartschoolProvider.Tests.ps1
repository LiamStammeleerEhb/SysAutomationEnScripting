# Smartschool-provider tegen de draaiende mock. Vereist: docker compose up -d smartschool-mock
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    $url = if ($env:SMARTSCHOOL_URL) { $env:SMARTSCHOOL_URL } else { 'http://smartschool-mock:8080/Webservices/V3' }
    $base = $url -replace '/Webservices/V3$', ''
    try { Invoke-WebRequest "$base/_mock/health" -TimeoutSec 3 | Out-Null }
    catch { throw "Mock niet bereikbaar op $base. Start eerst: docker compose up -d smartschool-mock" }

    $password = ConvertTo-SecureString 'Start1234!' -AsPlainText -Force
    function Get-MockUser([string]$Id) { (Invoke-RestMethod "$base/_mock/state").users.$Id }
}

Describe 'Smartschool-provider tegen mock' -Tag 'Mock' {
    BeforeEach {
        Invoke-WebRequest "$base/_mock/reset" -Method Post | Out-Null
        InModuleScope Leerlingenbeheer { $script:SmartschoolErrorCodes = @{} }
        $p = New-SmartschoolProvider -Settings @{ Enabled = $true; Url = $url }
        $student = New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1AA'
    }

    It 'levenscyclus: aanmaken, state, klaswissel, uitschrijven' {
        (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $password, '2026-09-01').Status | Should -Be 'Succeeded'
        $user = Get-MockUser 1001
        $user.MustChangePassword | Should -BeTrue
        $user.ClassHistory[0].officialDate | Should -Be '2026-09-01'

        $state = (Invoke-ProviderOperation $p GetState).Output
        $state.Username | Should -Be 'emile.dubois'
        $state.ExternalId | Should -Be 'emile.dubois'
        $state.ClassCode | Should -Be '1AA'
        $state.Enabled | Should -BeTrue

        (Invoke-ProviderOperation $p MoveClass -ArgumentList 'emile.dubois', '2AA', '2027-09-01').Status | Should -Be 'Succeeded'
        (Invoke-ProviderOperation $p DisableAccount -ArgumentList 'emile.dubois', '2027-06-30').Status | Should -Be 'Succeeded'

        $state = (Invoke-ProviderOperation $p GetState).Output
        $state.ClassCode | Should -Be '2AA'
        $state.Enabled | Should -BeFalse
    }

    It 'NewAccount is idempotent (tweede keer = update)' {
        Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $null | Out-Null
        (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $null).Status | Should -Be 'Succeeded'
        @((Invoke-ProviderOperation $p GetState).Output).Count | Should -Be 1
    }

    It 'heractiveert een leerling na <_>' -ForEach 'Unregister', 'Inactive' {
        $provider = New-SmartschoolProvider -Settings @{ Enabled = $true; Url = $url; DisableMethod = $_ }
        Invoke-ProviderOperation $provider NewAccount -ArgumentList $student, 'emile.dubois', $null | Out-Null
        Invoke-ProviderOperation $provider DisableAccount -ArgumentList 'emile.dubois' | Out-Null
        (Invoke-ProviderOperation $provider GetState).Output.Enabled | Should -BeFalse

        $student.ClassCode = '2AA'
        (Invoke-ProviderOperation $provider NewAccount -ArgumentList $student, 'emile.dubois', $password).Status | Should -Be 'Succeeded'
        $row = (Invoke-ProviderOperation $provider GetState).Output
        $row.Enabled | Should -BeTrue
        $row.ClassCode | Should -Be '2AA'
    }

    It 'dubbele gebruikersnaam en onbekende klas worden Failed met Smartschool-melding' {
        Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $null | Out-Null
        $other = New-Student -InternalNumber 1002 -FirstName 'E' -LastName 'D' -ClassCode '1AB'
        $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $other, 'emile.dubois', $null
        $r.Status | Should -Be 'Failed'
        $r.Error | Should -Match 'al in gebruik'

        # Zelfde intern nummer, andere naam: saveUser zou het account van iemand anders overschrijven.
        $r = Invoke-ProviderOperation $p NewAccount -ArgumentList (New-Student -InternalNumber 1001 -FirstName 'X' -LastName 'Y' -ClassCode '1AA'), 'x.y', $null
        $r.Error | Should -Match "'1001' is al in gebruik door 'emile.dubois'"
        (Get-MockUser 1001).FirstName | Should -Be 'Émile'

        $r = Invoke-ProviderOperation $p MoveClass -ArgumentList 'emile.dubois', '9ZZ'
        $r.Status | Should -Be 'Failed'
        $r.Error | Should -Match 'niet gevonden'
    }

    It 'DisableMethod Inactive zet status zonder uitschrijving' {
        $inactive = New-SmartschoolProvider -Settings @{ Enabled = $true; Url = $url; DisableMethod = 'Inactive' }
        Invoke-ProviderOperation $inactive NewAccount -ArgumentList $student, 'e.d', $null | Out-Null
        Invoke-ProviderOperation $inactive DisableAccount -ArgumentList 'e.d' | Out-Null
        (Get-MockUser 1001).Status | Should -Be 'inactive'
    }
}
