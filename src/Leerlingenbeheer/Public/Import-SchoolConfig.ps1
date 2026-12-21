function Import-SchoolConfig {
    <#
    .SYNOPSIS
        Leest en valideert een schoolconfiguratie (.psd1). Zie docs/functions.md.
    .PARAMETER Path
        Pad naar de schoolconfig (.psd1), bv. config/school.psd1.
    .EXAMPLE
        $config = Import-SchoolConfig -Path ./config/school.psd1
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path $_ -PathType Leaf })]
        [string]$Path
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

    $config
}
