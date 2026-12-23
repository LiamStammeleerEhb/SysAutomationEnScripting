function ConvertTo-PasswordRow {
    <#
    .SYNOPSIS
        CSV-regels (;) voor het wachtwoordbestand. Enige plek waar een startwachtwoord platte tekst wordt, om uit te delen aan leerlingen.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        # InternalNumber, FirstName, LastName, ClassCode, Username, Password (SecureString) en Platform (één of meer namen).
        [Parameter(Mandatory, ValueFromPipeline)] $Entry,
        [switch]$Header
    )

    begin { $first = $true }
    process {
        $lines = [pscustomobject]@{
            Klas            = $Entry.ClassCode
            Naam            = $Entry.LastName
            Voornaam        = $Entry.FirstName
            Internnummer    = $Entry.InternalNumber
            Gebruikersnaam  = $Entry.Username
            Startwachtwoord = ConvertFrom-SecureString -SecureString $Entry.Password -AsPlainText
            Platform        = $Entry.Platform -join ', '
        } | ConvertTo-Csv -Delimiter ';'
        if ($Header -and $first) { $lines[0] }
        $lines[1]
        $first = $false
    }
}
