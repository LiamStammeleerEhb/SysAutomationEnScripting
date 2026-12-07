function Invoke-JaarOvergang {
    <#
    .SYNOPSIS
        Jaarovergang via de klasmapping: doorschuiven (Get-PromotedStudent), plan, rollback-bestand, uitvoeren. -WhatIf = preview. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Provider
        Providers uit Initialize-AccountProvider.
    .PARAMETER Config
        Schoolconfig met ClassProgression.
    .PARAMETER EffectiveDate
        Officiële ingangsdatum (1 september); bepaalt ook het schooljaar.
    .PARAMETER Choice
        Keuzes per leerling (Import-ClassChoiceList).
    .PARAMETER Repeater
        Internnummers van blijvers.
    .PARAMETER RollbackPath
        Rollback-bestand (Export-StateSnapshot), geschreven vóór de uitvoering. Verplicht buiten -WhatIf.
    .PARAMETER PasswordExportPath
        CSV voor startwachtwoorden van nieuwe/geheractiveerde accounts.
    .EXAMPLE
        Invoke-JaarOvergang -Database $db -Provider $providers -Config $config -EffectiveDate 2027-09-01 -Choice $keuzes -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'PasswordExportPath',
        Justification = 'Bestandspad, geen wachtwoord.')]
    [OutputType('Leerlingenbeheer.Run')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.Provider')]
        [object[]]$Provider,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [datetime]$EffectiveDate,

        [PSTypeName('Leerlingenbeheer.ClassChoice')]
        [object[]]$Choice = @(),

        [string[]]$Repeater = @(),

        [string]$RollbackPath,

        [string]$PasswordExportPath
    )

    $preview = [bool]$WhatIfPreference
    if (-not $preview -and -not $RollbackPath) { throw 'Jaarovergang vereist -RollbackPath (of -WhatIf).' }

    $promotions = @(Get-PromotedStudent -Database $Database -Config $Config -SchoolYear (Get-SchoolYear $EffectiveDate) -Choice $Choice -Repeater $Repeater)
    $students = @($promotions | Where-Object Student | Select-Object -ExpandProperty Student)
    $plan = New-SyncPlan -Student $students -Database $Database -Provider $Provider -Config $Config `
        -Kind JaarOvergang -EffectiveDate $EffectiveDate -Promotion $promotions

    if ($preview) { return $plan | Invoke-SyncPlan -Database $Database -Provider $Provider -WhatIf }

    if (-not $PSCmdlet.ShouldProcess("$($promotions.Count) leerling(en), $($plan.Items.Count) actie(s)", 'Jaarovergang uitvoeren')) { return }
    Export-StateSnapshot -Database $Database -Path $RollbackPath -ColumnMap $(if ($Config['ColumnMap']) { $Config['ColumnMap'] } else { @{} }) -Confirm:$false | Out-Null
    $applyArgs = @{}
    if ($PasswordExportPath) { $applyArgs.PasswordExportPath = $PasswordExportPath }
    $plan | Invoke-SyncPlan -Database $Database -Provider $Provider -Confirm:$false @applyArgs
}
