function Initialize-StateDatabase {
    <#
    .SYNOPSIS
        Maakt de state-database aan of migreert ze naar de laatste versie. Idempotent. Zie docs/functions.md.
    .PARAMETER Path
        Pad naar het SQLite-bestand; map en bestand worden aangemaakt indien nodig.
    .EXAMPLE
        $db = Initialize-StateDatabase -Path ./data/state.sqlite
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $directory = Split-Path -Path $Path -Parent
    if ($directory -and -not (Test-Path $directory)) { New-Item -ItemType Directory -Path $directory | Out-Null }

    $current = [int](Invoke-StateQuery -Database $Path -Query 'PRAGMA user_version' |
            Select-Object -ExpandProperty user_version)

    $migrations = Get-ChildItem -Path (Join-Path $PSScriptRoot 'Sql') -Filter '*.sql' | Sort-Object Name
    # Een bestaande database eerst kopiëren: migratie 005 vervangt de sleutels van alle leerlingen.
    if ($current -and $current -lt [int]$migrations[-1].Name.Substring(0, 3)) {
        $backup = "$Path.v$current.bak"
        if (-not (Test-Path -LiteralPath $backup)) {
            (New-ProtectedFile -Path $backup).Dispose()
            try { Invoke-StateQuery -Database $Path -Query 'VACUUM INTO @backup' -Parameters @{ backup = (Resolve-Path -LiteralPath $backup).ProviderPath } | Out-Null }
            catch { Remove-Item -LiteralPath $backup -Force; throw }
        }
    }

    foreach ($migration in $migrations) {
        if ($migration.Name -notmatch '^(\d{3})-') { throw "Ongeldige migratienaam '$($migration.Name)'." }
        $version = [int]$Matches[1]
        if ($version -le $current) { continue }

        Write-Verbose "State-database: migratie $($migration.Name)"
        $sql = Get-Content -Path $migration.FullName -Raw
        # Eén verbinding: faalt een statement, dan wordt de open transactie teruggedraaid bij het sluiten.
        Invoke-StateQuery -Database $Path -Query "BEGIN; $sql; PRAGMA user_version = $version; COMMIT;" | Out-Null
        $current = $version
    }
    $Path
}
