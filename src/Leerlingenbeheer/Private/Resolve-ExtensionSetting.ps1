function Resolve-ExtensionSetting {
    <#
    .SYNOPSIS
        Controleert ingevulde instellingen tegen de beschrijving van de extensie en geeft de te bewaren instellingen terug. Fout = exception voor de gebruiker.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] $ExtensionType,
        [Parameter(Mandatory)] [hashtable]$Settings,
        # Huidige instellingen: wat de beschrijving niet kent blijft staan, en een ongewijzigde bestandsnaam houdt zijn map.
        [hashtable]$Current = @{}
    )

    $known = @($ExtensionType.Settings | ForEach-Object { $_.Name })
    foreach ($key in $Settings.Keys) { if ($key -notin $known) { throw "Onbekende instelling '$key'." } }
    $result = @{}
    foreach ($key in $Current.Keys) { if ($key -notin $known) { $result[$key] = $Current[$key] } }

    foreach ($field in $ExtensionType.Settings) {
        $name = $field.Name
        $label = $field.Label
        $value = $Settings[$name]
        if ($field.Kind -eq 'Secret') {
            if ($null -ne $value) { throw "'$label' is een geheim en hoort niet bij de gewone instellingen." }
            continue
        }
        if ($field.Kind -eq 'Boolean') { $result[$name] = [bool]$value; continue }
        if ($field.Kind -eq 'Map') {
            $map = @{}
            foreach ($key in @(if ($value) { $value.Keys })) {
                if ($key -notin $field.Fields.Name) { throw "${label}: onbekend veld '$key'." }
                $text = "$($value[$key])".Trim()
                if ($text -match '[\x00-\x1F\x7F]' -or $text.Length -gt 100) { throw "${label}: '$key' bevat ongeldige tekens of is langer dan 100 tekens." }
                # Standaardnaam niet bewaren: zo volgt ze de extensie.
                if ($text -and $text -cne ($field.Fields | Where-Object Name -EQ $key).Default) { $map[$key] = $text }
            }
            if ($map.Count) { $result[$name] = $map }
            continue
        }

        $text = "$value"
        if ($field.Kind -ne 'Choice') { $text = $text.Trim() }   # een tab is een geldige keuze
        if (-not $text) {
            if ($field.Required) { throw "Vul '$label' in." }
            continue
        }
        switch ($field.Kind) {
            'Choice' { if ($text -cnotin @($field.Options.Value) -and $text -cne "$($Current[$name])") { throw "${label}: kies een waarde uit de lijst." } }
            'File' {
                if ($Current[$name] -and $text -in "$($Current[$name])", [IO.Path]::GetFileName("$($Current[$name])")) { $text = "$($Current[$name])"; break }
                if ([IO.Path]::GetExtension($text) -ne $field.Extension) { $text += $field.Extension }
                # Eigen map: een extensie kan zo nooit een wachtwoord- of rollbackbestand in out/ raken.
                if ($text -notmatch '\A[A-Za-z0-9][A-Za-z0-9 ._-]{0,99}\z' -or $text -match '(?i)\A(con|prn|aux|nul|com\d|lpt\d)[ .]') {
                    throw "${label}: gebruik enkel letters zonder accent, cijfers, spaties en . _ - (geen map)."
                }
                $text = "./out/extensies/$text"
            }
            default { if ($text -match '[\x00-\x1F\x7F]' -or $text.Length -gt 500) { throw "${label}: ongeldige tekens of langer dan 500 tekens." } }
        }
        $result[$name] = $text
    }
    $result
}
