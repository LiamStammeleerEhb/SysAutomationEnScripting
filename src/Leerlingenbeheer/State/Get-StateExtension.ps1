function Get-StateExtension {
    <#
    .SYNOPSIS
        Extensies zoals ze in de database staan, met de instellingen als hashtable.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [string]$Database)

    foreach ($row in Invoke-StateQuery -Database $Database -Query 'SELECT name, type, enabled, settings FROM extensions ORDER BY name') {
        # Omzetten naar gewone hashtables: die van ConvertFrom-Json zijn hoofdlettergevoelig.
        $settings = @{}
        $json = ConvertFrom-Json $row.settings -AsHashtable
        foreach ($key in $json.Keys) {
            $settings[$key] = if ($json[$key] -is [Collections.IDictionary]) { $map = @{}; foreach ($k in $json[$key].Keys) { $map[$k] = $json[$key][$k] }; $map } else { $json[$key] }
        }
        @{ Name = $row.name; Type = $row.type; Enabled = [bool]$row.enabled; Settings = $settings }
    }
}
