function Get-StateRun {
    <#
    .SYNOPSIS
        Leest runs met tellingen per status. Met -IncludeAudit ook de auditregels. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER RunId
        Eén run; zonder: de laatste runs.
    .PARAMETER Last
        Aantal runs (nieuwste eerst), standaard 20.
    .PARAMETER IncludeAudit
        Voegt de auditregels toe (eigenschap Audit).
    .EXAMPLE
        Get-StateRun -Database $db -Last 1 -IncludeAudit | Select-Object -ExpandProperty Audit
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.Run')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [string]$RunId,

        [ValidateRange(1, 1000)]
        [int]$Last = 20,

        [switch]$IncludeAudit
    )

    $parameters = @{ last = $Last }
    $filter = ''
    if ($RunId) { $filter = 'WHERE r.run_id = @id'; $parameters.id = $RunId }

    $runs = Invoke-StateQuery -Database $Database -Parameters $parameters -Query @"
SELECT r.*,
       COALESCE(SUM(a.status = 'Succeeded'), 0) AS succeeded,
       COALESCE(SUM(a.status = 'Failed'), 0)    AS failed,
       COALESCE(SUM(a.status = 'Skipped'), 0)   AS skipped
FROM runs r LEFT JOIN audit a ON a.run_id = r.run_id
$filter
GROUP BY r.run_id ORDER BY r.started_at DESC LIMIT @last;
"@

    foreach ($run in $runs) {
        $entries = if ($IncludeAudit) {
            Invoke-StateQuery -Database $Database -Parameters @{ id = $run.run_id } -Query @'
SELECT timestamp, provider, operation, target, status, message FROM audit WHERE run_id = @id ORDER BY id;
'@
        }
        [pscustomobject]@{
            PSTypeName = 'Leerlingenbeheer.Run'
            RunId      = $run.run_id
            Kind       = $run.kind
            Preview    = [bool]$run.what_if
            Status     = $run.status
            Initiator  = $run.initiator
            StartedAt  = [datetime]::Parse($run.started_at, $null, 'RoundtripKind')
            FinishedAt = if ($run.finished_at) { [datetime]::Parse($run.finished_at, $null, 'RoundtripKind') } else { $null }
            Succeeded  = [int]$run.succeeded
            Failed     = [int]$run.failed
            Skipped    = [int]$run.skipped
            Audit      = @($entries)
        }
    }
}
