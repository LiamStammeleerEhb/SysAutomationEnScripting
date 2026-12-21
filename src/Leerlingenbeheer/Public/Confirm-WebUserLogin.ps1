function Confirm-WebUserLogin {
    <#
    .SYNOPSIS
        Controleert gebruikersnaam en wachtwoord. Geeft de gebruiker terug, of niets: zonder te zeggen waarom (onbekend, fout, geblokkeerd of inactief).
        Vijf mislukte pogingen blokkeren de gebruiker 15 minuten.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Username
        Gebruikersnaam; hoofdletters tellen niet.
    .PARAMETER Password
        Wachtwoord.
    .EXAMPLE
        $user = Confirm-WebUserLogin -Database $db -Username an.peeters -Password (Read-Host -AsSecureString)
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.WebUser')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Username,

        [Parameter(Mandatory)]
        [securestring]$Password
    )

    $row = Invoke-StateQuery -Database $Database -Parameters @{ name = $Username.Trim() } -Query 'SELECT user_id, password_hash FROM web_users WHERE username = @name;'
    # Een onbekende gebruiker kost hetzelfde rekenwerk en dezelfde schrijfactie: de antwoordtijd verraadt niet wie bestaat.
    $valid = if ($row) { Test-PasswordHash -Password $Password -Hash $row.password_hash } else { ConvertTo-PasswordHash -Password $Password | Out-Null; $false }

    # Controle en teller in één statement: ook gelijktijdige pogingen tellen allemaal mee. Tijdens een blokkering telt niets en lukt niets.
    $update = if ($valid) {
        'UPDATE web_users SET failed_attempts = 0, locked_until = NULL, last_login_at = @now
         WHERE user_id = @id AND active = 1 AND (locked_until IS NULL OR locked_until <= @now);'
    }
    else {
        'UPDATE web_users
         SET locked_until = CASE WHEN locked_until IS NULL AND failed_attempts + 1 >= 5 THEN @until END,
             failed_attempts = CASE WHEN locked_until IS NULL THEN failed_attempts + 1 ELSE 1 END
         WHERE user_id = @id AND (locked_until IS NULL OR locked_until <= @now);'
    }
    $now = [datetime]::UtcNow
    $updated = Invoke-StateQuery -Database $Database -Parameters @{
        id    = if ($row) { $row.user_id } else { 0 }
        now   = $now.ToString('o')
        until = $now.AddMinutes(15).ToString('o')
    } -Query @"
BEGIN;
-- Wijzigt niets, maar dwingt altijd een schrijfactie af.
UPDATE web_users SET user_id = user_id WHERE user_id = (SELECT MIN(user_id) FROM web_users);
$update
COMMIT;
SELECT changes() AS n;
"@
    if ($valid -and $updated.n) { Get-WebUser -Database $Database -Id $row.user_id }
}
