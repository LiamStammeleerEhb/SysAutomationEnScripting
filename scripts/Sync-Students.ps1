#Requires -Version 7.2
<#
.SYNOPSIS
    Synchroniseert een leerlingenlijst naar alle ingeschakelde providers: plan tonen, bevestigen, uitvoeren, rapport. Zie docs/functions.md.
.PARAMETER InputPath
    Leerlingenlijst (.csv of .xlsx). Verplicht, behalve bij -JaarOvergang (dan doorschuiven via ClassProgression in de config).
.PARAMETER ConfigPath
    Schoolconfig (standaard config/school.psd1).
.PARAMETER DatabasePath
    SQLite-state (standaard data/state.sqlite).
.PARAMETER PasswordExportPath
    CSV met startwachtwoorden (standaard out/wachtwoorden-<tijdstip>.csv). Mag nog niet bestaan.
.PARAMETER LogPath
    Transcript van de run (standaard logs/sync-<tijdstip>.log).
.PARAMETER CompareLive
    Vergelijk de state met de live toestand van elke provider (waarschuwingen).
.PARAMETER Force
    Niet om bevestiging vragen (geplande taak).
.PARAMETER JaarOvergang
    Jaarovergang: zonder -InputPath doorschuiven via de klasmapping, met -InputPath is de lijst de klasindeling van volgend schooljaar.
.PARAMETER EffectiveDate
    Officiële ingangsdatum. Bij -JaarOvergang standaard de eerstvolgende 1 september.
.PARAMETER Repeater
    Internnummers van blijvers (enkel met -JaarOvergang): ze houden hun huidige klas.
.PARAMETER RepeaterPath
    CSV met blijvers (kolom Internnummer); wordt samengevoegd met -Repeater.
.PARAMETER RollbackPath
    CSV met klaskeuzes (Internnummer;Klas) voor klassen met meerdere doelen (enkel -JaarOvergang zonder -InputPath).
.PARAMETER RollbackPath
    Rollback-bestand bij -JaarOvergang (standaard out/rollback-<tijdstip>.csv): state vóór de run, terug te zetten als gewone import.
#>
[CmdletBinding(SupportsShouldProcess)]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactief entry-script; output gaat ook naar transcript.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'PasswordExportPath', Justification = 'Pad, geen wachtwoord.')]
param(
    [string]$InputPath,
    [string]$ConfigPath = "$PSScriptRoot/../config/school.psd1",
    [string]$DatabasePath = "$PSScriptRoot/../data/state.sqlite",
    [string]$PasswordExportPath,
    [string]$LogPath,
    [switch]$CompareLive,
    [switch]$Force,
    [switch]$JaarOvergang,
    [Nullable[datetime]]$EffectiveDate,
    [string[]]$Repeater,
    [string]$RepeaterPath,
    [string]$ChoicePath,
    [string]$RollbackPath
)

$ErrorActionPreference = 'Stop'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
if (-not $PasswordExportPath) { $PasswordExportPath = "$PSScriptRoot/../out/wachtwoorden-$stamp.csv" }
if (-not $RollbackPath) { $RollbackPath = "$PSScriptRoot/../out/rollback-$stamp.csv" }
$kind = if ($JaarOvergang) { 'JaarOvergang' } else { 'Import' }
if ($JaarOvergang -and -not $EffectiveDate) {
    $EffectiveDate = [datetime]::new((Get-Date).Year, 9, 1)
    if ($EffectiveDate -lt [datetime]::Today) { $EffectiveDate = $EffectiveDate.AddYears(1) }
}
if (-not $LogPath) { $LogPath = "$PSScriptRoot/../logs/$($kind.ToLower())-$stamp.log" }
$preview = [bool]$WhatIfPreference

if (-not (Get-Module Leerlingenbeheer)) {
    Import-Module "$PSScriptRoot/../src/Leerlingenbeheer/Leerlingenbeheer.psd1"
}

