function Resolve-AccountId {
    <#
    .SYNOPSIS
        ID van het account van een leerling op een platform. Ontbreekt het nog (oude database), dan één keer op te zoeken via GetState en te bewaren.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string]$Database,
        [Parameter(Mandatory)] [PSTypeName('Leerlingenbeheer.Provider')] $Provider,
        [Parameter(Mandatory)] [string]$InternalNumber,
        # Per run hergebruikt: platform -> (internnummer -> ID).
        [Parameter(Mandatory)] [hashtable]$Cache,
        # Niets teruggeven in plaats van een fout als het account niet bestaat (aanmaken).
        [switch]$Optional
    )

    $name = $Provider.Name
    if ($Cache["!$name"]) { throw $Cache["!$name"] }   # al eens mislukt: niet voor elke leerling opnieuw proberen
    if (-not $Cache.ContainsKey($name)) {
        $ids = @{}
        $unknown = [Collections.Generic.List[object]]::new()
        foreach ($account in Get-StateAccount -Database $Database -Provider $name) {
            if ($account.ExternalId) { $ids[$account.InternalNumber] = $account.ExternalId } else { $unknown.Add($account) }
        }
        if ($unknown.Count) {
            $live = Invoke-ProviderOperation -Provider $Provider -Operation GetState -Target '*'
            if ($live.Status -ne 'Succeeded') {
                $Cache["!$name"] = "De bestaande accounts konden niet opgezocht worden: $($live.Error)"
                throw $Cache["!$name"]
            }
            $byName = @{}
            $byNumber = @{}
            foreach ($l in @($live.Output) | Where-Object { $_ }) {
                if ("$($l.Username)") { $byName["$($l.Username)"] = $l }
                if ($l.PSObject.Properties['InternalNumber'] -and "$($l.InternalNumber)") { $byNumber["$($l.InternalNumber)"] = $l }
            }
            $listNumbers = @{}
            foreach ($s in Get-StateStudent -Database $Database) { $listNumbers[$s.InternalNumber] = "$($s.ListNumber)" }
            foreach ($account in $unknown) {
                # Op gebruikersnaam; kent het platform die niet, dan op het nummer dat we er vroeger in zetten.
                $found = $byName[$account.Username]
                foreach ($number in $account.InternalNumber, $listNumbers[$account.InternalNumber]) {
                    if (-not $found -and $number) { $found = $byNumber[$number]; if ($found -and "$($found.Username)") { $found = $null } }
                }
                if (-not $found) { continue }
                $external = if ($found.PSObject.Properties['ExternalId'] -and $found.ExternalId) { "$($found.ExternalId)" } else { "$($found.InternalNumber)" }
                $ids[$account.InternalNumber] = $external
                Set-StateAccount -Database $Database -Provider $name -InternalNumber $account.InternalNumber -Username $account.Username `
                    -ClassCode $account.ClassCode -Enabled $account.Enabled -ExternalId $external -WhatIf:$false -Confirm:$false
            }
        }
        $Cache[$name] = $ids
    }

    $id = $Cache[$name][$InternalNumber]
    if (-not $id -and -not $Optional) { throw "Het account van leerling '$InternalNumber' is niet gevonden op het platform." }
    $id
}
