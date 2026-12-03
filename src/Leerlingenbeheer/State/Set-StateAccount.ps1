function Set-StateAccount {
    <#
    .SYNOPSIS
        Registreert of werkt de toestand van een account op één provider bij (upsert).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$Provider,

        [Parameter(Mandatory)]
        [string]$InternalNumber,

        [Parameter(Mandatory)]
        [string]$Username,

        [Parameter(Mandatory)]
        [string]$ClassCode,

        [Parameter(Mandatory)]
        [bool]$Enabled
    )

    if (-not $PSCmdlet.ShouldProcess("${Provider}: $InternalNumber", 'State: account opslaan')) { return }

    Invoke-StateQuery -Database $Database -Parameters @{
        id       = $InternalNumber
        provider = $Provider
        username = $Username
        class    = $ClassCode
        enabled  = [int]$Enabled
        now      = [datetime]::UtcNow.ToString('o')
    } -Query @'
INSERT INTO accounts (internal_number, provider, username, class_code, enabled, updated_at)
VALUES (@id, @provider, @username, @class, @enabled, @now)
ON CONFLICT (internal_number, provider) DO UPDATE SET
    username = excluded.username, class_code = excluded.class_code,
    enabled = excluded.enabled, updated_at = excluded.updated_at;
'@ | Out-Null
}
