function Export-StudentPassword {
    <#
    .SYNOPSIS
        Schrijft startwachtwoorden eenmalig naar CSV (InternalNumber, Username, ClassCode, Password). Overschrijft nooit.
    .PARAMETER Entry
        Objecten met InternalNumber, Username, ClassCode en Password (SecureString).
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

    # Enige plek waar een wachtwoord als platte tekst bestaat: dit bestand, voor uitdelen aan leerlingen.
    $Entry | Sort-Object ClassCode, Username | ForEach-Object {
        [pscustomobject]@{
            InternalNumber = $_.InternalNumber
            Username       = $_.Username
            ClassCode      = $_.ClassCode
            Password       = ConvertFrom-SecureString -SecureString $_.Password -AsPlainText
        }
    } | Export-Csv -Path $Path -Delimiter ';' -Encoding utf8 -NoTypeInformation
}
