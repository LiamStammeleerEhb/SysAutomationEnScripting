function Add-StateAuditEntry {
    <#
    .SYNOPSIS
        Schrijft een OperationResult naar de audit van een run. Enkel internnummer als persoonsgegeven.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$RunId,

        [Parameter(Mandatory, ValueFromPipeline)]
        [PSTypeName('Leerlingenbeheer.OperationResult')]
        $Result
    )

    process {
        Invoke-StateQuery -Database $Database -Parameters @{
            run       = $RunId
            ts        = $Result.Timestamp.ToString('o')
            provider  = $Result.Provider
            operation = $Result.Operation
            target    = [string]$Result.Target
            status    = $Result.Status
            message   = if ($Result.Error) { $Result.Error } elseif ($Result.PSObject.Properties['Message']) { $Result.Message }
        } -Query @'
INSERT INTO audit (run_id, timestamp, provider, operation, target, status, message)
VALUES (@run, @ts, @provider, @operation, @target, @status, @message);
'@ | Out-Null
    }
}
