function Get-StudentHistory {
    <#
    .SYNOPSIS
        Uitgevoerde acties op de accounts van één leerling, uit de audit, nieuwste eerst. Previews tellen niet mee. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER InternalNumber
        Internnummer van de leerling.
    .PARAMETER Last
        Hoogstens zoveel acties (standaard 200).
    .EXAMPLE
        Get-StudentHistory -Database $db -InternalNumber 1001 | Format-Table Timestamp, Provider, Operation, Status
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.StudentHistory')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$InternalNumber,

        [ValidateRange(1, 1000)]
        [int]$Last = 200
    )

    # De audit bewaart geen klassen. Enkel bij een jaarovergang via de mapping kent promotions de oude en de nieuwe klas van dezelfde run.
    Invoke-StateQuery -Database $Database -Parameters @{ id = $InternalNumber; last = $Last } -Query @'
SELECT a.timestamp, a.provider, a.operation, a.status, a.message, a.run_id, r.kind, p.from_class, p.to_class
FROM audit a
JOIN runs r ON r.run_id = a.run_id
LEFT JOIN promotions p ON p.run_id = a.run_id AND p.internal_number = a.target AND p.status = 'Promoted' AND a.operation = 'MoveClass'
WHERE a.target = @id AND a.operation <> 'EnsureClass' AND r.what_if = 0
ORDER BY a.id DESC LIMIT @last;
'@ | ForEach-Object {
        [pscustomobject]@{
            PSTypeName = 'Leerlingenbeheer.StudentHistory'
            Timestamp  = [datetime]::Parse($_.timestamp, $null, 'RoundtripKind')
            Provider   = $_.provider
            Operation  = $_.operation
            Status     = $_.status
            Message    = $_.message
            RunId      = $_.run_id
            Kind       = $_.kind
            FromClass  = $_.from_class
            ToClass    = $_.to_class
        }
    }
}
