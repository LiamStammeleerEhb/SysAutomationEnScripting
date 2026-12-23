function Get-StateStudent {
    <#
    .SYNOPSIS
        Leest leerlingen uit de state-database als Student-objecten (+ Status, UpdatedAt). Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER InternalNumber
        Enkel deze leerling.
    .PARAMETER Status
        Enkel Active of Left.
    .EXAMPLE
        Get-StateStudent -Database $db -Status Active | Group-Object ClassCode
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.Student')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [string]$InternalNumber,

        [ValidateSet('Active', 'Left')]
        [string]$Status
    )

    $where = @()
    $parameters = @{}
    if ($InternalNumber) { $where += 'students.internal_number = @id'; $parameters.id = $InternalNumber }
    if ($Status) { $where += 'status = @status'; $parameters.status = $Status }
    $filter = if ($where) { 'WHERE ' + ($where -join ' AND ') } else { '' }

    Invoke-StateQuery -Database $Database -Parameters $parameters -Query "SELECT students.*, l.external_id AS list_number FROM students LEFT JOIN student_ids l ON l.source = 'Lijst' AND l.internal_number = students.internal_number $filter ORDER BY students.internal_number" |
        ForEach-Object {
            [pscustomobject]@{
                PSTypeName     = 'Leerlingenbeheer.Student'
                InternalNumber = $_.internal_number
                FirstName      = $_.first_name
                LastName       = $_.last_name
                ClassCode      = $_.class_code
                GroupCode      = $_.group_code
                BirthDate      = if ($_.birth_date) { [datetime]::ParseExact($_.birth_date, 'yyyy-MM-dd', $null) } else { $null }
                Status         = $_.status
                ListNumber     = $_.list_number   # nummer in de leerlingenlijst, als die er een heeft
                UpdatedAt      = [datetime]::Parse($_.updated_at, $null, 'RoundtripKind')
            }
        }
}
