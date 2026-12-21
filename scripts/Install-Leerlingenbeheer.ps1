<#
.SYNOPSIS
    Zet Leerlingenbeheer klaar op een Windows-server met AD: modules, config, OU's, klassen en snelkoppeling. Toont eerst wat er ontbreekt en vraagt bevestiging.
    Opnieuw draaien mag altijd: wat al bestaat, blijft ongemoeid. Zie README.
.PARAMETER ConfigPath
    Schoolconfig (standaard config/school.psd1). Wordt enkel aangemaakt als ze nog niet bestaat.
.PARAMETER ShortcutPath
    Snelkoppeling naar de webinterface (standaard op het bureaublad, enkel op Windows).
.PARAMETER Force
    Niet om bevestiging vragen. Klassen uit de voorbeeldconfig worden dan enkel aangemaakt met -ExampleClasses.
.PARAMETER ExampleClasses
    Ook de klassen uit de voorbeeldconfig aanmaken, zonder het apart te vragen (lab of demo).
.EXAMPLE
    ./scripts/Install-Leerlingenbeheer.ps1 -WhatIf
#>
# Bewust zonder '#Requires -Version 7.2' en enkel ASCII: het script moet ook in Windows PowerShell 5.1 starten om te kunnen uitleggen wat er mis is.
[CmdletBinding(SupportsShouldProcess)]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactief installatiescript.')]
param(
    [string]$ConfigPath,
    [string]$ShortcutPath,
    [switch]$Force,
    [switch]$ExampleClasses
)

