function Set-WebUser {
    <#
    .SYNOPSIS
        Wijzigt de naam of rol van een webgebruiker of (de)activeert die. De laatste actieve Beheerder blijft altijd Beheerder en actief. De gebruikersnaam blijft vast.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Id
        Nummer van de gebruiker (Get-WebUser).
    .PARAMETER DisplayName
        Nieuwe naam op het scherm (hoogstens 100 tekens); leeg = de gebruikersnaam. Zonder blijft ze gelijk.
    .PARAMETER Role
        Nieuwe rol; zonder blijft ze gelijk.
    .PARAMETER Active
        $false = kan niet meer aanmelden, open sessies vervallen. Verwijderen: Remove-WebUser.
    .EXAMPLE
        Set-WebUser -Database $db -Id 3 -Active $false
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [int]$Id,

        [AllowEmptyString()]
        [string]$DisplayName,

        [ValidateSet('Beheerder', 'Medewerker')]
        [string]$Role,

        [Nullable[bool]]$Active
    )

    $display = $null
    if ($PSBoundParameters.ContainsKey('DisplayName')) {
        $display = $DisplayName.Trim()
        if ($display.Length -gt 100) { throw 'De naam mag hoogstens 100 tekens lang zijn.' }
    }
    if (-not $PSCmdlet.ShouldProcess("gebruiker $Id", 'Webgebruiker wijzigen')) { return }
    # Eén statement, dus atomair: twee beheerders kunnen elkaar niet tegelijk uitschakelen.
    $updated = Invoke-StateQuery -Database $Database -Parameters @{
        id      = $Id
        display = $display
        role   = if ($Role) { $Role } else { $null }
        active = if ($null -ne $Active) { [int]$Active } else { $null }
        now    = [datetime]::UtcNow.ToString('o')
    } -Query @'
UPDATE web_users
SET display_name = CASE WHEN @display IS NULL THEN display_name WHEN @display = '' THEN username ELSE @display END,
    role = COALESCE(@role, role), active = COALESCE(@active, active), updated_at = @now,
    session_version = session_version + (COALESCE(@active, active) <> active)
WHERE user_id = @id AND (
    (COALESCE(@role, role) = 'Beheerder' AND COALESCE(@active, active) = 1)
    OR role <> 'Beheerder' OR active = 0
    OR EXISTS (SELECT 1 FROM web_users o WHERE o.user_id <> @id AND o.role = 'Beheerder' AND o.active = 1));
SELECT changes() AS n;
'@
    if ($updated.n) { return }
    if (Get-WebUser -Database $Database -Id $Id) { throw 'Dit is de laatste actieve beheerder. Maak eerst een andere beheerder.' }
    throw 'Deze gebruiker bestaat niet.'
}
