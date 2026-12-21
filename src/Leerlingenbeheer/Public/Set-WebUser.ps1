function Set-WebUser {
    <#
    .SYNOPSIS
        Wijzigt de rol van een webgebruiker of (de)activeert die. De laatste actieve Beheerder blijft altijd Beheerder en actief.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Id
        Nummer van de gebruiker (Get-WebUser).
    .PARAMETER Role
        Nieuwe rol; zonder blijft ze gelijk.
    .PARAMETER Active
        $false = kan niet meer aanmelden, open sessies vervallen. Gebruikers worden nooit verwijderd.
    .EXAMPLE
        Set-WebUser -Database $db -Id 3 -Active $false
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [int]$Id,

        [ValidateSet('Beheerder', 'Medewerker')]
        [string]$Role,

        [Nullable[bool]]$Active
    )

    if (-not $PSCmdlet.ShouldProcess("gebruiker $Id", 'Webgebruiker wijzigen')) { return }
    # Eén statement, dus atomair: twee beheerders kunnen elkaar niet tegelijk uitschakelen.
    $updated = Invoke-StateQuery -Database $Database -Parameters @{
        id     = $Id
        role   = if ($Role) { $Role } else { $null }
        active = if ($null -ne $Active) { [int]$Active } else { $null }
        now    = [datetime]::UtcNow.ToString('o')
    } -Query @'
UPDATE web_users
SET role = COALESCE(@role, role), active = COALESCE(@active, active), updated_at = @now,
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
