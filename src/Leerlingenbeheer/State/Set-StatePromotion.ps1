function Set-StatePromotion {
    <#
    .SYNOPSIS
        Slaat de doorschuifstatus van een leerling voor een schooljaar op (upsert). AlreadyDone wordt overgeslagen.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$RunId,

        [Parameter(Mandatory, ValueFromPipeline)]
        [PSTypeName('Leerlingenbeheer.Promotion')]
        $Promotion
    )

    process {
        if ($Promotion.Status -eq 'AlreadyDone') { return }
        if (-not $PSCmdlet.ShouldProcess($Promotion.InternalNumber, "State: doorschuiven $($Promotion.SchoolYear) ($($Promotion.Status))")) { return }

        Invoke-StateQuery -Database $Database -Parameters @{
            id     = $Promotion.InternalNumber
            year   = $Promotion.SchoolYear
            from   = $Promotion.FromClass
            to     = $Promotion.ToClass
            status = $Promotion.Status
            run    = $RunId
            now    = [datetime]::UtcNow.ToString('o')
        } -Query @'
INSERT INTO promotions (internal_number, school_year, from_class, to_class, status, run_id, updated_at)
VALUES (@id, @year, @from, @to, @status, @run, @now)
ON CONFLICT (internal_number, school_year) DO UPDATE SET
    from_class = excluded.from_class, to_class = excluded.to_class, status = excluded.status,
    run_id = excluded.run_id, updated_at = excluded.updated_at;
'@ | Out-Null
    }
}
