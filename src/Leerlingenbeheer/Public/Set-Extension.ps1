function Set-Extension {
    <#
    .SYNOPSIS
        Voegt een extensie toe of wijzigt ze (instellingen, aan of uit). Gaat voor op een blok met dezelfde naam in school.psd1. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER ConfigPath
        Pad naar de schoolconfig (.psd1).
    .PARAMETER Name
        Naam van het platform. Ligt vast: accounts en audit staan op deze naam.
    .PARAMETER Type
        Soort extensie (Get-ExtensionType); enkel om een nieuwe toe te voegen.
    .PARAMETER Settings
        Alle ingevulde instellingen, zoals het manifest ze beschrijft. Zonder blijven ze gelijk.
    .PARAMETER Enabled
        $true = doet mee met de volgende import. Zonder blijft het gelijk; een nieuwe extensie begint uitgeschakeld.
    .PARAMETER Initiator
        Wie de wijziging doet; komt in het logboek.
    .PARAMETER ProviderPath
        Map met extensies; standaard de map providers van het project.
    .EXAMPLE
        Set-Extension -Database $db -ConfigPath ./config/school.psd1 -Name Refter -Type CsvExport -Settings @{ Path = 'refter' }
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$ConfigPath,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Name,

        [string]$Type,

        [hashtable]$Settings,

        [Nullable[bool]]$Enabled,

        [string]$Initiator,

        [string]$ProviderPath = "$PSScriptRoot/../../../providers"
    )

    $Name = $Name.Trim()
    $common = @{ Database = $Database; ConfigPath = $ConfigPath; ProviderPath = $ProviderPath }
    $all = @(Get-Extension @common)
    $current = $all | Where-Object Name -EQ $Name
    $isNew = [bool]$Type
    if ($isNew) {
        if ($Name -notmatch '\A[A-Za-z0-9][A-Za-z0-9 _-]{0,39}\z') { throw 'De naam telt 1 tot 40 tekens: letters zonder accent, cijfers, spaties en _ -' }
        if ($current -or (Get-Command -Name "New-${Name}Provider" -CommandType Function -ErrorAction Ignore | Where-Object ModuleName -EQ 'Leerlingenbeheer')) { throw "Er bestaat al een platform '$Name'." }
        # Oude accounts zouden als bestaand tellen terwijl het nieuwe platform nog leeg is.
        $old = Invoke-StateQuery -Database $Database -Parameters @{ name = $Name } -Query 'SELECT 1 AS n FROM accounts WHERE provider = @name COLLATE NOCASE UNION SELECT 1 FROM audit WHERE provider = @name COLLATE NOCASE'
        if ($old) { throw "De naam '$Name' werd vroeger al gebruikt. Kies een andere naam." }
        $current = [pscustomobject]@{ Name = $Name; Type = $Type; Enabled = $false; Settings = @{}; Source = 'Database'; Secrets = @(); File = $null }
        if (-not $Settings) { $Settings = @{} }
    }
    elseif (-not $current) { throw "Extensie '$Name' bestaat niet." }
    elseif ($current.Source -eq 'Builtin') { throw "'$Name' is ingebouwd: wijzig de instellingen in school.psd1." }

    $next = @{ Name = $current.Name; Type = $current.Type; Settings = $current.Settings; Enabled = if ($null -ne $Enabled) { [bool]$Enabled } else { $current.Enabled } }
    $definition = Get-ExtensionType -ProviderPath $ProviderPath | Where-Object Type -EQ $next.Type
    # Uitzetten moet altijd kunnen, ook als de map van de extensie weg is.
    $mustCheck = $isNew -or $Settings -or $next.Enabled
    if ($mustCheck) {
        if (-not $definition) { throw "Soort '$($next.Type)' staat niet in de map providers." }
        if ($definition.Error) { throw $definition.Error }
        if ($Settings) {
            if (-not $definition.Described) { throw "Soort '$($next.Type)' beschrijft zijn instellingen niet; wijzig ze in school.psd1." }
            $next.Type = $definition.Type
            $next.Settings = Resolve-ExtensionSetting -ExtensionType $definition -Settings $Settings -Current $current.Settings
        }
        # De extensie controleert zelf mee (bv. dubbele kolomnamen); een geheim dat nog ontbreekt, telt hier niet als fout.
        $test = $next.Settings.Clone()
        foreach ($s in Get-SecretDefinition -Type $next.Type -ExtensionType $definition) {
            $test[$s.Name] = [Net.NetworkCredential]::new('', 'x').SecurePassword
            if ($next.Enabled -and $s.Required -and -not ($current.Secrets | Where-Object { $_.Key -eq $s.Name -and ($_.IsSet -or $_.Fallback) })) { throw "Vul eerst '$($s.Label)' in." }
        }
        $factory = Get-ProviderFactory -Type $next.Type -Name $Name -ProviderPath $ProviderPath
        & $factory -Settings $test | Out-Null
    }

    $root = [IO.Path]::GetFullPath("$PSScriptRoot/../../..")
    $newFile = $null
    foreach ($field in @(if ($Settings) { $definition.Settings | Where-Object Kind -EQ 'File' })) {
        if (-not $next.Settings[$field.Name]) { continue }
        $path = [IO.Path]::GetFullPath("$($next.Settings[$field.Name])", $root)
        if ($path -eq $current.File) { continue }
        $owner = $all | Where-Object { $_.Name -ne $Name -and $_.File -eq $path }
        if ($owner) { throw "Bestand '$([IO.Path]::GetFileName($path))' hoort al bij '$($owner[0].Name)'." }
        if ([IO.File]::Exists($path)) { throw "Bestand '$([IO.Path]::GetFileName($path))' bestaat al. Kies een andere naam." }
        $newFile = $path
    }

    $changes = @(
        if ($isNew) { 'toegevoegd' }
        elseif ($Settings) {
            foreach ($key in @($next.Settings.Keys) + @($current.Settings.Keys) | Sort-Object -Unique) {
                if ((ConvertTo-Json $next.Settings[$key] -Compress) -cne (ConvertTo-Json $current.Settings[$key] -Compress)) { "$key gewijzigd" }
            }
        }
        if ($next.Enabled -ne $current.Enabled) { if ($next.Enabled) { 'aangezet' } else { 'uitgezet' } }
    )
    if (-not $changes) { return }
    if (-not $PSCmdlet.ShouldProcess($Name, "Extensie: $($changes -join ', ')")) { return }

    # Slot: geen wijziging terwijl een uitvoering met de oude instellingen bezig is.
    $lock = Lock-StateDatabase -Database $Database
    try {
        $settingsChanged = $changes -match 'gewijzigd$'
        # Bestaande gegevens omzetten naar de nieuwe instellingen; mislukt dat, dan wordt er niets bewaard.
        $convert = if ($settingsChanged -and -not $isNew) { $factory.Module.ExportedFunctions["Convert-$($next.Type)Data"] }
        if ($convert) { & $convert -OldSettings $current.Settings -NewSettings $next.Settings }
        elseif ($newFile -and -not $isNew -and $current.File -and [IO.File]::Exists($current.File)) { throw "Deze extensie kan haar bestand niet omzetten; de bestandsnaam ligt vast." }
        try { Save-StateExtension -Database $Database -Extension $next -Action ($changes -join ', ') -Initiator $Initiator }
        catch {
            if ($convert) { & $convert -OldSettings $next.Settings -NewSettings $current.Settings }
            throw
        }
    }
    finally { $lock.Dispose() }
}
