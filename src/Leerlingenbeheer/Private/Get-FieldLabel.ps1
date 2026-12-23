function Get-FieldLabel {
    <#
    .SYNOPSIS
        Nederlandse naam van leerlingvelden, voor foutmeldingen.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string[]]$Field
    )

    $labels = @{
        InternalNumber = 'Internnummer'; FirstName = 'Voornaam'; LastName = 'Naam'
        ClassCode = 'Klas'; GroupCode = 'Groep'; BirthDate = 'Geboortedatum'; Username = 'Gebruikersnaam'
    }
    foreach ($f in $Field) { if ($labels.ContainsKey($f)) { $labels[$f] } else { $f } }
}
