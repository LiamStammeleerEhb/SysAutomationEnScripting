#Requires -Version 7.2
<#
.SYNOPSIS
    Maakt een gebruiker van de webinterface (standaard een Beheerder), of geeft een bestaande gebruiker een nieuw wachtwoord en ontgrendelt die. Zie README.
.PARAMETER Username
    Gebruikersnaam; wordt gevraagd als je ze niet meegeeft.
.PARAMETER DisplayName
    Naam op het scherm (enkel voor een nieuwe gebruiker); standaard de gebruikersnaam.
.PARAMETER Role
    Beheerder (standaard) of Medewerker (enkel voor een nieuwe gebruiker).
.PARAMETER DatabasePath
    SQLite-state (standaard data/state.sqlite), dezelfde als de webinterface.
.EXAMPLE
    ./scripts/New-WebUser.ps1 -Username an.peeters -DisplayName 'An Peeters'
#>
[CmdletBinding()]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactief script.')]
param(
    [string]$Username,
    [string]$DisplayName,
    [ValidateSet('Beheerder', 'Medewerker')] [string]$Role = 'Beheerder',
    [string]$DatabasePath = "$PSScriptRoot/../data/state.sqlite"
)

$ErrorActionPreference = 'Stop'
try {
    if (-not (Get-Module Leerlingenbeheer)) { Import-Module "$PSScriptRoot/../src/Leerlingenbeheer/Leerlingenbeheer.psd1" }
    $db = Initialize-StateDatabase -Path $PSCmdlet.GetUnresolvedProviderPathFromPSPath($DatabasePath)
    if (-not $Username) { $Username = Read-Host 'Gebruikersnaam' }
    $existing = Get-WebUser -Database $db -Username $Username.Trim()
    if ($existing) {
        Write-Host "Gebruiker '$($existing.Username)' bestaat al ($($existing.Role)$(if (-not $existing.Active) { ', niet actief' }))."
        if ((Read-Host 'Nieuw wachtwoord instellen en ontgrendelen? (j/n)') -notmatch '^(j|ja|y|yes)$') {
            Write-Host 'Afgebroken, niets gewijzigd.' -ForegroundColor Yellow
            exit 0
        }
    }

    $password = Read-Host 'Wachtwoord (minstens 12 tekens)' -AsSecureString
    $repeat = Read-Host 'Herhaal het wachtwoord' -AsSecureString
    if ([Net.NetworkCredential]::new('', $password).Password -cne [Net.NetworkCredential]::new('', $repeat).Password) { throw 'De wachtwoorden zijn niet gelijk.' }

    if ($existing) {
        Set-WebUserPassword -Database $db -Id $existing.Id -Password $password -Confirm:$false | Out-Null
        Write-Host "Nieuw wachtwoord ingesteld voor '$($existing.Username)'." -ForegroundColor Green
        if (-not $existing.Active) { Write-Host 'Let op: deze gebruiker is niet actief en kan niet aanmelden. Een beheerder kan dat wijzigen bij Gebruikers.' -ForegroundColor Yellow }
    }
    else {
        $user = New-WebUser -Database $db -Username $Username -DisplayName $DisplayName -Role $Role -Password $password -Confirm:$false
        Write-Host "$($user.Role) '$($user.Username)' gemaakt. Meld aan in de webinterface." -ForegroundColor Green
    }
    exit 0
}
catch {
    Write-Host "FOUT: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
