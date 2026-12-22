function Remove-Extension {
    <#
    .SYNOPSIS
        Verwijdert een extensie met haar geheimen. Enkel als ze nog nooit gebruikt is en niet in school.psd1 staat; anders uitzetten. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER ConfigPath
        Pad naar de schoolconfig (.psd1).
    .PARAMETER Name
        Naam van de extensie.
    .PARAMETER Initiator
        Wie verwijdert; komt in het logboek.
    .PARAMETER ProviderPath
        Map met extensies; standaard de map providers van het project.
    .EXAMPLE
        Remove-Extension -Database $db -ConfigPath ./config/school.psd1 -Name Refter -Confirm:$false
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$ConfigPath,

        [Parameter(Mandatory)]
        [string]$Name,

        [string]$Initiator,

        [string]$ProviderPath = "$PSScriptRoot/../../../providers"
    )

    if (-not $PSCmdlet.ShouldProcess($Name, 'Extensie verwijderen')) { return }
    $lock = Lock-StateDatabase -Database $Database
    try {
        $extension = Get-Extension -Database $Database -ConfigPath $ConfigPath -Name $Name -ProviderPath $ProviderPath
        if (-not $extension) { throw "Extensie '$Name' bestaat niet." }
        if ($extension.InConfig) { throw "'$Name' staat in school.psd1. Zet het platform uit, of verwijder het daar." }
        if ($extension.HasHistory) { throw "'$Name' heeft accounts of historiek. Zet de extensie uit in plaats van ze te verwijderen." }
        Invoke-StateQuery -Database $Database -Parameters @{ name = $extension.Name; now = [datetime]::UtcNow.ToString('o'); who = $Initiator } -Query @'
BEGIN;
DELETE FROM secrets WHERE provider = @name;
DELETE FROM extensions WHERE name = @name;
INSERT INTO settings_log (logged_at, username, provider, action) VALUES (@now, @who, @name, 'verwijderd');
COMMIT;
'@ | Out-Null
    }
    finally { $lock.Dispose() }
}
