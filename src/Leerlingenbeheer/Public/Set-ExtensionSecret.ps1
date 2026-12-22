function Set-ExtensionSecret {
    <#
    .SYNOPSIS
        Bewaart een geheim van een platform versleuteld in de database, of wist het. Gaat voor op school.psd1 en de omgevingsvariabele. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER ConfigPath
        Pad naar de schoolconfig (.psd1); de sleutel staat ernaast (.key).
    .PARAMETER Name
        Naam van het platform, bv. Smartschool.
    .PARAMETER Key
        Naam van het geheim, bv. AccessCode.
    .PARAMETER Value
        Het geheim. Zonder wordt het bewaarde geheim gewist.
    .PARAMETER Initiator
        Wie de wijziging doet; komt in het logboek.
    .PARAMETER ProviderPath
        Map met extensies; standaard de map providers van het project.
    .EXAMPLE
        Set-ExtensionSecret -Database $db -ConfigPath ./config/school.psd1 -Name Smartschool -Key AccessCode -Value (Read-Host -AsSecureString)
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [string]$ConfigPath,

        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Key,

        [securestring]$Value,

        [string]$Initiator,

        [string]$ProviderPath = "$PSScriptRoot/../../../providers"
    )

    $extension = Get-Extension -Database $Database -ConfigPath $ConfigPath -Name $Name -ProviderPath $ProviderPath
    if (-not $extension) { throw "Platform '$Name' bestaat niet." }
    $secret = $extension.Secrets | Where-Object Key -EQ $Key
    if (-not $secret) { throw "'$Name' kent geen geheim '$Key'." }
    if ($PSBoundParameters.ContainsKey('Value') -and (-not $Value -or $Value.Length -eq 0)) { throw "Vul '$($secret.Label)' in." }
    if ($Value -and $Value.Length -gt 1000) { throw "'$($secret.Label)' mag hoogstens 1000 tekens lang zijn." }
    if (-not $PSCmdlet.ShouldProcess($Name, "$($secret.Label) $(if ($Value) { 'instellen' } else { 'wissen' })")) { return }

    $lock = Lock-StateDatabase -Database $Database
    try {
        $parameters = @{ name = $extension.Name; key = $secret.Key; now = [datetime]::UtcNow.ToString('o'); who = $Initiator }
        if ($Value) {
            $parameters.value = Protect-Secret -Value $Value -Key (Get-SecretKey -ConfigPath $ConfigPath -Create) -Scope "$($extension.Name)/$($secret.Key)"
            $parameters.action = "$($secret.Label) ingesteld"
            $change = 'INSERT INTO secrets (provider, key, value, updated_at, updated_by) VALUES (@name, @key, @value, @now, @who)
                ON CONFLICT (provider, key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at, updated_by = excluded.updated_by;'
        }
        else {
            $parameters.action = "$($secret.Label) gewist"
            $change = 'DELETE FROM secrets WHERE provider = @name AND key = @key;'
        }
        Invoke-StateQuery -Database $Database -Parameters $parameters -Query "BEGIN; $change INSERT INTO settings_log (logged_at, username, provider, action) VALUES (@now, @who, @name, @action); COMMIT;" | Out-Null
    }
    finally { $lock.Dispose() }
}
