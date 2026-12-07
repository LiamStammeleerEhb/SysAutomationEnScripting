function Get-SyncReport {
    <#
    .SYNOPSIS
        Samenvatting van een run per provider: geslaagd, mislukt, overgeslagen + foutregels. Zie docs/functions.md.
    .PARAMETER RunId
        Leeg = laatste run.
    .PARAMETER Database
        Pad naar de state-database.
    .EXAMPLE
        Get-SyncReport -Database $db | Format-Table Provider, Succeeded, Failed, Skipped
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.SyncReport')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(ValueFromPipelineByPropertyName)]
        [string]$RunId
    )

    process {
        $run = if ($RunId) { Get-StateRun -Database $Database -RunId $RunId -IncludeAudit }
        else { Get-StateRun -Database $Database -Last 1 -IncludeAudit }
        if (-not $run) { throw 'Geen run gevonden.' }

        foreach ($group in $run.Audit | Group-Object provider | Sort-Object Name) {
            $entries = $group.Group
            [pscustomobject]@{
                PSTypeName = 'Leerlingenbeheer.SyncReport'
                RunId      = $run.RunId
                Preview    = $run.Preview
                Provider   = $group.Name
                Succeeded  = @($entries | Where-Object status -EQ 'Succeeded').Count
                Failed     = @($entries | Where-Object status -EQ 'Failed').Count
                Skipped    = @($entries | Where-Object status -EQ 'Skipped').Count
                Errors     = @($entries | Where-Object status -EQ 'Failed' | ForEach-Object { "$($_.operation) $($_.target): $($_.message)" })
            }
        }
    }
}
