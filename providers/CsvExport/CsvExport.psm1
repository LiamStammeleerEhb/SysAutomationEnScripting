Set-StrictMode -Version Latest

# Veld -> kolomkop, in de volgorde van het bestand. Koppen zijn per platform aan te passen (Columns).
$script:DefaultColumns = [ordered]@{
    InternalNumber = 'Internnummer'
    Username       = 'Gebruikersnaam'
    LastName       = 'Naam'
    FirstName      = 'Voornaam'
    ClassCode      = 'Klas'
    Status         = 'Status'
}
$script:Active = 'Actief'
$script:Inactive = 'Inactief'

function Read-ExportFile {
    # Internnummer -> rij (veldnamen als sleutels). Bestand bestaat nog niet = leeg.
    param([hashtable]$Context)

    $rows = [ordered]@{}
    if (-not [IO.File]::Exists($Context.Path)) { return $rows }
    try { $text = [IO.File]::ReadAllText($Context.Path, [Text.UTF8Encoding]::new($false, $true)) }
    catch [Text.DecoderFallbackException] { throw "'$($Context.Path)' is geen UTF-8 (bewaard vanuit Excel?); niet overschreven." }
    if ([string]::IsNullOrWhiteSpace($text)) { return $rows }

    $header = @(($text -split '\r?\n', 2)[0] | ConvertFrom-Csv -Delimiter $Context.Delimiter -Header ([string[]](1..50)) |
            ForEach-Object { $_.PSObject.Properties.Value })
    $missing = @($Context.Columns.Values | Where-Object { $_ -notin $header })
    if ($missing) { throw "'$($Context.Path)' mist kolom(men) $($missing -join ', '); niet overschreven. Is dit het juiste bestand en scheidingsteken?" }

    foreach ($line in $text | ConvertFrom-Csv -Delimiter $Context.Delimiter) {
        $row = @{}
        foreach ($field in $Context.Columns.Keys) { $row[$field] = "$($line.($Context.Columns[$field]))" }
        $rows[$row.InternalNumber] = $row
    }
    $rows
}

function Write-ExportFile {
    # Eerst volledig naar een tijdelijk bestand, dan vervangen: een crash laat nooit een halve lijst achter.
    param([hashtable]$Context, [Collections.IDictionary]$Rows)

    $lines = $Rows.Values | Sort-Object { $_.ClassCode }, { $_.LastName }, { $_.FirstName }, { $_.InternalNumber } | ForEach-Object {
        $line = [ordered]@{}
        foreach ($field in $Context.Columns.Keys) { $line[$Context.Columns[$field]] = $_[$field] }
        [pscustomobject]$line
    } | ConvertTo-Csv -Delimiter $Context.Delimiter -UseQuotes AsNeeded

    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Context.Path)) | Out-Null
    $temp = "$($Context.Path).tmp"
    try {
        # Met BOM: anders toont Excel op Windows namen met accenten verminkt.
        [IO.File]::WriteAllText($temp, (($lines -join "`r`n") + "`r`n"), [Text.UTF8Encoding]::new($true))
        [IO.File]::Move($temp, $Context.Path, $true)
    }
    finally { [IO.File]::Delete($temp) }
}

function Edit-ExportRow {
    # Past één bestaande rij aan.
    param([hashtable]$Context, [string]$InternalNumber, [hashtable]$Change)

    $rows = Read-ExportFile $Context
    if (-not $rows.Contains($InternalNumber)) { throw "Leerling '$InternalNumber' staat niet in '$($Context.Path)'." }
    foreach ($field in $Change.Keys) { $rows[$InternalNumber][$field] = $Change[$field] }
    Write-ExportFile $Context $rows
}

