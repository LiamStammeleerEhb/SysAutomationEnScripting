function New-WebUser {
    <#
    .SYNOPSIS
        Maakt een gebruiker van de webinterface. Zonder -Password: een tijdelijk wachtwoord (TemporaryPassword) dat bij de eerste login gewijzigd moet worden.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Username
        Gebruikersnaam: letters zonder accent, cijfers en . _ - @ (2 tot 64 tekens). Uniek, hoofdletters tellen niet.
    .PARAMETER DisplayName
        Naam op het scherm; standaard de gebruikersnaam.
    .PARAMETER Role
        Beheerder (alles) of Medewerker (raadplegen en wijzigingen aan één leerling).
    .PARAMETER Password
        Zelf gekozen wachtwoord, minstens 12 tekens.
    .EXAMPLE
        $user = New-WebUser -Database $db -Username an.peeters -DisplayName 'An Peeters' -Role Medewerker
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType('Leerlingenbeheer.WebUser')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Username,

        [string]$DisplayName,

        [Parameter(Mandatory)]
        [ValidateSet('Beheerder', 'Medewerker')]
        [string]$Role,

        [securestring]$Password
    )

    $Username = $Username.Trim()
    if ($Username -notmatch '\A[A-Za-z0-9._@-]{2,64}\z') { throw 'Een gebruikersnaam telt 2 tot 64 tekens: letters zonder accent, cijfers en . _ - @' }
    $DisplayName = "$DisplayName".Trim()
    if (-not $DisplayName) { $DisplayName = $Username }
    if ($DisplayName.Length -gt 100) { throw 'De naam mag hoogstens 100 tekens lang zijn.' }
    $temporary = if (-not $Password) { New-StudentPassword -Length 16 }
    if ($Password) { Assert-WebPassword -Password $Password }
    if (-not $PSCmdlet.ShouldProcess($Username, "Webgebruiker maken ($Role)")) { return }

    $added = Invoke-StateQuery -Database $Database -Parameters @{
        name    = $Username
        display = $DisplayName
        role    = $Role
        hash    = ConvertTo-PasswordHash -Password $(if ($temporary) { $temporary } else { $Password })
        must    = [int][bool]$temporary
        now     = [datetime]::UtcNow.ToString('o')
    } -Query @'
INSERT INTO web_users (username, display_name, role, password_hash, must_change, created_at, updated_at)
VALUES (@name, @display, @role, @hash, @must, @now, @now) ON CONFLICT (username) DO NOTHING;
SELECT changes() AS n;
'@
    if (-not $added.n) { throw "Gebruiker '$Username' bestaat al." }
    $user = Get-WebUser -Database $Database -Username $Username
    if ($temporary) { $user | Add-Member -NotePropertyName TemporaryPassword -NotePropertyValue $temporary }
    $user
}
