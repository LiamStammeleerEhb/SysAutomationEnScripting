function Get-StateAccount {
    <#
    .SYNOPSIS
        Leest geregistreerde accounts. Zelfde vorm als provider-GetState (+ Provider, UpdatedAt). Zie docs/functions.md.
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.Account')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [string]$Provider,

        [string]$InternalNumber
    )

    $where = @()
    $parameters = @{}
    if ($Provider) { $where += 'provider = @provider'; $parameters.provider = $Provider }
    if ($InternalNumber) { $where += 'internal_number = @id'; $parameters.id = $InternalNumber }
    $filter = if ($where) { 'WHERE ' + ($where -join ' AND ') } else { '' }

    Invoke-StateQuery -Database $Database -Parameters $parameters -Query "SELECT * FROM accounts $filter ORDER BY provider, internal_number" |
        ForEach-Object {
            [pscustomobject]@{
                PSTypeName     = 'Leerlingenbeheer.Account'
                Provider       = $_.provider
                InternalNumber = $_.internal_number
                Username       = $_.username
                ClassCode      = $_.class_code
                Enabled        = [bool]$_.enabled
                UpdatedAt      = [datetime]::Parse($_.updated_at, $null, 'RoundtripKind')
            }
        }
}