if ($PSVersionTable.PSVersion -lt [version]'7.2') {
    Write-Host "Dit is PowerShell $($PSVersionTable.PSVersion). Leerlingenbeheer heeft PowerShell 7.2 of hoger nodig." -ForegroundColor Red
    if (Get-Command pwsh -ErrorAction SilentlyContinue) { Write-Host "Typ dit in de plaats:  pwsh -NoExit -File `"$PSCommandPath`"" }
    else { Write-Host 'Installeer het eerst:  winget install --id Microsoft.PowerShell --source winget   (daarna een nieuw venster openen)' }
    exit 2
}

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$template = Join-Path $root 'config/school.example.psd1'
if (-not $ConfigPath) { $ConfigPath = Join-Path $root 'config/school.psd1' }
if (-not $ShortcutPath -and $IsWindows) { $ShortcutPath = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Leerlingenbeheer.lnk' }

function Test-ModuleAvailable {
    param([hashtable]$Module)
    [bool](Get-Module -Name $Module.Name -ListAvailable | Where-Object { $_.Version -ge [version]$Module.Minimum })
}

function Test-ADEntry {
    # $true als het object bestaat, $false als het niet bestaat. Andere fouten (geen verbinding, geen rechten) gaan door.
    param([scriptblock]$Lookup)
    try { & $Lookup | Out-Null; $true }
    catch {
        if ($_.Exception.GetType().Name -eq 'ADIdentityNotFoundException') { $false } else { throw }
    }
}

function Get-ConfigText {
    # Voorbeeldconfig met de gegevens van dit domein; enkel AD staat aan.
    param([string]$TemplatePath, [string]$DomainDN, [string]$DnsRoot)
    $text = (Get-Content -LiteralPath $TemplatePath -Raw).Replace('DC=school,DC=lan', $DomainDN).Replace('school.lan', $DnsRoot)
    $text = $text -replace '# ClassGroupFormat', 'ClassGroupFormat'
    $text -replace '((?:Smartschool|Graph)\s*= @\{\s+Enabled\s*= )\$true', '$1$false'
}

function Read-ConfigText {
    # Leest configtekst als data (voert niets uit).
    param([string]$Text)
    $file = New-TemporaryFile -WhatIf:$false
    try { Set-Content -LiteralPath $file -Value $Text -WhatIf:$false; Import-PowerShellDataFile -LiteralPath $file }
    finally { Remove-Item -LiteralPath $file -WhatIf:$false -Confirm:$false }
}

function Get-ClassCode {
    # Alle klassen uit de klasmapping: bronnen en doelen.
    param([hashtable]$Config)
    $map = $Config['ClassProgression']
    if (-not $map) { return }
    @($map.Keys) + @($map.Values | ForEach-Object { $_ }) | Where-Object { $_ } | Sort-Object -Unique
}

function Confirm-Answer {
    param([string]$Question)
    (Read-Host "$Question (j/n)") -match '^(j|ja|y|yes)$'
}

$steps = [Collections.Generic.List[object]]::new()
function Add-Step {
    param([string]$Action, [string]$Target, [scriptblock]$Run, $Data)   # Data wordt de parameter van Run
    $steps.Add([pscustomobject]@{ Action = $Action; Target = $Target; Run = $Run; Data = $Data })
}

# --- 1. Nagaan wat ontbreekt (wijzigt niets) ---
try {
    $modules = @(
        @{ Name = 'PSSQLite'; Minimum = '1.0'; Range = '*' }
        @{ Name = 'ImportExcel'; Minimum = '7.0'; Range = '*' }
        @{ Name = 'Pode'; Minimum = '2.10'; Range = '[2.10,3.0)' }
    )
    foreach ($module in $modules) {
        if (Test-ModuleAvailable $module) { continue }
        Add-Step 'Module installeren' $module.Name -Data $module -Run {
            param($m)
            # Het resultaat telt, niet de meldingen onderweg: Install-PSResource geeft ook fouten als de installatie lukt.
            Install-PSResource -Name $m.Name -Version $m.Range -Repository PSGallery -Scope CurrentUser -TrustRepository -Confirm:$false -ErrorAction Continue
            if (-not (Test-ModuleAvailable $m)) { throw "Module '$($m.Name)' kon niet geinstalleerd worden. Is er internet?" }
        }
    }

    $isNew = -not (Test-Path -LiteralPath $ConfigPath)
    if ($isNew) {
        if (-not (Get-Command Get-ADDomain -ErrorAction Ignore)) {
            throw 'De ActiveDirectory-module ontbreekt. Draai dit op een domeincontroller, of installeer de RSAT-tools voor AD.'
        }
        $domain = Get-ADDomain
        $configText = Get-ConfigText -TemplatePath $template -DomainDN $domain.DistinguishedName -DnsRoot $domain.DNSRoot
        $config = Read-ConfigText $configText
        # Vangnet: als het voorbeeldbestand ooit verandert, hier stoppen in plaats van een foute config te schrijven.
        $on = @($config.Providers.Keys | Where-Object { $config.Providers[$_].Enabled })
        if ("$on" -ne 'AD' -or $config.Providers.AD.UpnSuffix -ne $domain.DNSRoot -or -not $config.Providers.AD.ClassGroupFormat -or
            -not $config.Providers.AD.StudentsOU.EndsWith($domain.DistinguishedName)) {
            throw "Config kon niet afgeleid worden uit '$template'. Maak '$ConfigPath' met de hand (zie README)."
        }
        Add-Step 'Config aanmaken' $ConfigPath { Set-Content -LiteralPath $ConfigPath -Value $configText -NoNewline -Confirm:$false }
    }
    else { $config = Import-PowerShellDataFile -LiteralPath $ConfigPath }

    $ad = $config.Providers['AD']
    $classes = @()
    if ($ad -and $ad.Enabled) {
        if (-not (Get-Command Get-ADOrganizationalUnit -ErrorAction Ignore)) { throw 'De ActiveDirectory-module ontbreekt, maar AD staat aan in de config.' }
        $server = @{}
        if ($ad['Server']) { $server.Server = $ad['Server'] }

        foreach ($dn in $ad.StudentsOU, $ad.DisabledOU) {
            if (Test-ADEntry { Get-ADOrganizationalUnit @server -Identity $dn }) { continue }
            if ($dn -notmatch '^OU=(.+?)(?<!\\),(.+)$') { throw "'$dn' is geen geldige OU." }
            Add-Step 'OU aanmaken' $dn -Data @{ Name = $Matches[1]; Path = $Matches[2] } -Run {
                param($ou)
                New-ADOrganizationalUnit @server @ou -Confirm:$false
            }
        }
        $classes = @(Get-ClassCode $config | Where-Object {
                $code = $_
                -not (Test-ADEntry { Get-ADOrganizationalUnit @server -Identity "OU=$code,$($ad.StudentsOU)" }) -or
                ($ad['ClassGroupFormat'] -and -not (Test-ADEntry { Get-ADGroup @server -Identity ($ad.ClassGroupFormat -f $code) }))
            })
    }
}
catch {
    Write-Host "FOUT: $($_.Exception.Message)" -ForegroundColor Red
    exit 2
}

# --- 2. Klassen uit het voorbeeld zijn niet de klassen van de school: apart vragen ---
if ($isNew -and $classes -and -not $ExampleClasses) {
    Write-Host "De nieuwe config bevat een voorbeeld van een klasmapping: $($classes -join ', ')"
    $create = -not $Force -and -not $WhatIfPreference -and (Confirm-Answer 'Deze voorbeeldklassen aanmaken in AD? Kies n als je eerst je eigen klassen wilt invullen')
    if (-not $create) {
        $classes = @()
        Write-Host "Klassen overgeslagen. Pas ClassProgression aan in '$ConfigPath' en draai dit script opnieuw." -ForegroundColor Yellow
    }
}
if ($classes) {
    Add-Step 'Klassen aanmaken (OU en groep)' ($classes -join ', ') {
        Import-Module (Join-Path $root 'src/Leerlingenbeheer/Leerlingenbeheer.psd1')
        $provider = New-ADProvider -Settings $ad
        foreach ($code in $classes) {
            $result = Invoke-ProviderOperation $provider EnsureClass -ArgumentList $code -Target $code -Confirm:$false
            if ($result.Status -ne 'Succeeded') { throw "Klas ${code}: $($result.Error)" }
        }
    }
}
if ($ShortcutPath -and -not (Test-Path -LiteralPath $ShortcutPath)) {
    Add-Step 'Snelkoppeling maken' $ShortcutPath {
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($ShortcutPath)
        $shortcut.TargetPath = (Get-Process -Id $PID).Path
        $shortcut.Arguments = "-NoExit -File `"$(Join-Path $root 'web/server.ps1')`" -Browse"
        $shortcut.WorkingDirectory = $root
        $shortcut.Save()
    }
}

