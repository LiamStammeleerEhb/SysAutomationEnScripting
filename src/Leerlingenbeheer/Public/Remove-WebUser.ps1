function Remove-WebUser {
    <#
    .SYNOPSIS
        Verwijdert een webgebruiker definitief. Enkel een gebruiker die niet actief is en nooit een run startte: anders zou een nieuwe gebruiker met dezelfde naam de oude runs erven.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Id
        Nummer van de gebruiker (Get-WebUser).
    .EXAMPLE
        Remove-WebUser -Database $db -Id 4 -Confirm:$false
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [int]$Id
    )

    $user = Get-WebUser -Database $Database -Id $Id
    if (-not $user) { throw 'Deze gebruiker bestaat niet.' }
    if (-not $PSCmdlet.ShouldProcess($user.Username, 'Webgebruiker definitief verwijderen')) { return }
    # Voorwaarden in hetzelfde statement: tussen controle en verwijderen kan niets veranderen.
    $deleted = Invoke-StateQuery -Database $Database -Parameters @{ id = $Id } -Query @'
DELETE FROM web_users
WHERE user_id = @id AND active = 0
  AND NOT EXISTS (SELECT 1 FROM runs r WHERE r.initiator = web_users.username COLLATE NOCASE);
SELECT changes() AS n;
'@
    if ($deleted.n) { return }
    $user = Get-WebUser -Database $Database -Id $Id
    if (-not $user) { throw 'Deze gebruiker bestaat niet.' }
    if ($user.Active) { throw 'Deactiveer de gebruiker eerst.' }
    throw "Gebruiker '$($user.Username)' startte runs en blijft daarom bestaan (gedeactiveerd): bij de runs moet te zien blijven wie wat deed."
}
