function Get-Extension {
    <#
    .SYNOPSIS
        Alle platformen: extensies (webinterface of school.psd1) en ingebouwde providers, zonder waarden van geheimen. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER ConfigPath
        Pad naar de schoolconfig (.psd1).
    .PARAMETER Name
        Enkel dit platform.
    .PARAMETER ProviderPath
        Map met extensies; standaard de map providers van het project.
    .EXAMPLE
        Get-Extension -Database $db -ConfigPath ./config/school.psd1 | Format-Table Name, Type, Enabled, Source
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.Extension')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$ConfigPath,

        [string]$Name,

        [string]$ProviderPath = "$PSScriptRoot/../../../providers"
    )

    $types = @(Get-ExtensionType -ProviderPath $ProviderPath)
    $config = (Import-SchoolConfig -Path $ConfigPath).Providers
    $stored = @{}
    foreach ($row in Get-StateExtension -Database $Database) { $stored[$row.Name] = $row }
    $secrets = @(Invoke-StateQuery -Database $Database -Query 'SELECT provider, key, updated_at, updated_by FROM secrets')
    $used = @(Invoke-StateQuery -Database $Database -Query 'SELECT provider FROM accounts UNION SELECT provider FROM audit' | ForEach-Object { $_.provider })

    foreach ($key in @($config.Keys) + @($stored.Keys) | Sort-Object -Unique) {
        if ($PSBoundParameters.ContainsKey('Name') -and $key -ne $Name) { continue }
        $block = $config[$key]
        $row = $stored[$key]
        $type = if ($row) { $row.Type } elseif ($block['Type']) { "$($block.Type)" } else { $key }
        $isBuiltin = [bool](Get-Command -Name "New-${type}Provider" -CommandType Function -ErrorAction Ignore | Where-Object ModuleName -EQ 'Leerlingenbeheer')
        $definition = if (-not $isBuiltin) { $types | Where-Object Type -EQ $type }
        $settings = @{}
        if ($row) { $settings = $row.Settings }
        else { foreach ($k in $block.Keys) { if ($k -notin 'Enabled', 'Type') { $settings[$k] = $block[$k] } } }
        # Nooit een geheim tonen, ook niet als het leesbaar in de config staat.
        $secretKeys = @(Get-SecretDefinition -Type $type -ExtensionType $definition)
        foreach ($k in @($settings.Keys)) { if ($k -in @($secretKeys | ForEach-Object { $_.Name }) -or $k -match 'password|secret|accesscode|credential|token|apikey') { $settings.Remove($k) } }

        $fileField = if ($definition) { $definition.Settings | Where-Object Kind -EQ 'File' | Select-Object -First 1 }
        $file = if ($fileField -and $settings[$fileField.Name]) {
            # Zelfde regel als de extensie: relatief = vanaf de projectmap.
            [IO.Path]::GetFullPath("$($settings[$fileField.Name])", [IO.Path]::GetFullPath("$PSScriptRoot/../../.."))
        }
        [pscustomobject]@{
            PSTypeName = 'Leerlingenbeheer.Extension'
            Name       = if ($row) { $row.Name } else { $key }
            Type       = $type
            TypeLabel  = if ($definition) { $definition.Label } else { $type }
            Source     = if ($isBuiltin) { 'Builtin' } elseif ($row) { 'Database' } else { 'Config' }
            InConfig   = [bool]$block
            Enabled    = if ($row) { $row.Enabled } else { $block.Enabled }
            Settings   = $settings
            Secrets    = @(foreach ($s in $secretKeys) {
                    $saved = $secrets | Where-Object { $_.provider -eq $key -and $_.key -eq $s.Name }
                    [pscustomobject]@{
                        Key = $s.Name; Label = $s.Label; IsSet = [bool]$saved
                        UpdatedAt = if ($saved) { [datetime]::Parse($saved.updated_at, $null, 'RoundtripKind') }
                        UpdatedBy = if ($saved) { $saved.updated_by }
                        # Zonder bewaard geheim: staat het in school.psd1 of in een omgevingsvariabele?
                        Fallback  = if ($block -and $block[$s.Name]) { 'school.psd1' } elseif ($s['Variable'] -and [Environment]::GetEnvironmentVariable($s.Variable)) { $s.Variable }
                    }
                })
            File       = $file
            Editable   = [bool]($definition -and $definition.Described -and -not $definition.Error)
            HasHistory = $key -in $used
            Error      = if ($isBuiltin) { $null } elseif (-not $definition) { "Soort '$type' staat niet in de map providers." } else { $definition.Error }
        }
    }
}
