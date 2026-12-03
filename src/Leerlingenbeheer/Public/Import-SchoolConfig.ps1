function Import-SchoolConfig {
    <#
    .SYNOPSIS
        Leest en valideert een schoolconfiguratie (.psd1). Zie docs/functions.md.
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
