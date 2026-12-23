@{
    RootModule           = 'RestApi.psm1'
    ModuleVersion        = '1.0.0'
    GUID                 = 'c5b1f0de-6a57-4a0b-9b1e-3f6d2a8e7c14'
    Author               = 'LiamS'
    Description          = 'Provider voor een programma met een JSON-API (REST), volledig in te stellen zonder code.'
    PowerShellVersion    = '7.2'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @('New-RestApiProvider')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        Leerlingenbeheer = @{
            Label       = 'REST API'
            Description = 'Koppelt rechtstreeks met een programma dat een JSON-API heeft. Vul in wat in de API-documentatie van dat programma staat.'
            Settings    = @(
                @{ Name = 'Url'; Group = 'Verbinding'; Label = 'Adres van de API'; Required = $true; Help = 'Bijvoorbeeld https://programma.be/api/v1. Enkel HTTPS, behalve voor localhost.' }
                @{ Name = 'Auth'; Group = 'Verbinding'; Label = 'Aanmelden met'; Kind = 'Choice'; Default = 'Bearer'
                    Options = @(@{ Value = 'Bearer'; Label = 'Bearer-token' }, @{ Value = 'Header'; Label = 'API-sleutel in een header' }, @{ Value = 'Basic'; Label = 'Gebruikersnaam en wachtwoord' })
                }
                @{ Name = 'AuthName'; Group = 'Verbinding'; Label = 'Naam van de header, of gebruikersnaam'; Help = 'Niet nodig bij een Bearer-token. Bij een API-sleutel standaard X-Api-Key.' }
                @{ Name = 'Secret'; Label = 'Token, API-sleutel of wachtwoord'; Kind = 'Secret'; Required = $true }
                @{ Name = 'ListPath'; Group = 'Leerlingen ophalen'; Label = 'Pad (GET)'; Required = $true; Default = '/users'; Help = 'Pad na het adres.' }
                @{ Name = 'ListField'; Group = 'Leerlingen ophalen'; Label = 'Veld met de lijst'; Help = 'Leeg als het antwoord zelf een lijst is. Een punt gaat een niveau dieper: data.items.' }
                @{ Name = 'NextField'; Group = 'Leerlingen ophalen'; Label = 'Veld met de volgende pagina'; Help = 'Enkel als de API in pagina''s antwoordt en het adres van de volgende pagina meegeeft, bv. links.next.' }
                @{ Name = 'PageParameter'; Group = 'Leerlingen ophalen'; Label = 'Parameter voor het paginanummer'; Help = 'Enkel als de API met paginanummers werkt, bv. page. Er wordt gelezen tot een lege pagina.' }
                @{ Name = 'CreateMethod'; Group = 'Aanmaken en wijzigen'; Label = 'Aanmaken: methode'; Kind = 'Choice'; Default = 'POST'; Options = @(@{ Value = 'POST'; Label = 'POST' }, @{ Value = 'PUT'; Label = 'PUT' }) }
                @{ Name = 'CreatePath'; Group = 'Aanmaken en wijzigen'; Label = 'Aanmaken: pad'; Required = $true; Default = '/users'; Help = '{internnummer} wordt ingevuld als het in het pad staat.' }
                @{ Name = 'UpdateMethod'; Group = 'Aanmaken en wijzigen'; Label = 'Wijzigen: methode'; Kind = 'Choice'; Default = 'PATCH'; Help = 'PATCH en POST sturen enkel wat wijzigt, PUT stuurt alle gegevens opnieuw.'
                    Options = @(@{ Value = 'PATCH'; Label = 'PATCH' }, @{ Value = 'PUT'; Label = 'PUT' }, @{ Value = 'POST'; Label = 'POST' })
                }
                @{ Name = 'UpdatePath'; Group = 'Aanmaken en wijzigen'; Label = 'Wijzigen: pad'; Required = $true; Default = '/users/{id}'; Help = 'Met {id} (het nummer in het programma) of {internnummer}.' }
                @{ Name = 'DisablePath'; Group = 'Aanmaken en wijzigen'; Label = 'Uitschakelen: apart pad'; Help = 'Leeg = wijzigen van het statusveld. Anders een POST naar dit pad, bv. /users/{id}/deactivate.' }
                @{ Name = 'Fields'; Label = 'Velden'; Kind = 'Map'; Help = 'Hoe het programma ze noemt. Een punt gaat een niveau dieper: profile.first_name. Zet een - als het programma een internnummer, gebruikersnaam, voornaam of naam niet kent.'
                    Fields = @(
                        @{ Name = 'Id'; Label = 'Nummer in het programma'; Default = 'id' }
                        @{ Name = 'InternalNumber'; Label = 'Internnummer van Leerlingenbeheer'; Default = 'external_id' }
                        @{ Name = 'Username'; Label = 'Gebruikersnaam'; Default = 'username' }
                        @{ Name = 'FirstName'; Label = 'Voornaam'; Default = 'first_name' }
                        @{ Name = 'LastName'; Label = 'Naam'; Default = 'last_name' }
                        @{ Name = 'ClassCode'; Label = 'Klas'; Default = 'class' }
                        @{ Name = 'Status'; Label = 'Status'; Default = 'active' }
                    )
                }
                @{ Name = 'ActiveValue'; Group = 'Status'; Label = 'Waarde voor actief'; Default = 'true'; Help = 'true en false worden als ja/nee verstuurd, al de rest als tekst.' }
                @{ Name = 'InactiveValue'; Group = 'Status'; Label = 'Waarde voor inactief'; Default = 'false' }
            )
        }
    }
}
