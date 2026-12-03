Set-StrictMode -Version Latest

# Volgorde: Private -> State -> Providers -> Public. Elk bestand bevat één functie met dezelfde naam.
$folders = 'Private', 'State', 'Providers', 'Public'
foreach ($folder in $folders) {
    $path = Join-Path $PSScriptRoot $folder
    if (-not (Test-Path $path)) { continue }
    Get-ChildItem -Path $path -Filter '*.ps1' -Recurse | ForEach-Object { . $_.FullName }
}

# Export wordt gestuurd door FunctionsToExport in het manifest.
