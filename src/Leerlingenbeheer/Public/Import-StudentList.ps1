function Import-StudentList {
    <#
    .SYNOPSIS
        Leest een CSV- of Excel-lijst in en geeft genormaliseerde leerlingobjecten terug. Zie docs/functions.md.
    .PARAMETER Path
        Leerlingenlijst (.csv of .xlsx).
    .EXAMPLE
        Import-StudentList -Path ./in/lijst.csv -ColumnMap $config.ColumnMap -ErrorVariable fouten
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.Student')]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path $_ -PathType Leaf })]
        [string]$Path,

        # Extra kolomnamen per veld, bv. @{ ClassCode = 'Klas 2026' }. Aanvulling op de standaardmapping.
        [hashtable]$ColumnMap = @{},

        # Enkel CSV. Leeg = automatisch (';' of ',').
        [string]$Delimiter
    )

    $rows = switch -Regex ([IO.Path]::GetExtension($Path)) {
        '^\.csv$' { Read-CsvFile -Path $Path -Delimiter $Delimiter }
        '^\.xlsx$' { Import-Excel -Path $Path }
        default { throw "Bestandstype niet ondersteund: '$Path' (enkel .csv of .xlsx)." }
    }
    if (-not $rows) { return }

    # Veld -> effectieve kolomnaam in dit bestand.
    $map = Get-DefaultColumnMap
    foreach ($field in $ColumnMap.Keys) { $map[$field] = @($ColumnMap[$field]) + $map[$field] }
    $columns = @($rows)[0].PSObject.Properties.Name
    $resolved = @{}
    foreach ($field in $map.Keys) {
        $match = $map[$field] | Where-Object { $columns -contains $_ } | Select-Object -First 1
        if ($match) { $resolved[$field] = $columns | Where-Object { $_ -eq $match } | Select-Object -First 1 }
    }
    $required = 'FirstName', 'LastName', 'ClassCode'
    $missing = $required | Where-Object { -not $resolved.ContainsKey($_) }
    if ($missing) { throw "Verplichte kolommen niet gevonden in '$Path': $((Get-FieldLabel $missing) -join ', ')." }

    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $rowNumber = 1   # rij 1 = header
    foreach ($row in $rows) {
        $rowNumber++
        $params = @{}
        foreach ($field in $resolved.Keys) {
            $value = $row.($resolved[$field])
            if ($null -ne $value -and "$value".Trim() -ne '') { $params[$field] = $value }
        }
        if ($params.ContainsKey('BirthDate') -and $params.BirthDate -isnot [datetime]) {
            $parsed = [datetime]::MinValue
            $formats = 'dd/MM/yyyy', 'd/M/yyyy', 'yyyy-MM-dd', 'dd-MM-yyyy'
            if ([datetime]::TryParseExact("$($params.BirthDate)".Trim(), [string[]]$formats,
                    [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$parsed)) {
                $params.BirthDate = $parsed
            }
            else {
                Write-Warning "Rij ${rowNumber}: ongeldige geboortedatum '$($params.BirthDate)', genegeerd."
                $params.Remove('BirthDate')
            }
        }

        $empty = $required | Where-Object { -not $params.ContainsKey($_) }
        if ($empty) {
            Write-Error -Message "Rij ${rowNumber}: lege verplichte velden: $((Get-FieldLabel $empty) -join ', ')." -TargetObject $row -Category InvalidData
            continue
        }

        if ("$($params['InternalNumber'])".Trim() -match '\s') {
            Write-Error -Message "Rij ${rowNumber}: internnummer '$("$($params.InternalNumber)".Trim())' bevat een spatie." -TargetObject $row -Category InvalidData
            continue
        }

        $username = "$($params['Username'])".Trim()
        $params.Remove('Username')
        try {
            $student = New-Student @params -ErrorAction Stop
        }
        catch {
            Write-Error -Message "Rij ${rowNumber}: $($_.Exception.Message)" -TargetObject $row -Category InvalidData
            continue
        }

        if ($student.InternalNumber -and -not $seen.Add($student.InternalNumber)) {
            Write-Warning "Rij ${rowNumber}: internnummer '$($student.InternalNumber)' komt dubbel voor, overgeslagen."
            continue
        }
        # Voor Resolve-StudentIdentity: het nummer hierboven komt uit de lijst en is nog niet ons eigen nummer.
        $student | Add-Member -NotePropertyMembers ([ordered]@{ RowNumber = $rowNumber; Username = $username })
        $student
    }
}
