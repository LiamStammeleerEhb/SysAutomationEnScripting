function Invoke-StateQuery {
    <#
    .SYNOPSIS
        Enige toegang tot SQLite. Zet foreign keys aan per verbinding en geeft PSObjects terug (DBNull -> $null).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$Query,

        [hashtable]$Parameters = @{}
    )

    $request = @{
        DataSource = $Database
        Query      = "PRAGMA foreign_keys = ON; $Query"
        As         = 'PSObject'
        ErrorAction = 'Stop'
    }
    if ($Parameters.Count) { $request.SqlParameters = $Parameters }
    Invoke-SqliteQuery @request
}