function New-CsvExportProvider {
    <#
    .SYNOPSIS
        Provider voor een platform zonder API: houdt één CSV bij met alle leerlingen, om zelf op te laden. Zie docs/functions.md.
    .PARAMETER Settings
        Providerblok uit de schoolconfig: Path (verplicht), Delimiter, Columns.
    .EXAMPLE
        New-CsvExportProvider -Settings @{ Path = './out/bibliotheek.csv' }
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een providerobject; wijzigingen lopen via Invoke-ProviderOperation.')]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Settings
    )

    if (-not "$($Settings['Path'])".Trim()) { throw "CsvExport: 'Path' ontbreekt in de config." }
    $delimiter = if ($Settings['Delimiter']) { "$($Settings['Delimiter'])" } else { ';' }
    if ($delimiter.Length -ne 1) { throw "CsvExport: 'Delimiter' moet één teken zijn." }

    $columns = [ordered]@{}
    foreach ($field in $script:DefaultColumns.Keys) { $columns[$field] = $script:DefaultColumns[$field] }
    if ($Settings['Columns']) {
        foreach ($field in $Settings['Columns'].Keys) {
            if (-not $columns.Contains($field)) { throw "CsvExport: onbekend veld '$field' in 'Columns'. Mogelijk: $($columns.Keys -join ', ')." }
            if (-not "$($Settings['Columns'][$field])".Trim()) { throw "CsvExport: lege kolomnaam voor '$field'." }
            $columns[$field] = "$($Settings['Columns'][$field])".Trim()
        }
    }
    if (@($columns.Values | Sort-Object -Unique).Count -ne $columns.Count) { throw "CsvExport: 'Columns' bevat een dubbele kolomnaam." }

    $context = @{
        # Relatief = vanaf de projectmap, niet de huidige map (een geplande taak start elders).
        Path      = [IO.Path]::GetFullPath("$($Settings['Path'])", [IO.Path]::GetFullPath("$PSScriptRoot/../.."))
        Delimiter = $delimiter
        Columns   = $columns
    }

    New-AccountProvider -Name 'CsvExport' -Context $context -NoEffectiveDate -NoPassword `
        -GetState {
            param($Context)
            foreach ($row in (Read-ExportFile $Context).Values) {
                [pscustomobject]@{
                    ExternalId     = $row.InternalNumber   # het bestand kent enkel ons nummer
                    InternalNumber = $row.InternalNumber
                    Username       = $row.Username
                    ClassCode      = $row.ClassCode
                    Enabled        = $row.Status -eq $script:Active
                }
            }
        } `
        -NewAccount {
            param($Context, $Student, $Username, [securestring]$Password, $EffectiveDate, $AccountId)
            $null = $Password, $EffectiveDate   # staan niet in het bestand
            $rows = Read-ExportFile $Context
            $id = if ($AccountId) { "$AccountId" } else { "$($Student.InternalNumber)" }
            # Nieuw voor ons maar het nummer staat er al bij een andere naam (bv. na een nieuwe database): niet overschrijven.
            if (-not $AccountId -and $rows.Contains($id) -and $rows[$id].Username -ne $Username) { throw "Internnummer '$id' staat al bij '$($rows[$id].Username)' in '$($Context.Path)'. Er is niets gewijzigd." }
            $rows[$id] = @{
                InternalNumber = $id
                Username       = $Username
                LastName       = $Student.LastName
                FirstName      = $Student.FirstName
                ClassCode      = $Student.ClassCode
                Status         = $script:Active
            }
            Write-ExportFile $Context $rows
            [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.AccountResult'; ExternalId = $id; Username = $Username; PasswordSet = $false }
        } `
        -DisableAccount {
            param($Context, $AccountId)
            Edit-ExportRow $Context $AccountId @{ Status = $script:Inactive }
        } `
        -MoveClass {
            param($Context, $AccountId, $ClassCode)
            Edit-ExportRow $Context $AccountId @{ ClassCode = $ClassCode }
        }
}

function Convert-CsvExportData {
    <#
    .SYNOPSIS
        Zet het bestaande bestand om naar nieuwe instellingen (naam, scheidingsteken, kolommen). Nog geen bestand = niets te doen.
    .EXAMPLE
        Convert-CsvExportData -OldSettings @{ Path = './out/a.csv' } -NewSettings @{ Path = './out/a.csv'; Delimiter = ',' }
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$OldSettings, [Parameter(Mandatory)] [hashtable]$NewSettings)

    $old = (New-CsvExportProvider -Settings $OldSettings).Context
    $new = (New-CsvExportProvider -Settings $NewSettings).Context
    if (-not [IO.File]::Exists($old.Path)) { return }
    Write-ExportFile $new (Read-ExportFile $old)
    if ($new.Path -ne $old.Path) { [IO.File]::Delete($old.Path) }
}

Export-ModuleMember -Function New-CsvExportProvider, Convert-CsvExportData
