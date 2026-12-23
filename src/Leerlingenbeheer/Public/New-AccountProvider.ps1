function New-AccountProvider {
    <#
    .SYNOPSIS
        Maakt een providerobject dat het vaste contract implementeert. Zie docs/functions.md.
    .PARAMETER Name
        Naam van de provider (zoals in Config.Providers), komt in plan en audit.
    .PARAMETER NoEffectiveDate
        Het platform kent geen ingangsdatum en voert alles meteen uit; het plan waarschuwt dan bij een datum in de toekomst.
    .PARAMETER NoPassword
        Het platform doet niets met wachtwoorden: het krijgt er geen, en komt niet in het wachtwoordbestand.
    .EXAMPLE
        New-AccountProvider -Name Test -Context @{} -GetState { param($c) } -NewAccount { param($c, $s, $u, $pw) } `
            -DisableAccount { param($c, $id) } -MoveClass { param($c, $id, $klas) }
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een object in het geheugen.')]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$Name,

        # param($Context) -> objecten met Username, ClassCode, Enabled en ExternalId (ID op het platform). Zonder ExternalId telt InternalNumber.
        [Parameter(Mandatory)] [scriptblock]$GetState,
        # param($Context, $Student, $Username, $Password, $EffectiveDate, $AccountId). AccountId = gekend account, anders leeg.
        [Parameter(Mandatory)] [scriptblock]$NewAccount,
        # param($Context, $AccountId)
        [Parameter(Mandatory)] [scriptblock]$DisableAccount,
        # param($Context, $AccountId, $ClassCode)
        [Parameter(Mandatory)] [scriptblock]$MoveClass,
        # Optioneel. param($Context, $ClassCode): klas aanmaken als ze ontbreekt (jaarovergang). Idempotent.
        [scriptblock]$EnsureClass,

        [switch]$NoEffectiveDate,

        [switch]$NoPassword,

        # Provider-specifieke instellingen (URL, OU, ...). Wordt als eerste argument doorgegeven.
        [hashtable]$Context = @{}
    )

    [pscustomobject]@{
        PSTypeName      = 'Leerlingenbeheer.Provider'
        Name            = $Name
        Context         = $Context
        GetState        = $GetState
        NewAccount      = $NewAccount
        DisableAccount  = $DisableAccount
        MoveClass       = $MoveClass
        EnsureClass     = $EnsureClass
        NoEffectiveDate = [bool]$NoEffectiveDate
        NoPassword      = [bool]$NoPassword
    }
}
