function Import-ClassChoiceList {
    <#
    .SYNOPSIS
        Leest een keuzelijst (CSV: internnummer + klas volgend schooljaar, of BLIJVER, ONZEKER, UITSCHRIJVEN). Zie docs/functions.md.
    .PARAMETER Path
        CSV met kolommen Internnummer en Klas (zelfde aliassen als Import-StudentList); ; of , als scheidingsteken.
    .PARAMETER ColumnMap
        Kolommap uit de schoolconfig; enkel InternalNumber en ClassCode worden gebruikt.
    .EXAMPLE
        $keuzes = Import-ClassChoiceList -Path ./in/keuzes.csv -ColumnMap $config.ColumnMap
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.ClassChoice')]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path $_ -PathType Leaf })]
        [string]$Path,

        [hashtable]$ColumnMap = @{}
    )

    $list = Import-ListFile -Path $Path -Field InternalNumber, ClassCode -ColumnMap $ColumnMap
    if (-not $list) { return }
    foreach ($f in 'InternalNumber', 'ClassCode') {
        if (-not $list.Columns[$f]) { throw "Keuzelijst '$Path' heeft geen kolom $(@{ InternalNumber = 'Internnummer'; ClassCode = 'Klas' }[$f])." }
    }

    $choices = [ordered]@{}
    $line = 1
    foreach ($row in $list.Rows) {
        $line++
        $id = "$($row.($list.Columns.InternalNumber))".Trim()
        $class = (ConvertTo-NormalizedText "$($row.($list.Columns.ClassCode))").ToUpperInvariant() -replace ' ', ''
        if (-not $id -and -not $class) { continue }
        if (-not $id -or -not $class) { throw "Keuzelijst '$Path' regel ${line}: internnummer en klas zijn verplicht." }
        if ($choices.Contains($id) -and $choices[$id] -ne $class) {
            throw "Keuzelijst '$Path': internnummer '$id' heeft twee klassen ($($choices[$id]), $class)."
        }
        $choices[$id] = $class
    }

    foreach ($id in $choices.Keys) {
        [pscustomobject]@{
            PSTypeName     = 'Leerlingenbeheer.ClassChoice'
            InternalNumber = $id
            ClassCode      = $choices[$id]
        }
    }
}
