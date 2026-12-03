# Client (Invoke-SmartschoolCall) tegen de draaiende mock. Vereist: docker compose up -d smartschool-mock
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    $url = if ($env:SMARTSCHOOL_URL) { $env:SMARTSCHOOL_URL } else { 'http://smartschool-mock:8080/Webservices/V3' }
    $base = $url -replace '/Webservices/V3$', ''
    try { Invoke-WebRequest "$base/_mock/health" -TimeoutSec 3 | Out-Null }
    catch { throw "Mock niet bereikbaar op $base. Start eerst: docker compose up -d smartschool-mock" }

    $settings = @{ Url = $url; AccessCode = $env:SMARTSCHOOL_ACCESSCODE }
    function Invoke-Ss([string]$Method, [Collections.Specialized.OrderedDictionary]$Parameters = [ordered]@{}) {
        InModuleScope Leerlingenbeheer -Parameters @{ s = $settings; m = $Method; p = $Parameters } {
            Invoke-SmartschoolCall -Settings $s -Method $m -Parameters $p
        }
    }
}

Describe 'Invoke-SmartschoolCall tegen mock' -Tag 'Mock' {
    BeforeEach {
        Invoke-WebRequest "$base/_mock/reset" -Method Post | Out-Null
        InModuleScope Leerlingenbeheer { $script:SmartschoolErrorCodes = @{} }
    }

    It 'volledige levenscyclus van een leerling' {
        Invoke-Ss saveUser ([ordered]@{
                internnumber = '1001'; username = 'emile.dubois'; passwd1 = 'Start1234!'; passwd2 = ''; passwd3 = ''
                name = 'Émile'; surname = 'Dubois'; basisrol = '1'
            }) | Should -Be '0'
        Invoke-Ss saveUserToClass ([ordered]@{ userIdentifier = '1001'; class = '1AA'; officialDate = '2026-09-01' }) | Should -Be '0'

        $accounts = Invoke-Ss getAllAccountsExtended ([ordered]@{ code = 'Leerlingen'; recursive = '1' }) | ConvertFrom-Json
        $accounts.voornaam | Should -Be 'Émile'
        $accounts.klas | Should -Be '1AA'

        Invoke-Ss unregisterStudent ([ordered]@{ userIdentifier = '1001'; officialDate = '2027-06-30' }) | Should -Be '0'
        (Invoke-Ss getUserDetails ([ordered]@{ userIdentifier = 'emile.dubois' }) | ConvertFrom-Json).status | Should -Be 'unregistered'
    }

    It 'zet foutcode om naar exception met boodschap' {
        { Invoke-Ss getUserDetails ([ordered]@{ userIdentifier = '404' }) } | Should -Throw '*fout 6*niet gevonden*'
    }

    It 'zet onbekende methode (SOAP-fault) om naar exception' {
        { Invoke-Ss delUser ([ordered]@{ userIdentifier = '1' }) } | Should -Throw '*SOAP-fout*'
    }

    It 'verkeerde accesscode geeft fout 3' {
        $bad = @{ Url = $url; AccessCode = 'fout' }
        InModuleScope Leerlingenbeheer -Parameters @{ s = $bad } {
            { Invoke-SmartschoolCall -Settings $s -Method getAllGroupsAndClasses } | Should -Throw '*fout 3*'
        }
    }
}
