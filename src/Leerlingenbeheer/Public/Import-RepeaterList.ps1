function Import-RepeaterList {
    <#
    .SYNOPSIS
        Leest een blijverslijst (CSV) en geeft de internnummers terug. Zie docs/functions.md.
    .PARAMETER Path
        CSV met een kolom Internnummer (zelfde aliassen als Import-StudentList); ; of , als scheidingsteken.
    .PARAMETER ColumnMap
        Kolommap uit de schoolconfig; enkel InternalNumber wordt gebruikt.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path $_ -PathType Leaf })]
        [string]$Path,

        [hashtable]$ColumnMap = @{}
    )

    $header = Get-Content -Path $Path -TotalCount 1 -Encoding utf8
    if (-not $header) { return }
    $delimiter = if (($header -split ';').Count -ge ($header -split ',').Count) { ';' } else { ',' }
    $rows = @(Import-Csv -Path $Path -Delimiter $delimiter -Encoding utf8)
    if (-not $rows) { return }

    $names = @($ColumnMap['InternalNumber']) + (Get-DefaultColumnMap).InternalNumber | Where-Object { $_ }
    $column = $rows[0].PSObject.Properties.Name | Where-Object { $_.Trim() -in $names } | Select-Object -First 1
    if (-not $column) { throw "Blijverslijst '$Path' heeft geen kolom Internnummer." }

    $rows | ForEach-Object { "$($_.$column)".Trim() } | Where-Object { $_ } | Sort-Object -Unique
}