$logDir = Split-Path $LogPath -Parent
if ($logDir -and -not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -WhatIf:$false | Out-Null }
Start-Transcript -Path $LogPath -WhatIf:$false | Out-Null

function Invoke-Sync {
    # Geeft de exitcode terug: 0 ok, 1 run (deels) mislukt, 2 invoer-/configfout.
    param($InputPath, $ConfigPath, $DatabasePath, $PasswordExportPath, [bool]$CompareLive, [bool]$Force, [bool]$Preview,
        $Kind, $EffectiveDate, [string[]]$Repeater, $RepeaterPath, $ChoicePath, $RollbackPath)
    $promotions = @()
    try {
        if (-not $InputPath -and $Kind -ne 'JaarOvergang') { throw '-InputPath is verplicht (behalve bij -JaarOvergang).' }
        if ($ChoicePath -and ($InputPath -or $Kind -ne 'JaarOvergang')) { throw '-ChoicePath enkel bij -JaarOvergang zonder -InputPath.' }
        $config = Import-SchoolConfig -Path $ConfigPath
        if ($RepeaterPath) { $Repeater = @($Repeater) + @(Import-RepeaterList -Path $RepeaterPath -ColumnMap $config.ColumnMap) }
        $Repeater = @($Repeater | Where-Object { $_ })
        if ($Repeater -and $Kind -ne 'JaarOvergang') { throw 'Blijvers enkel bij -JaarOvergang.' }
        $db = Initialize-StateDatabase -Path $DatabasePath
        if ($InputPath) {
            $students = @(Import-StudentList -Path $InputPath -ColumnMap $config.ColumnMap -ErrorAction SilentlyContinue -ErrorVariable rowErrors)
            if ($rowErrors) {
                # Ongeldige rijen zouden als uitschrijving gepland worden: liever stoppen.
                $rowErrors | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
                throw "$(@($rowErrors).Count) ongeldige rij(en) in '$InputPath'; corrigeer de lijst."
            }
            if (-not $students) { throw "Geen leerlingen in '$InputPath'." }
        }
        else {
            # Doorschuiven via de klasmapping; blijvers zitten in de promoties, niet meer via -Repeater op het plan.
            $choices = if ($ChoicePath) { @(Import-ClassChoiceList -Path $ChoicePath -ColumnMap $config.ColumnMap) } else { @() }
            $promotions = @(Get-PromotedStudent -Database $db -Config $config -SchoolYear (Get-SchoolYear $EffectiveDate) -Choice $choices -Repeater $Repeater)
            if (-not $promotions) { throw 'Geen actieve leerlingen in de state.' }
            $students = @($promotions | Where-Object Student | Select-Object -ExpandProperty Student)
            $Repeater = @()
        }
        $providers = @(Initialize-AccountProvider -Config $config)
        if (-not $providers) { throw 'Geen ingeschakelde providers.' }
    }
    catch {
        Write-Host "FOUT (invoer): $($_.Exception.Message)" -ForegroundColor Red
        return 2
    }
    Write-Host "$($students.Count) leerling(en), providers: $($providers.Name -join ', ')"
    if ($Kind -ne 'Import' -or $EffectiveDate) {
        Write-Host "Soort: $Kind$(if ($EffectiveDate) { ", ingangsdatum $($EffectiveDate.ToString('yyyy-MM-dd'))" })" -ForegroundColor Cyan
    }

    $planArgs = @{ Kind = $Kind }
    if ($EffectiveDate) { $planArgs.EffectiveDate = $EffectiveDate }
    if ($Repeater) { $planArgs.Repeater = $Repeater }
    if ($promotions) { $planArgs.Promotion = $promotions }
    $plan = New-SyncPlan -Student $students -Database $db -Provider $providers -Config $config -CompareLive:$CompareLive @planArgs
    foreach ($warning in $plan.Warnings) { Write-Host "  ! $warning" -ForegroundColor Yellow }
    if ($plan.Repeaters) {
        Write-Host 'Blijvers:' -ForegroundColor Cyan
        $plan.Repeaters | Sort-Object InternalNumber |
            Format-Table InternalNumber, CurrentClass, ListedClass, Status -AutoSize | Out-String | Write-Host
    }
    if ($promotions) {
        Write-Host "Doorschuiven ($((Get-SchoolYear $EffectiveDate))):" -ForegroundColor Cyan
        $promotions | Group-Object Status | Sort-Object Name |
            Format-Table @{ n = 'Status'; e = 'Name' }, Count -AutoSize | Out-String | Write-Host
        $promotions | Where-Object Status -In 'Repeated', 'Pending' | Sort-Object Status, FromClass, InternalNumber |
            Format-Table InternalNumber, FromClass, Status -AutoSize | Out-String | Write-Host
    }
    if (-not $plan.Items) {
        Write-Host 'Niets te doen.' -ForegroundColor Green
        return 0
    }
    $plan.Items | Group-Object Provider, Operation | Sort-Object Name |
        Format-Table @{ n = 'Provider, Operatie'; e = 'Name' }, Count -AutoSize | Out-String | Write-Host
    $plan.Items | Sort-Object Provider, Operation, InternalNumber |
        Format-Table Provider, Operation, InternalNumber, Username, ClassCode, Reason -AutoSize | Out-String | Write-Host

    if ($Preview) {
        $run = $plan | Invoke-SyncPlan -Database $db -Provider $providers -WhatIf
    }
    else {
        if (-not $Force -and (Read-Host 'Doorvoeren? (j/n)') -notmatch '^(j|ja|y|yes)$') {
            Write-Host 'Afgebroken, niets gewijzigd.' -ForegroundColor Yellow
            return 0
        }
        if ($Kind -eq 'JaarOvergang') {
            $snapshot = Export-StateSnapshot -Database $db -Path $RollbackPath -ColumnMap $config.ColumnMap -Confirm:$false
            Write-Host "Rollback-bestand: $($snapshot.FullName) (persoonsgegevens; terugdraaien = gewone run met dit bestand als -InputPath)"
        }
        $run = $plan | Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath $PasswordExportPath -Confirm:$false
    }

    $reports = @(Get-SyncReport -Database $db -RunId $run.RunId)
    $reports | Format-Table Provider, Succeeded, Failed, Skipped -AutoSize | Out-String | Write-Host
    foreach ($report in $reports) {
        foreach ($err in $report.Errors) { Write-Host "  $($report.Provider): $err" -ForegroundColor Red }
    }
    $color = if ($run.Status -eq 'Succeeded') { 'Green' } else { 'Red' }
    Write-Host "Run $($run.RunId): $($run.Status)$(if ($Preview) { ' (preview)' })" -ForegroundColor $color
    if ($promotions -and -not $Preview) {
        Write-Host "Terugdraaien: rollback-bestand importeren en daarna Undo-Promotion -Database '$db' -RunId $($run.RunId)"
    }
    if (-not $Preview -and (Test-Path $PasswordExportPath)) {
        Write-Host "Startwachtwoorden: $((Resolve-Path $PasswordExportPath).Path) (veilig bewaren, daarna verwijderen)"
    }
    if ($run.Status -eq 'Succeeded') { 0 } else { 1 }
}

try {
    $exitCode = Invoke-Sync -InputPath $InputPath -ConfigPath $ConfigPath -DatabasePath $DatabasePath `
        -PasswordExportPath $PasswordExportPath -CompareLive $CompareLive -Force $Force -Preview $preview -Kind $kind -EffectiveDate $EffectiveDate `
        -Repeater $Repeater -RepeaterPath $RepeaterPath -ChoicePath $ChoicePath -RollbackPath $RollbackPath
}
catch {
    Write-Host "FOUT: $($_.Exception.Message)" -ForegroundColor Red
    $exitCode = 1
}
finally {
    Stop-Transcript -WhatIf:$false | Out-Null
}
exit $exitCode
