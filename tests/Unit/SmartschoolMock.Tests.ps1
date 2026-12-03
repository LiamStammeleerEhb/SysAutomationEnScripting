BeforeAll {
    Import-Module "$PSScriptRoot/../../mock/smartschool/MockHandlers.psm1" -Force
    $code = 'test-code'

    function Invoke-Mock([string]$Method, [hashtable]$Parameters = @{}) {
        $Parameters.accesscode = $code
        Invoke-MockMethod -State $state -AccessCode $code -Method $Method -Parameters $Parameters
    }
    function Add-MockUser([string]$Id, [string]$Username = "user$Id") {
        Invoke-Mock saveUser @{ internnumber = $Id; username = $Username; name = 'A'; surname = 'B'; basisrol = '1' }
    }
}

Describe 'Smartschool-mock: methodes' {
    BeforeEach { $state = New-MockState }

    It 'weigert verkeerde accesscode, behalve returnJsonErrorCodes' {
        Invoke-MockMethod -State $state -AccessCode $code -Method getAllGroupsAndClasses -Parameters @{ accesscode = 'fout' } | Should -Be '3'
        Invoke-MockMethod -State $state -AccessCode $code -Method returnJsonErrorCodes | ConvertFrom-Json -AsHashtable |
            ForEach-Object { $_['3'] } | Should -Be 'Ongeldige accesscode'
    }

    It 'saveUser maakt aan en werkt bij op internnummer' {
        Add-MockUser 1 | Should -Be '0'
        Add-MockUser 1 'nieuw' | Should -Be '0'
        (Invoke-Mock getUserDetails @{ userIdentifier = '1' } | ConvertFrom-Json).gebruikersnaam | Should -Be 'nieuw'
        $state.Users.Count | Should -Be 1
    }

    It 'saveUser: verplichte velden, dubbele gebruikersnaam, wachtwoordbeleid' {
        Invoke-Mock saveUser @{ internnumber = '1'; username = 'x' } | Should -Be '10'
        Add-MockUser 1 'dubbel' | Should -Be '0'
        Add-MockUser 2 'dubbel' | Should -Be '9'
        Invoke-Mock saveUser @{ internnumber = '3'; username = 'c'; name = 'A'; surname = 'B'; basisrol = '1'; passwd1 = 'kort' } | Should -Be '11'
    }

    It 'bewaart nooit het wachtwoord' {
        Invoke-Mock saveUser @{ internnumber = '1'; username = 'a'; name = 'A'; surname = 'B'; basisrol = '1'; passwd1 = 'Geheim123!' } | Out-Null
        ($state | ConvertTo-Json -Depth 6) | Should -Not -Match 'Geheim123'
        $state.Users['1'].HasPassword | Should -BeTrue
    }

    It 'getUserDetails op gebruikersnaam (case-insensitive) en onbekend = 6' {
        Add-MockUser 1 'emile.dubois' | Out-Null
        (Invoke-Mock getUserDetails @{ userIdentifier = 'Emile.Dubois' } | ConvertFrom-Json).internnummer | Should -Be '1'
        Invoke-Mock getUserDetails @{ userIdentifier = '999' } | Should -Be '6'
    }

    It 'saveUserToClass: enkel bestaande klassen (type K), houdt historiek bij' {
        Add-MockUser 1 | Out-Null
        Invoke-Mock saveUserToClass @{ userIdentifier = '1'; class = '1A' } | Should -Be '7'     # groep
        Invoke-Mock saveUserToClass @{ userIdentifier = '1'; class = '9ZZ' } | Should -Be '7'
        Invoke-Mock saveUserToClass @{ userIdentifier = '1'; class = '1AA'; officialDate = '2026-09-01' } | Should -Be '0'
        Invoke-Mock saveUserToClass @{ userIdentifier = '1'; class = '2AA'; officialDate = '2027-09-01' } | Should -Be '0'
        $state.Users['1'].Class | Should -Be '2AA'
        $state.Users['1'].ClassHistory.Count | Should -Be 2
    }

    It 'getAllAccountsExtended: recursief vs. enkel de code zelf' {
        Add-MockUser 1 | Out-Null; Add-MockUser 2 | Out-Null
        Invoke-Mock saveUserToClass @{ userIdentifier = '1'; class = '1AA' } | Out-Null
        Invoke-Mock saveUserToClass @{ userIdentifier = '2'; class = '2AB' } | Out-Null
        @(Invoke-Mock getAllAccountsExtended @{ code = 'Leerlingen'; recursive = '1' } | ConvertFrom-Json).Count | Should -Be 2
        @(Invoke-Mock getAllAccountsExtended @{ code = '1A'; recursive = '1' } | ConvertFrom-Json).internnummer | Should -Be '1'
        Invoke-Mock getAllAccountsExtended @{ code = '1A'; recursive = '0' } | Should -Be '[]'
        Invoke-Mock getAllAccountsExtended @{ code = 'X'; recursive = '1' } | Should -Be '7'
    }

    It 'savePassword zet wissel bij volgende aanmelding' {
        Add-MockUser 1 | Out-Null
        Invoke-Mock savePassword @{ userIdentifier = '1'; password = 'Start1234!'; accountType = 0; changePasswordAtNextLogin = 1 } | Should -Be '0'
        $state.Users['1'].MustChangePassword | Should -BeTrue
        Invoke-Mock savePassword @{ userIdentifier = '1'; password = 'kort' } | Should -Be '11'
    }

    It 'unregisterStudent en setAccountStatus' {
        Add-MockUser 1 | Out-Null
        Invoke-Mock setAccountStatus @{ userIdentifier = '1'; accountStatus = 'inactief' } | Should -Be '0'
        $state.Users['1'].Status | Should -Be 'inactive'
        Invoke-Mock setAccountStatus @{ userIdentifier = '1'; accountStatus = 'weg' } | Should -Be '12'
        Invoke-Mock unregisterStudent @{ userIdentifier = '1'; officialDate = '2027-06-30' } | Should -Be '0'
        $state.Users['1'].Status | Should -Be 'unregistered'
        $state.Users['1'].UnregisteredAt | Should -Be '2027-06-30'
    }

    It 'saveClass: nieuwe klas onder bestaande ouder' {
        Invoke-Mock saveClass @{ name = '3AA'; desc = ''; code = '3AA'; parent = 'Nope' } | Should -Be '7'
        Invoke-Mock saveClass @{ name = '3AA'; desc = ''; code = '3AA'; parent = 'Leerlingen' } | Should -Be '0'
        $state.Classes['3AA'].type | Should -Be 'K'
    }

    It 'onbekende methode gooit (wordt SOAP-fault)' {
        { Invoke-Mock delUser @{ userIdentifier = '1' } } | Should -Throw '*niet geïmplementeerd*'
    }
}

Describe 'Smartschool-mock: SOAP' {
    It 'parseert een envelope van de client' {
        Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
        $envelope = InModuleScope Leerlingenbeheer {
            New-SmartschoolSoapEnvelope -Method getUserDetails -Namespace 'urn:x' -Parameters ([ordered]@{ accesscode = 'a&b'; userIdentifier = '1' })
        }
        $request = ConvertFrom-MockSoapRequest -Body $envelope
        $request.Method | Should -Be 'getUserDetails'
        $request.Parameters.accesscode | Should -Be 'a&b'
    }

    It 'antwoord en fault zijn geldige XML met escaping' {
        ([xml](ConvertTo-MockSoapResponse -Method getX -Value '<a>&')).SelectSingleNode("//*[local-name()='return']").InnerText | Should -Be '<a>&'
        ([xml](ConvertTo-MockSoapFault -Message 'x<y')).SelectSingleNode('//faultstring').InnerText | Should -Be 'x<y'
    }
}
