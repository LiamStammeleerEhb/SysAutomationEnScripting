@{
    RootModule           = 'CsvExport.psm1'
    ModuleVersion        = '1.0.0'
    GUID                 = '0b7f6a52-93c4-4e0e-8a55-c1d3f2a7be14'
    Author               = 'Liam Stammeleer'
    Description          = 'Provider voor Leerlingenbeheer: houdt per platform zonder API een CSV met alle leerlingen bij.'
    PowerShellVersion    = '7.2'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @('New-CsvExportProvider')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
}
