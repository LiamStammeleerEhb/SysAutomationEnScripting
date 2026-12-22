function Import-SchoolConfig {
    <#
    .SYNOPSIS
        Leest en valideert een schoolconfiguratie (.psd1). Zie docs/functions.md.
    .PARAMETER Path
        Pad naar de schoolconfig (.psd1), bv. config/school.psd1.
    .PARAMETER Database
        State-database: voegt de extensies en geheimen toe die via de webinterface beheerd worden. Zonder telt enkel het bestand.
    .PARAMETER SecretFor
        Leest enkel het geheim van dit platform, ook als het uit staat (Test-Extension). Standaard: van elk ingeschakeld platform.
    .PARAMETER ProviderPath
        Map met extensies; standaard de map providers van het project.
    .EXAMPLE
        $config = Import-SchoolConfig -Path ./config/school.psd1
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path $_ -PathType Leaf })]
        [string]$Path,

        [string]$Database,

        [string]$SecretFor,

        [string]$ProviderPath = "$PSScriptRoot/../../../providers"
    )

    $config = Import-PowerShellDataFile -Path $Path

    foreach ($key in 'SchoolName', 'Providers') {
        if (-not $config.ContainsKey($key)) {
            throw "Config '$Path' mist verplichte sleutel '$key'."
        }
    }

    foreach ($name in $config.Providers.Keys) {
        $provider = $config.Providers[$name]
        if ($provider -isnot [hashtable] -or $provider['Enabled'] -isnot [bool]) {
            throw "Provider '$name' in '$Path' moet een hashtable zijn met een booleaanse 'Enabled'."
        }
        # Type wordt ook een mapnaam (providers/<Type>), dus geen paden toelaten.
        if ($provider.ContainsKey('Type') -and "$($provider['Type'])" -notmatch '^[A-Za-z][A-Za-z0-9]*$') {
            throw "Provider '$name' in '$Path': 'Type' mag enkel letters en cijfers bevatten."
        }
    }

    # Klasmapping voor de jaarovergang: klas -> doel (string), mogelijke doelen (lijst) of $null (laatste jaar).
    if ($config.ContainsKey('ClassProgression')) {
        $progression = $config.ClassProgression
        if ($progression -isnot [hashtable]) { throw "ClassProgression in '$Path' moet een hashtable zijn." }
        foreach ($class in $progression.Keys) {
            if (-not "$class".Trim()) { throw "ClassProgression in '$Path' bevat een lege klas." }
            $targets = @($progression[$class] | Where-Object { $null -ne $_ })
            foreach ($t in $targets) {
                if ($t -isnot [string] -or -not $t.Trim()) { throw "ClassProgression '$class' in '$Path': doel moet een niet-lege klascode zijn." }
                if ($t.Trim() -eq "$class".Trim()) { throw "ClassProgression '$class' in '$Path' wijst naar zichzelf; gebruik blijvers." }
            }
            if (@($targets | Sort-Object -Unique).Count -ne $targets.Count) { throw "ClassProgression '$class' in '$Path' bevat een dubbel doel." }
        }
    }

    # Standaardwaarden aanvullen zonder expliciete waarden te overschrijven.
    $defaults = @{
        Username  = @{ Format = '{first}.{last}'; MaxLength = 20 }
        ColumnMap = @{}
    }
    foreach ($key in $defaults.Keys) {
        if (-not $config.ContainsKey($key)) { $config[$key] = $defaults[$key]; continue }
        if ($defaults[$key] -is [hashtable]) {
            foreach ($sub in $defaults[$key].Keys) {
                if (-not $config[$key].ContainsKey($sub)) { $config[$key][$sub] = $defaults[$key][$sub] }
            }
        }
    }

    if ($Database) {
        Initialize-StateDatabase -Path $Database | Out-Null
        $types = @(Get-ExtensionType -ProviderPath $ProviderPath)
        foreach ($extension in Get-StateExtension -Database $Database) {
            $block = @{ Enabled = $extension.Enabled; Type = $extension.Type }
            foreach ($key in $extension.Settings.Keys) { $block[$key] = $extension.Settings[$key] }
            # Een sleutel die enkel in school.psd1 staat en geen gewone instelling is (bv. een geheim), blijft gelden: Get-Extension neemt hem niet over.
            $old = $config.Providers[$extension.Name]
            if ($old) {
                $known = @($types | Where-Object Type -EQ $extension.Type | ForEach-Object { $_.Settings } | Where-Object { $_.Kind -ne 'Secret' } | ForEach-Object { $_.Name })
                foreach ($key in $old.Keys) { if (-not $block.ContainsKey($key) -and $key -notin $known) { $block[$key] = $old[$key] } }
            }
            $config.Providers[$extension.Name] = $block
        }
        $key = $null
        foreach ($row in Invoke-StateQuery -Database $Database -Query 'SELECT provider, key, value FROM secrets') {
            $block = $config.Providers[$row.provider]
            if (-not $block -or $(if ($SecretFor) { $row.provider -ne $SecretFor } else { -not $block.Enabled })) { continue }
            if (-not $key) { $key = Get-SecretKey -ConfigPath $Path }
            $block[$row.key] = Unprotect-Secret -Value $row.value -Key $key -Scope "$($row.provider)/$($row.key)"
        }
    }

    $config
}
