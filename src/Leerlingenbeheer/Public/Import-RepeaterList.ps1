function Import-RepeaterList {
    <#
    .SYNOPSIS
        Leest een blijverslijst (CSV) en geeft de internnummers terug. Zie docs/functions.md.
    .PARAMETER Path
        CSV met een kolom Internnummer (zelfde aliassen als Import-StudentList); ; of , als scheidingsteken.
    .PARAMETER ColumnMap
        Kolommap uit de schoolconfig; enkel InternalNumber wordt gebruikt.
    .EXAMPLE
        $blijvers = Import-RepeaterList -Path ./in/blijvers.csv -ColumnMap $config.ColumnMap
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path $_ -PathType Leaf })]
        [string]$Path,

        [hashtable]$ColumnMap = @{}
    )

    $list = Import-ListFile -Path $Path -Field InternalNumber -ColumnMap $ColumnMap
    if (-not $list) { return }
    $column = $list.Columns.InternalNumber
    if (-not $column) { throw "Blijverslijst '$Path' heeft geen kolom Internnummer." }

    $list.Rows | ForEach-Object { "$($_.$column)".Trim() } | Where-Object { $_ } | Sort-Object -Unique
}
