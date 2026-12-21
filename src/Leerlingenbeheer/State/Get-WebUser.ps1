function Get-WebUser {
    <#
    .SYNOPSIS
        Leest gebruikers van de webinterface, zonder wachtwoordhash. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Id
        Eén gebruiker op nummer.
    .PARAMETER Username
        Eén gebruiker op gebruikersnaam (hoofdletters tellen niet).
    .EXAMPLE
        Get-WebUser -Database $db | Where-Object Locked
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.WebUser')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [int]$Id,

        [string]$Username
    )

    $parameters = @{}
    $filter = @(
        if ($PSBoundParameters.ContainsKey('Id')) { $parameters.id = $Id; 'user_id = @id' }
        if ($PSBoundParameters.ContainsKey('Username')) { $parameters.name = $Username; 'username = @name' }
    ) -join ' AND '
    $rows = Invoke-StateQuery -Database $Database -Parameters $parameters -Query @"
SELECT user_id, username, display_name, role, active, must_change, failed_attempts, locked_until, session_version, last_login_at, created_at,
    EXISTS (SELECT 1 FROM runs r WHERE r.initiator = web_users.username COLLATE NOCASE) AS has_runs
FROM web_users $(if ($filter) { "WHERE $filter" }) ORDER BY username;
"@
    foreach ($row in $rows) {
        $lockedUntil = if ($row.locked_until) { [datetime]::Parse($row.locked_until, $null, 'RoundtripKind') } else { $null }
        [pscustomobject]@{
            PSTypeName         = 'Leerlingenbeheer.WebUser'
            Id                 = [int]$row.user_id
            Username           = $row.username
            DisplayName        = $row.display_name
            Role               = $row.role
            Active             = [bool]$row.active
            MustChangePassword = [bool]$row.must_change
            Locked             = $null -ne $lockedUntil -and $lockedUntil -gt [datetime]::UtcNow
            LockedUntil        = $lockedUntil
            FailedAttempts     = [int]$row.failed_attempts
            SessionVersion     = [int]$row.session_version
            LastLoginAt        = if ($row.last_login_at) { [datetime]::Parse($row.last_login_at, $null, 'RoundtripKind') } else { $null }
            CreatedAt          = [datetime]::Parse($row.created_at, $null, 'RoundtripKind')
            # Startte runs: kan dan niet verwijderd worden (Remove-WebUser).
            HasRuns            = [bool]$row.has_runs
        }
    }
}
