function Get-ExtensionLog {
    <#
    .SYNOPSIS
        Logboek van gewijzigde extensies en geheimen, nieuwste eerst. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Last
        Hoogstens zoveel regels (standaard 20).
    .EXAMPLE
        Get-ExtensionLog -Database $db -Last 5
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.ExtensionLog')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [ValidateRange(1, 1000)]
        [int]$Last = 20
    )

    foreach ($row in Invoke-StateQuery -Database $Database -Parameters @{ last = $Last } -Query 'SELECT logged_at, username, provider, action FROM settings_log ORDER BY log_id DESC LIMIT @last') {
        [pscustomobject]@{
            PSTypeName = 'Leerlingenbeheer.ExtensionLog'
            LoggedAt   = [datetime]::Parse($row.logged_at, $null, 'RoundtripKind')
            Username   = $row.username
            Provider   = $row.provider
            Action     = $row.action
        }
    }
}
