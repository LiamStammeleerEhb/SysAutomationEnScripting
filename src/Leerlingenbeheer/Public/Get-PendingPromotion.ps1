function Get-PendingPromotion {
    <#
    .SYNOPSIS
        Actieve leerlingen die in het laatst geregistreerde schooljaar nog op een klaskeuze wachten, met hun geldige doelen. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Config
        Schoolconfig met ClassProgression; zonder mapping blijft Targets leeg.
    .EXAMPLE
        Get-PendingPromotion -Database $db -Config $config | Format-Table InternalNumber, LastName, ClassCode, Targets
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.PendingPromotion')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [hashtable]$Config = @{}
    )

    $latest = Get-LatestSchoolYear -Database $Database
    if (-not $latest) { return }
    $active = @{}
    foreach ($s in Get-StateStudent -Database $Database -Status Active) { $active[$s.InternalNumber] = $s }

    foreach ($p in Get-StatePromotion -Database $Database -SchoolYear $latest -Status Pending) {
        $s = $active[$p.InternalNumber]
        if (-not $s) { continue }
        # Al in een doelklas (import of manuele wijziging): de keuze is gemaakt.
        if ($s.ClassCode -in @(Get-ClassTarget -Config $Config -ClassCode $p.FromClass)) { continue }
        [pscustomobject]@{
            PSTypeName     = 'Leerlingenbeheer.PendingPromotion'
            InternalNumber = $s.InternalNumber
            FirstName      = $s.FirstName
            LastName       = $s.LastName
            ClassCode      = $s.ClassCode
            SchoolYear     = $p.SchoolYear
            FinalYear      = Test-FinalYear -Config $Config -ClassCode $s.ClassCode
            Targets        = [string[]]@(Get-ClassTarget -Config $Config -ClassCode $s.ClassCode)
        }
    }
}
