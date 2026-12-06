function New-AccountProvider {
    <#
    .SYNOPSIS
        Maakt een providerobject dat het vaste contract implementeert. Zie docs/functions.md.
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een object in het geheugen.')]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$Name,

        # param($Context) -> objecten met minstens InternalNumber, Username, ClassCode, Enabled
        [Parameter(Mandatory)] [scriptblock]$GetState,
        # param($Context, $Student, $Username, $Password)
        [Parameter(Mandatory)] [scriptblock]$NewAccount,
        # param($Context, $InternalNumber)
        [Parameter(Mandatory)] [scriptblock]$DisableAccount,
        # param($Context, $InternalNumber, $ClassCode)
        [Parameter(Mandatory)] [scriptblock]$MoveClass,
        # Optioneel. param($Context, $ClassCode): klas aanmaken als ze ontbreekt (jaarovergang). Idempotent.
        [scriptblock]$EnsureClass,

        # Provider-specifieke instellingen (URL, OU, ...). Wordt als eerste argument doorgegeven.
        [hashtable]$Context = @{}
    )

    [pscustomobject]@{
        PSTypeName     = 'Leerlingenbeheer.Provider'
        Name           = $Name
        Context        = $Context
        GetState       = $GetState
        NewAccount     = $NewAccount
        DisableAccount = $DisableAccount
        MoveClass      = $MoveClass
        EnsureClass    = $EnsureClass
    }
}
