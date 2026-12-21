function Set-WebUserPassword {
    <#
    .SYNOPSIS
        Zet een nieuw wachtwoord, heft een blokkering op en beëindigt alle sessies van die gebruiker.
        Zonder -Password: een tijdelijk wachtwoord (TemporaryPassword) dat bij de volgende login gewijzigd moet worden.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Id
        Nummer van de gebruiker (Get-WebUser).
    .PARAMETER Password
        Zelf gekozen wachtwoord, minstens 12 tekens.
    .EXAMPLE
        $user = Set-WebUserPassword -Database $db -Id 3
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType('Leerlingenbeheer.WebUser')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [int]$Id,

        [securestring]$Password
    )

    $temporary = if (-not $Password) { New-StudentPassword -Length 16 }
    if ($Password) { Assert-WebPassword -Password $Password }
    if (-not $PSCmdlet.ShouldProcess("gebruiker $Id", 'Wachtwoord van webgebruiker wijzigen')) { return }

    $updated = Invoke-StateQuery -Database $Database -Parameters @{
        id   = $Id
        hash = ConvertTo-PasswordHash -Password $(if ($temporary) { $temporary } else { $Password })
        must = [int][bool]$temporary
        now  = [datetime]::UtcNow.ToString('o')
    } -Query @'
UPDATE web_users SET password_hash = @hash, must_change = @must, failed_attempts = 0, locked_until = NULL,
    session_version = session_version + 1, updated_at = @now
WHERE user_id = @id;
SELECT changes() AS n;
'@
    if (-not $updated.n) { throw 'Deze gebruiker bestaat niet.' }
    $user = Get-WebUser -Database $Database -Id $Id
    if ($temporary) { $user | Add-Member -NotePropertyName TemporaryPassword -NotePropertyValue $temporary }
    $user
}
