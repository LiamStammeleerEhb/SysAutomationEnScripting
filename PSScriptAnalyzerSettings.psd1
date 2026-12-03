@{
    Severity     = @('Error', 'Warning')
    # BOM is enkel nodig voor Windows PowerShell 5.1; module is PS7-only (CompatiblePSEditions = Core).
    ExcludeRules = @('PSUseBOMForUnicodeEncodedFile')
}
