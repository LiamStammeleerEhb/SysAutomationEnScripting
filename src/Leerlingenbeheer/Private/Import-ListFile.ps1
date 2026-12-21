function Import-ListFile {
    <#
    .SYNOPSIS
        Leest een eenvoudige CSV (; of , als scheidingsteken) en zoekt per gevraagd veld de kolom via ColumnMap + standaardaliassen.
        Geeft @{ Rows; Columns } terug; Columns[veld] = kolomnaam of $null. Leeg bestand = $null.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string[]]$Field,

        [hashtable]$ColumnMap = @{}
    )

    $rows = @(Read-CsvFile -Path $Path)
    if (-not $rows) { return $null }

    $defaults = Get-DefaultColumnMap
    $columns = @{}
    foreach ($f in $Field) {
        $names = @($ColumnMap[$f]) + $defaults[$f] | Where-Object { $_ }
        $columns[$f] = $rows[0].PSObject.Properties.Name | Where-Object { $_.Trim() -in $names } | Select-Object -First 1
    }
    @{ Rows = $rows; Columns = $columns }
}