# --- 3. Tonen, bevestigen, uitvoeren ---
if (-not $steps.Count) {
    Write-Host 'Alles staat al klaar, niets te doen.' -ForegroundColor Green
    exit 0
}
Write-Host 'Dit ontbreekt nog:'
foreach ($step in $steps) { Write-Host "  - $($step.Action): $($step.Target)" }
if (-not $Force -and -not $WhatIfPreference -and -not (Confirm-Answer 'Uitvoeren?')) {
    Write-Host 'Afgebroken, niets gewijzigd.' -ForegroundColor Yellow
    exit 0
}
foreach ($step in $steps) {
    if (-not $PSCmdlet.ShouldProcess($step.Target, $step.Action)) { continue }
    try {
        & $step.Run $step.Data | Out-Null
        Write-Host "  OK  $($step.Action): $($step.Target)" -ForegroundColor Green
    }
    catch {
        Write-Host "FOUT bij '$($step.Action)': $($_.Exception.Message)" -ForegroundColor Red
        Write-Host 'Los dit op en draai het script opnieuw: wat al gelukt is, wordt overgeslagen.'
        exit 1
    }
}
if (-not $WhatIfPreference) {
    Write-Host 'Eerste keer? Maak een beheerder voor de webinterface:  ./scripts/New-WebUser.ps1'
    Write-Host 'Klaar. Start de webinterface met de snelkoppeling op het bureaublad, of met:  ./web/server.ps1 -Browse' -ForegroundColor Green
}
exit 0
