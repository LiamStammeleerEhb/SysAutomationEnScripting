function Get-DefaultColumnMap {
    <#
    .SYNOPSIS
        Standaard kolomnamen (case-insensitive) per veld van een leerlingobject.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    @{
        InternalNumber = @('InternalNumber', 'Internnummer', 'Intern nummer', 'Stamboeknummer', 'Nummer')
        FirstName      = @('FirstName', 'Voornaam')
        LastName       = @('LastName', 'Naam', 'Achternaam', 'Familienaam')
        ClassCode      = @('ClassCode', 'Klas', 'Klascode')
        GroupCode      = @('GroupCode', 'Groep')
        BirthDate      = @('BirthDate', 'Geboortedatum')
        Username       = @('Username', 'Gebruikersnaam')
    }
}
