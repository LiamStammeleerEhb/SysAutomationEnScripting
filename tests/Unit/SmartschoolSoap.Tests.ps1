BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force

    function New-SoapResponse([string]$Method, [string]$Value) {
        [pscustomobject]@{
            Content = "<?xml version='1.0'?><SOAP-ENV:Envelope xmlns:SOAP-ENV='http://schemas.xmlsoap.org/soap/envelope/'><SOAP-ENV:Body><ns1:${Method}Response xmlns:ns1='urn:x'><return>$Value</return></ns1:${Method}Response></SOAP-ENV:Body></SOAP-ENV:Envelope>"
        }
    }
    $settings = @{ Url = 'http://mock/Webservices/V3'; AccessCode = 'geheim' }
}

Describe 'New-SmartschoolSoapEnvelope' {
    It 'behoudt volgorde, typt waarden en escapet XML' {
        InModuleScope Leerlingenbeheer {
            $xml = [xml](New-SmartschoolSoapEnvelope -Method 'saveUserToClass' -Namespace 'urn:ss' -Parameters ([ordered]@{
                        accesscode     = 'a<b'
                        userIdentifier = '1001'
                        keepOld        = 1
                        flag           = $true
                    }))
            $call = $xml.SelectSingleNode("//*[local-name()='saveUserToClass']")
            $call.ChildNodes.LocalName | Should -Be @('accesscode', 'userIdentifier', 'keepOld', 'flag')
            $call.ChildNodes[0].InnerText | Should -Be 'a<b'
            $call.ChildNodes[2].GetAttribute('type', 'http://www.w3.org/2001/XMLSchema-instance') | Should -Be 'xsd:int'
            $call.ChildNodes[3].InnerText | Should -Be 'true'
        }
    }
}

Describe 'Invoke-SmartschoolCall' {
    BeforeEach {
        InModuleScope Leerlingenbeheer { $script:SmartschoolErrorCodes = @{} }
    }

    It 'geeft de returnwaarde terug en stuurt accesscode als eerste parameter' {
        Mock -ModuleName Leerlingenbeheer Invoke-WebRequest { New-SoapResponse 'getUserDetails' '{"naam":"B"}' }
        InModuleScope Leerlingenbeheer -Parameters @{ settings = $settings } {
            Invoke-SmartschoolCall -Settings $settings -Method getUserDetails -Parameters ([ordered]@{ userIdentifier = '1' }) |
                Should -Be '{"naam":"B"}'
        }
        Should -Invoke -ModuleName Leerlingenbeheer Invoke-WebRequest -Times 1 -ParameterFilter {
            $Headers.SOAPAction -eq 'http://mock/Webservices/V3#getUserDetails' -and
            ([xml]$Body).SelectSingleNode("//*[local-name()='getUserDetails']/*[1]").LocalName -eq 'accesscode'
        }
    }

    It 'zet een gekende foutcode om naar een exception' {
        Mock -ModuleName Leerlingenbeheer Invoke-WebRequest { New-SoapResponse 'saveUser' '12' } -ParameterFilter { $Body -match 'saveUser' }
        Mock -ModuleName Leerlingenbeheer Invoke-WebRequest { New-SoapResponse 'returnJsonErrorCodes' '{"12":"Gebruikersnaam bestaat al"}' } -ParameterFilter { $Body -match 'returnJsonErrorCodes' }
        InModuleScope Leerlingenbeheer -Parameters @{ settings = $settings } {
            { Invoke-SmartschoolCall -Settings $settings -Method saveUser } | Should -Throw '*fout 12*bestaat al*'
        }
    }

    It 'laat 0 en onbekende nummers door' {
        Mock -ModuleName Leerlingenbeheer Invoke-WebRequest { New-SoapResponse 'saveUser' '0' } -ParameterFilter { $Body -match 'saveUser' }
        InModuleScope Leerlingenbeheer -Parameters @{ settings = $settings } {
            Invoke-SmartschoolCall -Settings $settings -Method saveUser | Should -Be '0'
        }
    }

    It 'gooit bij SOAP-fault' {
        Mock -ModuleName Leerlingenbeheer Invoke-WebRequest {
            [pscustomobject]@{ Content = "<s:Envelope xmlns:s='http://schemas.xmlsoap.org/soap/envelope/'><s:Body><s:Fault><faultcode>x</faultcode><faultstring>Ongeldige accesscode</faultstring></s:Fault></s:Body></s:Envelope>" }
        }
        InModuleScope Leerlingenbeheer -Parameters @{ settings = $settings } {
            { Invoke-SmartschoolCall -Settings $settings -Method getCourses } | Should -Throw '*Ongeldige accesscode*'
        }
    }

    It 'weigert zonder accesscode' {
        InModuleScope Leerlingenbeheer {
            { Invoke-SmartschoolCall -Settings @{ Url = 'http://x' } -Method getCourses } | Should -Throw '*AccessCode*'
        }
    }
}
