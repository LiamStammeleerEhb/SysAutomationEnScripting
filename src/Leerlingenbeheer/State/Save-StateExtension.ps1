function Save-StateExtension {
    <#
    .SYNOPSIS
        Bewaart één extensie met een regel in het logboek, in één transactie.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Database,
        [Parameter(Mandatory)] [hashtable]$Extension,
        [Parameter(Mandatory)] [string]$Action,
        [string]$Initiator
    )

    Invoke-StateQuery -Database $Database -Parameters @{
        name     = $Extension.Name
        type     = $Extension.Type
        enabled  = [int]$Extension.Enabled
        settings = ConvertTo-Json $Extension.Settings -Depth 5 -Compress
        now      = [datetime]::UtcNow.ToString('o')
        who      = $Initiator
        action   = $Action
    } -Query @'
BEGIN;
INSERT INTO extensions (name, type, enabled, settings, updated_at, updated_by) VALUES (@name, @type, @enabled, @settings, @now, @who)
ON CONFLICT (name) DO UPDATE SET type = excluded.type, enabled = excluded.enabled, settings = excluded.settings, updated_at = excluded.updated_at, updated_by = excluded.updated_by;
INSERT INTO settings_log (logged_at, username, provider, action) VALUES (@now, @who, @name, @action);
COMMIT;
'@ | Out-Null
}
