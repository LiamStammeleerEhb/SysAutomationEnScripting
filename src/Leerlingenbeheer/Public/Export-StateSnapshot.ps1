function Export-StateSnapshot {
    <#
    .SYNOPSIS
        Schrijft de actieve leerlingen uit de state als leerlingenlijst (rollback-bestand). Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Path
        Doel-CSV (;-gescheiden, UTF-8). Mag nog niet bestaan.
    .PARAMETER ColumnMap
        Kolommap uit de schoolconfig; de eerste naam per veld wordt de kolomkop, zodat Import-StudentList het terugleest.
    .EXAMPLE
        Export-StateSnapshot -Database ./data/state.sqlite -Path ./out/rollback.csv -ColumnMap $config.ColumnMap
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([IO.FileInfo])]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$Path,

        [hashtable]$ColumnMap = @{}
    )

    if (Test-Path $Path) { throw "Rollback-bestand '$Path' bestaat al." }

    $map = Get-DefaultColumnMap
    foreach ($field in $ColumnMap.Keys) { $map[$field] = @($ColumnMap[$field]) + $map[$field] }
    $fields = 'InternalNumber', 'FirstName', 'LastName', 'ClassCode', 'GroupCode', 'BirthDate'
    $columns = foreach ($f in $fields) { @{ n = @($map[$f])[0]; e = $f } }

    $students = @(Get-StateStudent -Database $Database -Status Active)
    if (-not $PSCmdlet.ShouldProcess($Path, "Momentopname van $($students.Count) leerling(en) schrijven")) { return }

    $dir = Split-Path $Path -Parent
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    $students |
        Select-Object InternalNumber, FirstName, LastName, ClassCode, GroupCode,
        @{ n = 'BirthDate'; e = { if ($_.BirthDate) { $_.BirthDate.ToString('yyyy-MM-dd') } else { '' } } } |
        Select-Object $columns |
        Export-Csv -Path $Path -Delimiter ';' -Encoding utf8 -NoTypeInformation -UseQuotes AsNeeded
    Get-Item $Path
}
