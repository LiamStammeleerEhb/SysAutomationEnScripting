function Get-SmartschoolStudent {
    <#
    .SYNOPSIS
        Zoekt een Smartschoolaccount op gebruikersnaam of intern nummer; niets als het niet bestaat. Bij twijfel een fout, nooit stil 'bestaat niet'.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] [string]$Identifier
    )

    try { $json = Invoke-SmartschoolCall -Settings $Context -Method 'getUserDetails' -Parameters ([ordered]@{ userIdentifier = $Identifier }) }
    catch {
        # Foutcodes verschillen mogelijk per omgeving: op de omschrijving afgaan (docs/smartschool-api.md).
        if ($_.Exception.Message -match ': fout \d+ - .*(niet gevonden|bestaat niet|onbekende gebruiker|not found|does not exist)') { return }
        throw
    }

    $user = try { $json | ConvertFrom-Json } catch { $null }
    foreach ($field in 'internnummer', 'gebruikersnaam', 'status', 'klas') {
        if ($user -isnot [pscustomobject] -or -not $user.PSObject.Properties[$field]) {
            throw "Smartschool: kan niet nagaan of account '$Identifier' al bestaat (onverwacht antwoord). Er is niets gewijzigd."
        }
    }
    [pscustomobject]@{ InternalNumber = "$($user.internnummer)"; Username = $user.gebruikersnaam; ClassCode = "$($user.klas)"; Enabled = $user.status -eq 'active' }
}
