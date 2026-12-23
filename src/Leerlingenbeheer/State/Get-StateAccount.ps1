function Get-StateAccount {
    <#
    .SYNOPSIS
        Leest geregistreerde accounts. Zelfde vorm als provider-GetState (+ Provider, UpdatedAt). Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Provider
        Enkel accounts van deze provider.
    .PARAMETER InternalNumber
        Enkel accounts van deze leerling.
    .EXAMPLE
        Get-StateAccount -Database $db -Provider Smartschool | Where-Object -Not Enabled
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
                ExternalId     = $_.external_id   # ID op het platform; $null = nog niet gekend
                Username       = $_.username
                ClassCode      = $_.class_code
                Enabled        = [bool]$_.enabled
                UpdatedAt      = [datetime]::Parse($_.updated_at, $null, 'RoundtripKind')
            }
        }
}
