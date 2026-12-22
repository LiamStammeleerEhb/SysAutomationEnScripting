function Get-ExtensionType {
    <#
    .SYNOPSIS
        Soorten extensies in de map providers, met de instellingen die elk manifest beschrijft. Leest enkel manifesten, voert niets uit. Zie docs/functions.md.
    .PARAMETER ProviderPath
        Map met extensies: per soort een module <Type>/<Type>.psd1. Standaard de map providers van het project.
    .EXAMPLE
        Get-ExtensionType | Select-Object Type, Label, Error
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.ExtensionType')]
    param([string]$ProviderPath = "$PSScriptRoot/../../../providers")

    foreach ($folder in Get-ChildItem -LiteralPath $ProviderPath -Directory -ErrorAction Ignore | Sort-Object Name) {
        $type = $folder.Name
        $manifest = Join-Path $folder.FullName "$type.psd1"
        if ($type -notmatch '^[A-Za-z][A-Za-z0-9]*$' -or -not (Test-Path -LiteralPath $manifest)) { continue }
        $result = [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ExtensionType'; Type = $type; Label = $type; Description = ''; Settings = @(); Described = $false; Error = $null }
        try {
            $data = Import-PowerShellDataFile -LiteralPath $manifest -ErrorAction Stop
            $result.Description = "$($data['Description'])"
            $about = if ($data['PrivateData']) { $data.PrivateData['Leerlingenbeheer'] }
            if ($about) {
                if ($about['Label']) { $result.Label = "$($about.Label)" }
                if ($about['Description']) { $result.Description = "$($about.Description)" }
                $result.Settings = @(foreach ($s in $about['Settings']) {
                        $kind = if ($s['Kind']) { $s.Kind } else { 'Text' }
                        if ("$($s['Name'])" -notmatch '^[A-Za-z][A-Za-z0-9]*$' -or $s.Name -in 'Enabled', 'Type') { throw "ongeldige naam '$($s['Name'])' bij Settings." }
                        if ($kind -notin 'Text', 'File', 'Choice', 'Boolean', 'Map', 'Secret') { throw "'$($s.Name)' heeft onbekend soort '$kind'." }
                        if ($kind -eq 'Choice' -and -not $s['Options']) { throw "'$($s.Name)' heeft geen Options." }
                        if ($kind -eq 'Map' -and -not $s['Fields']) { throw "'$($s.Name)' heeft geen Fields." }
                        if ($kind -eq 'File' -and "$($s['Extension'])" -notmatch '^\.[A-Za-z0-9]+$') { throw "'$($s.Name)' heeft geen geldige Extension." }
                        @{
                            Name = $s.Name; Label = $(if ($s['Label']) { $s.Label } else { $s.Name }); Kind = $kind; Required = [bool]$s['Required']
                            Group = "$($s['Group'])"; Default = $s['Default']; Help = "$($s['Help'])"; Options = @($s['Options']); Fields = @($s['Fields']); Extension = $s['Extension']
                        }
                    })
                $result.Described = $true
            }
        }
        catch { $result.Error = "Manifest van '$type' is niet bruikbaar: $($_.Exception.Message)" }
        $result
    }
}
