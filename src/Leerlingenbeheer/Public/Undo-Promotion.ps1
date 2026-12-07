function Undo-Promotion {
    <#
    .SYNOPSIS
        Verwijdert de doorschuifregistratie van een jaarovergangsrun, zodat die leerlingen opnieuw doorgeschoven kunnen worden.
        Zet geen klassen of accounts terug (dat doet de import van het rollback-bestand). Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER RunId
        Run-ID van de jaarovergang (staat in het rapport en in Get-StateRun).
    .EXAMPLE
        Undo-Promotion -Database ./data/state.sqlite -RunId 3f2c1a9e-0000-0000-0000-000000000000
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$RunId
    )

    $rows = @(Get-StatePromotion -Database $Database -RunId $RunId)
    if (-not $rows) {
        Write-Warning "Geen doorschuifregistratie voor run '$RunId'."
        return 0
    }
    if (-not $PSCmdlet.ShouldProcess("run $RunId", "Doorschuifregistratie van $($rows.Count) leerling(en) verwijderen")) { return 0 }

    Invoke-StateQuery -Database $Database -Parameters @{ run = $RunId } -Query 'DELETE FROM promotions WHERE run_id = @run;' | Out-Null
    $rows.Count
}
