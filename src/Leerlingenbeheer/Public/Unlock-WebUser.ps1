function Unlock-WebUser {
    <#
    .SYNOPSIS
        Heft de blokkering na te veel mislukte aanmeldingen op.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Id
        Nummer van de gebruiker (Get-WebUser).
    .EXAMPLE
        Get-WebUser -Database $db | Where-Object Locked | ForEach-Object { Unlock-WebUser -Database $db -Id $_.Id }
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [int]$Id
    )

    if (-not $PSCmdlet.ShouldProcess("gebruiker $Id", 'Blokkering opheffen')) { return }
    $updated = Invoke-StateQuery -Database $Database -Parameters @{ id = $Id; now = [datetime]::UtcNow.ToString('o') } -Query @'
UPDATE web_users SET failed_attempts = 0, locked_until = NULL, updated_at = @now WHERE user_id = @id;
SELECT changes() AS n;
'@
    if (-not $updated.n) { throw 'Deze gebruiker bestaat niet.' }
}
