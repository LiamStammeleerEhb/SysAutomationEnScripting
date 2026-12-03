function Complete-StateRun {
    <#
    .SYNOPSIS
        Sluit een run af. Zonder -Status wordt die afgeleid uit de audit: geen fouten = Succeeded,
        enkel fouten = Failed, gemengd = PartiallyFailed.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$RunId,

        [ValidateSet('Succeeded', 'PartiallyFailed', 'Failed')]
        [string]$Status
    )

    if (-not $Status) {
        $counts = Invoke-StateQuery -Database $Database -Parameters @{ id = $RunId } -Query @'
SELECT SUM(status = 'Failed') AS failed, SUM(status <> 'Failed') AS other FROM audit WHERE run_id = @id;
'@
        $failed = [int]$counts.failed
        $other = [int]$counts.other
        $Status = if (-not $failed) { 'Succeeded' } elseif (-not $other) { 'Failed' } else { 'PartiallyFailed' }
    }

    $updated = Invoke-StateQuery -Database $Database -Parameters @{
        id     = $RunId
        status = $Status
        now    = [datetime]::UtcNow.ToString('o')
    } -Query "UPDATE runs SET status = @status, finished_at = @now WHERE run_id = @id AND status = 'Running'; SELECT changes() AS n;"
    if (-not $updated.n) { throw "Run '$RunId' bestaat niet of is al afgesloten." }
    $Status
}
