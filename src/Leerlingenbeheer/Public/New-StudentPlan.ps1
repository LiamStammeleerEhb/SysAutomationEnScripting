function New-StudentPlan {
    <#
    .SYNOPSIS
        Plan (Kind Manual) voor precies één leerling: klas wijzigen, uitschrijven of toevoegen. Raakt geen andere leerlingen. Wijzigt niets. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Provider
        Providers uit Initialize-AccountProvider.
    .PARAMETER Config
        Schoolconfig (gebruikersnaam en ClassProgression).
    .PARAMETER InternalNumber
        Internnummer van een leerling uit de state.
    .PARAMETER ClassCode
        Nieuwe klas. De huidige klas opgeven plant enkel wat op de platformen nog openstaat.
    .PARAMETER Leave
        Uitschrijven: accounts uitschakelen, nooit verwijderen.
    .PARAMETER Student
        Toe te voegen leerling (New-Student). Een actief internnummer wordt geweigerd, een uitgeschreven leerling geheractiveerd.
    .EXAMPLE
        New-StudentPlan -Database $db -Provider $providers -Config $config -InternalNumber 1001 -ClassCode 1AB |
            Invoke-SyncPlan -Database $db -Provider $providers -WhatIf
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een planobject in het geheugen.')]
    [OutputType('Leerlingenbeheer.SyncPlan')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.Provider')]
        [object[]]$Provider,

        [hashtable]$Config = @{},

        [Parameter(Mandatory, ParameterSetName = 'Move')]
        [Parameter(Mandatory, ParameterSetName = 'Leave')]
        [string]$InternalNumber,

        [Parameter(Mandatory, ParameterSetName = 'Move')]
        [string]$ClassCode,

        [Parameter(Mandatory, ParameterSetName = 'Leave')]
        [switch]$Leave,

        [Parameter(Mandatory, ParameterSetName = 'Add')]
        [PSTypeName('Leerlingenbeheer.Student')]
        $Student
    )

    $id = if ($Student) { $Student.InternalNumber } else { $InternalNumber.Trim() }
    $current = Get-StateStudent -Database $Database -InternalNumber $id
    $warnings = [Collections.Generic.List[string]]::new()
    $target = @()

    if ($Student) {
        $new = $Student
        if ($current) {
            $name = "$($current.FirstName) $($current.LastName)"
            if ($current.Status -eq 'Active') { throw "Internnummer '$id' is al actief: $name, $($current.ClassCode). Wijzig die leerling in plaats van een nieuwe toe te voegen." }
            $warnings.Add("$name ($id) was uitgeschreven en wordt geheractiveerd: zelfde account en gebruikersnaam, nieuw startwachtwoord.")
            if ($name -ne "$($Student.FirstName) $($Student.LastName)") {
                $warnings.Add("Internnummer '$id' hoorde bij $name, niet bij $($Student.FirstName) $($Student.LastName). Klopt het nummer?")
            }
            $new = $Student.PSObject.Copy()
            if (-not $new.BirthDate) { $new.BirthDate = $current.BirthDate }
        }
        $target = @($new)
    }
    else {
        if (-not $current) { throw "Leerling '$id' niet gevonden in de state." }
        if ($Leave) {
            if ($current.Status -eq 'Left' -and -not (Get-StateAccount -Database $Database -InternalNumber $id | Where-Object Enabled)) { throw "Leerling '$id' is al uitgeschreven." }
        }
        else {
            if ($current.Status -eq 'Left') { throw "Leerling '$id' is uitgeschreven; voeg de leerling opnieuw toe om te heractiveren." }
            $moved = New-Student -InternalNumber $id -FirstName $current.FirstName -LastName $current.LastName -ClassCode $ClassCode -BirthDate $current.BirthDate
            # Groep hoort bij de klas: enkel behouden als de klas gelijk blijft (zoals bij het doorschuiven).
            if ($moved.ClassCode -eq $current.ClassCode) { $moved.GroupCode = $current.GroupCode }
            $target = @($moved)
        }
    }

    $plan = New-SyncPlan -Student $target -InternalNumber $id -Database $Database -Provider $Provider -Config $Config -Kind Manual -WarningAction SilentlyContinue
    if ($plan.StateChanges) { $warnings.Add((Get-ManualChangeWarning)) }
    foreach ($w in $plan.Warnings) { $warnings.Add($w) }
    $plan.Warnings = $warnings.ToArray()
    foreach ($w in $warnings) { Write-Warning $w }
    $plan
}
