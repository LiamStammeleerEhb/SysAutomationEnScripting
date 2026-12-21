function Export-StudentPassword {
    <#
    .SYNOPSIS
        Schrijft startwachtwoorden eenmalig naar CSV, gesorteerd per klas en naam. Overschrijft nooit.
    .PARAMETER Entry
        Objecten met InternalNumber, FirstName, LastName, ClassCode, Username en Password (SecureString).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Entry
    )

    if (Test-Path $Path) { throw "Wachtwoordexport '$Path' bestaat al; wordt niet overschreven." }
    if (-not $Entry.Count) { return }
    if (-not $PSCmdlet.ShouldProcess($Path, "$($Entry.Count) wachtwoord(en) exporteren")) { return }

    $dir = Split-Path $Path -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    # Met BOM: anders toont Excel op Windows namen met accenten verminkt.
    # Enige plek waar een wachtwoord als platte tekst bestaat: dit bestand, voor uitdelen aan leerlingen.
    $Entry | Sort-Object ClassCode, LastName, FirstName, InternalNumber | ForEach-Object {
        [pscustomobject]@{
            Klas            = $_.ClassCode
            Naam            = $_.LastName
            Voornaam        = $_.FirstName
            Internnummer    = $_.InternalNumber
            Gebruikersnaam  = $_.Username
            Startwachtwoord = ConvertFrom-SecureString -SecureString $_.Password -AsPlainText
        }
    } | Export-Csv -Path $Path -Delimiter ';' -Encoding utf8BOM -NoTypeInformation
}
