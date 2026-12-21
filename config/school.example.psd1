# Kopieer naar config/school.psd1 en pas aan. Geen secrets in dit bestand.
@{
    SchoolName = 'Voorbeeldschool'

    Username   = @{
        # Tokens: {first} {last} {f} (eerste letter voornaam) {id} (internnummer)
        Format    = '{first}.{last}'
        MaxLength = 20   # AD sAMAccountName-limiet
    }

    # Optioneel: extra kolomnamen per veld (aanvulling op de standaardmapping)
    ColumnMap  = @{
        # ClassCode = @('Klas 2026')
    }

    # Jaarovergang (Invoke-JaarOvergang / Sync-Students.ps1 -JaarOvergang zonder -InputPath).
    # Eén doel = automatisch, meerdere doelen = keuze per leerling (keuzelijst), $null = laatste jaar (uitschrijven).
    # Elke klas met actieve leerlingen moet hier staan.
    ClassProgression = @{
        '1AA' = @('2AA', '2AB')   # splitst: keuze per leerling
        '1AB' = '2AB'
        '2AA' = '3AA'
        '2AB' = '3AB'
        '3AA' = '4HA'
        '3AB' = '4AD'
        '4HA' = @('5HA', '5AD')
        '4AD' = '5AD'
        '5HA' = '6HA'
        '5AD' = '6AD'
        '6HA' = $null
        '6AD' = $null
    }

    Providers  = @{
        AD          = @{
            Enabled             = $true
            StudentsOU          = 'OU=Leerlingen,DC=school,DC=lan'    # per klas een OU eronder (OU=1AA,...)
            DisabledOU          = 'OU=Uitgeschreven,DC=school,DC=lan'
            UpnSuffix           = 'school.lan'
            # Server            = 'dc01.school.lan'                    # optioneel
            # ClassGroupFormat  = 'LL-{0}'                             # optioneel: klasgroep per klas
            ForcePasswordChange = $true
        }
        Smartschool = @{
            Enabled   = $true
            Url       = 'http://smartschool-mock:8080/Webservices/V3'
            Namespace = 'http://smartschool-mock:8080/Webservices/V3'
            # AccessCode komt uit $env:SMARTSCHOOL_ACCESSCODE of SecretManagement
            RootGroup           = 'Leerlingen'   # groep waaronder alle leerlingklassen hangen
            BaseRole            = '1'            # basisrol leerling (te verifiëren)
            DisableMethod       = 'Unregister'   # of 'Inactive' (setAccountStatus)
            ForcePasswordChange = $true          # wachtwoordwissel bij eerste aanmelding
        }
        Graph       = @{
            Enabled             = $false
            TenantId            = '00000000-0000-0000-0000-000000000000'   # of $env:LB_GRAPH_TENANTID
            ClientId            = '00000000-0000-0000-0000-000000000000'   # app-registratie, of $env:LB_GRAPH_CLIENTID
            CertificatePath     = '/secrets/leerlingenbeheer.pfx'          # buiten de repo; wachtwoord in $env:LB_GRAPH_CERTPASSWORD
            # CertificateThumbprint = '...'                                # alternatief: certificaatstore
            UpnSuffix           = 'school.be'
            UsageLocation       = 'BE'
            EmployeeType        = 'Leerling'      # afbakening van leerlingaccounts
            # ClassGroupFormat  = 'LL-{0}'        # optioneel: beveiligingsgroep per klas
            ForcePasswordChange = $true
            RevokeSessions      = $true           # sessies intrekken bij uitschrijven
        }
        # Platform zonder API: één CSV met alle leerlingen, zelf op te laden. Meermaals te gebruiken onder een andere naam.
        # Type = map in providers/. Zonder Type telt de naam van het blok.
        Bibliotheek = @{
            Enabled   = $false
            Type      = 'CsvExport'
            Path      = './out/bibliotheek.csv'   # relatief = vanaf de projectmap; niet verwijderen, wel kopiëren
            # Delimiter = ','                     # standaard ';'
            # Columns = @{ InternalNumber = 'id'; ClassCode = 'class' }   # eigen kolomnamen
        }
    }
}
