function Get-StatePromotion {
    <#
    .SYNOPSIS
        Leest de doorschuifstatus per leerling (tabel promotions). Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER SchoolYear
        Enkel dit schooljaar (yyyy-yyyy).
    .PARAMETER Status
        Enkel deze status (Pending = wacht op een klaskeuze).
    .PARAMETER RunId
        Enkel rijen die laatst door deze run gezet zijn.
    .EXAMPLE
        Get-StatePromotion -Database $db -SchoolYear 2027-2028 -Status Pending | Format-Table InternalNumber, FromClass
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.StatePromotion')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [ValidatePattern('^\d{4}-\d{4}$')]
        [string]$SchoolYear,

        [ValidateSet('Pending', 'Promoted', 'Repeated', 'Graduated')]
        [string]$Status,

        [string]$RunId
    )

    $where = @()
    $parameters = @{}
    if ($SchoolYear) { $where += 'school_year = @year'; $parameters.year = $SchoolYear }
    if ($Status) { $where += 'status = @status'; $parameters.status = $Status }
    if ($RunId) { $where += 'run_id = @run'; $parameters.run = $RunId }
    $filter = if ($where) { 'WHERE ' + ($where -join ' AND ') } else { '' }

    Invoke-StateQuery -Database $Database -Parameters $parameters -Query "SELECT * FROM promotions $filter ORDER BY school_year, from_class, internal_number" |
        ForEach-Object {
            [pscustomobject]@{
                PSTypeName     = 'Leerlingenbeheer.StatePromotion'
                InternalNumber = $_.internal_number
                SchoolYear     = $_.school_year
                FromClass      = $_.from_class
                ToClass        = $_.to_class
                Status         = $_.status
                RunId          = $_.run_id
                UpdatedAt      = [datetime]::Parse($_.updated_at, $null, 'RoundtripKind')
            }
        }
}
