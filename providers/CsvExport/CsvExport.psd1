@{
    RootModule           = 'CsvExport.psm1'
    ModuleVersion        = '1.0.0'
    GUID                 = '0b7f6a52-93c4-4e0e-8a55-c1d3f2a7be14'
    Author               = 'Liam Stammeleer'
    Description          = 'Provider voor Leerlingenbeheer: houdt per platform zonder API een CSV met alle leerlingen bij.'
    PowerShellVersion    = '7.2'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @('New-CsvExportProvider', 'Convert-CsvExportData')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    # Beschrijving voor de pagina Extensies: hieruit komt het formulier. Zie docs/functions.md (Extra providers).
    PrivateData          = @{
        Leerlingenbeheer = @{
            Label       = 'CSV-export'
            Description = 'Houdt één CSV-bestand bij met alle leerlingen, voor een platform dat een lijst inleest.'
            Settings    = @(
                @{ Name = 'Path'; Label = 'Bestandsnaam'; Kind = 'File'; Extension = '.csv'; Required = $true; Help = 'Enkel een naam. Nieuwe bestanden komen in out/extensies op de server.' }
                @{ Name = 'Delimiter'; Label = 'Scheidingsteken'; Kind = 'Choice'; Default = ';'
                    Options = @(@{ Value = ';'; Label = 'Puntkomma (;)' }, @{ Value = ','; Label = 'Komma (,)' }, @{ Value = "`t"; Label = 'Tab' })
                }
                @{ Name = 'Columns'; Label = 'Kolomnamen'; Kind = 'Map'; Help = 'Hoe het platform de kolommen noemt.'
                    Fields = @(
                        @{ Name = 'InternalNumber'; Default = 'Internnummer' }
                        @{ Name = 'Username'; Default = 'Gebruikersnaam' }
                        @{ Name = 'LastName'; Default = 'Naam' }
                        @{ Name = 'FirstName'; Default = 'Voornaam' }
                        @{ Name = 'ClassCode'; Default = 'Klas' }
                        @{ Name = 'Status'; Default = 'Status' }
                    )
                }
            )
        }
    }
}
