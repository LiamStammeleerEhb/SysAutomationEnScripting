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
.PARAMETER Full
    De lijst bevat alle leerlingen van de school: wie er niet in staat, wordt uitgeschreven. Zonder blijft die zoals hij is. Niet samen met -JaarOvergang.
.PARAMETER AllowMassDisable
    Toelaten dat uitzonderlijk veel leerlingen uitgeschreven worden. Zonder stopt het script dan, ook met -Force.
.PARAMETER JaarOvergang
    Jaarovergang: zonder -InputPath doorschuiven via de klasmapping, met -InputPath is de lijst de klasindeling van volgend schooljaar.
.PARAMETER EffectiveDate
    Officiële ingangsdatum. Bij -JaarOvergang standaard de eerstvolgende 1 september, of die van leerlingen die nog op een klaskeuze wachten.
.PARAMETER Repeater
    Internnummers van blijvers (enkel met -JaarOvergang): ze houden hun huidige klas.
.PARAMETER RepeaterPath
    CSV met blijvers (kolom Internnummer); wordt samengevoegd met -Repeater.
.PARAMETER ChoicePath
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
    [switch]$AllowMassDisable,
    [switch]$Full,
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
        $Kind, $EffectiveDate, [string[]]$Repeater, $RepeaterPath, $ChoicePath, $RollbackPath, [bool]$Full)
    try {
        $db = $DatabasePath
        $config = Import-SchoolConfig -Path $ConfigPath -Database $db
        if ($Kind -eq 'JaarOvergang' -and -not $EffectiveDate) {
            $EffectiveDate = Get-NextEffectiveDate -Database (Initialize-StateDatabase -Path $db) -Config $config
        }
        $syncInput = Import-SyncInput -Config $config -Database $db -Kind $Kind -InputPath $InputPath -EffectiveDate $EffectiveDate `
            -Repeater $Repeater -RepeaterPath $RepeaterPath -ChoicePath $ChoicePath -Full:$Full
        $promotions = $syncInput.Promotions
        $planArgs = $syncInput.PlanArguments
        $providers = @(Initialize-AccountProvider -Config $config)
        if (-not $providers) { throw 'Geen ingeschakelde providers.' }
    }
    catch {
        foreach ($rowError in $_.Exception.Data['RowErrors']) { Write-Host "  $rowError" -ForegroundColor Red }
        foreach ($q in $_.Exception.Data['Questions']) {
            $similar = ($q.Candidates | ForEach-Object { "$($_.FirstName) $($_.LastName), $($_.ClassCode) ($($_.InternalNumber))" }) -join ' of '
            Write-Host "  Rij $($q.Key): $($q.Student.FirstName) $($q.Student.LastName), $($q.Student.ClassCode) lijkt op $similar" -ForegroundColor Yellow
        }
        if ($_.Exception.Data['Questions']) { Write-Host '  Is het dezelfde leerling, zet dan zijn nummer in de kolom Internnummer. Of importeer via de website: die vraagt het per leerling.' -ForegroundColor Yellow }
        Write-Host "FOUT (invoer): $($_.Exception.Message)" -ForegroundColor Red
        return 2
    }
    Write-Host "$($syncInput.Students.Count) leerling(en), providers: $($providers.Name -join ', ')"
    if ($Kind -ne 'Import' -or $EffectiveDate) {
        Write-Host "Soort: $Kind$(if ($EffectiveDate) { ", ingangsdatum $($EffectiveDate.ToString('yyyy-MM-dd'))" })" -ForegroundColor Cyan
    }

    $plan = New-SyncPlan -Database $db -Provider $providers -Config $config -CompareLive:$CompareLive @planArgs
    if ($syncInput.Matches) {
        Write-Host "$($syncInput.Matches.Count) leerling(en) herkend zonder nummer:" -ForegroundColor Cyan
        $syncInput.Matches | Format-Table Name, ClassCode, InternalNumber, KnownClass, How -AutoSize | Out-String | Write-Host
    }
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
    $leaving = @($plan.Leavers | Where-Object Status -EQ 'Active').Count
    if ($leaving) { Write-Host "$leaving leerling(en) worden uitgeschreven." -ForegroundColor Yellow }
    if ($plan.NotListed) { Write-Host "$($plan.NotListed) actieve leerling(en) staan niet in de lijst en blijven zoals ze zijn. Is de lijst volledig en moeten ze weg, gebruik dan -Full." }
    if (-not $plan.Items -and -not $plan.StateChanges) {
        Write-Host 'Niets te doen.' -ForegroundColor Green
        return 0
    }
    if (-not $plan.Items) { Write-Host "Geen acties op de platformen; enkel de state wordt bijgewerkt ($($plan.StateChanges) leerling(en))." }
    $plan.Items | Group-Object Provider, Operation | Sort-Object Name |
        Format-Table @{ n = 'Provider, Operatie'; e = 'Name' }, Count -AutoSize | Out-String | Write-Host
    $plan.Items | Sort-Object Provider, Operation, InternalNumber |
        Format-Table Provider, Operation, InternalNumber, Username, ClassCode, Reason -AutoSize | Out-String | Write-Host

    if ($Preview) {
        $run = $plan | Invoke-SyncPlan -Database $db -Provider $providers -Initiator ([Environment]::UserName) -WhatIf
    }
    else {
        if ($plan.MassDisable -and -not $AllowMassDisable) {
            Write-Host 'GESTOPT, niets gewijzigd: dit plan schrijft uitzonderlijk veel leerlingen uit. Kijk na of de lijst volledig is. Klopt ze echt, voeg dan -AllowMassDisable toe.' -ForegroundColor Red
            return 2
        }
        if (-not $Force -and (Read-Host 'Doorvoeren? (j/n)') -notmatch '^(j|ja|y|yes)$') {
            Write-Host 'Afgebroken, niets gewijzigd.' -ForegroundColor Yellow
            return 0
        }
        if ($Kind -eq 'JaarOvergang') {
            $snapshot = Export-StateSnapshot -Database $db -Path $RollbackPath -ColumnMap $config.ColumnMap -Confirm:$false
            Write-Host "Rollback-bestand: $($snapshot.FullName) (persoonsgegevens; terugdraaien = gewone run met dit bestand als -InputPath en -Full)"
        }
        $run = $plan | Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath $PasswordExportPath -Initiator ([Environment]::UserName) -AllowMassDisable:$AllowMassDisable -Confirm:$false
    }

    $reports = @(Get-SyncReport -Database $db -RunId $run.RunId)
    $reports | Format-Table Provider, Succeeded, Failed, Skipped -AutoSize | Out-String | Write-Host
    foreach ($report in $reports) {
        foreach ($err in $report.Errors) { Write-Host "  $($report.Provider): $err" -ForegroundColor Red }
    }
    $color = if ($run.Status -eq 'Succeeded') { 'Green' } else { 'Red' }
    Write-Host "Run $($run.RunId): $($run.Status)$(if ($Preview) { ' (preview)' })" -ForegroundColor $color
    if ($promotions -and -not $Preview) {
        Write-Host "Terugdraaien: rollback-bestand importeren met -Full en daarna Undo-Promotion -Database '$db' -RunId $($run.RunId)"
    }
    if (-not $Preview -and (Test-Path $PasswordExportPath)) {
        Write-Host "Startwachtwoorden: $((Resolve-Path $PasswordExportPath).Path) (veilig bewaren, daarna verwijderen)"
    }
    if ($run.Status -eq 'Succeeded') { 0 } else { 1 }
}

try {
    $exitCode = Invoke-Sync -InputPath $InputPath -ConfigPath $ConfigPath -DatabasePath $DatabasePath `
        -PasswordExportPath $PasswordExportPath -CompareLive $CompareLive -Force $Force -AllowMassDisable $AllowMassDisable -Preview $preview -Kind $kind -EffectiveDate $EffectiveDate `
        -Repeater $Repeater -RepeaterPath $RepeaterPath -ChoicePath $ChoicePath -RollbackPath $RollbackPath -Full $Full
}
catch {
    Write-Host "FOUT: $($_.Exception.Message)" -ForegroundColor Red
    $exitCode = 1
}
finally {
    Stop-Transcript -WhatIf:$false | Out-Null
}
exit $exitCode
