function Invoke-ProviderOperation {
    <#
    .SYNOPSIS
        Voert één contractoperatie uit op een provider, geïsoleerd: fouten worden een resultaatobject. Zie docs/functions.md.
    .PARAMETER Provider
        Provider uit New-AccountProvider of Initialize-AccountProvider.
    .PARAMETER Operation
        Contractoperatie: GetState, NewAccount, DisableAccount, MoveClass of EnsureClass.
    .EXAMPLE
        Invoke-ProviderOperation -Provider $p -Operation MoveClass -ArgumentList '1001', '2AA' -Target '1001' -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType('Leerlingenbeheer.OperationResult')]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.Provider')]
        $Provider,

        [Parameter(Mandatory)]
        [ValidateSet('GetState', 'NewAccount', 'DisableAccount', 'MoveClass', 'EnsureClass')]
        [string]$Operation,

        # Argumenten na Context, in contractvolgorde.
        [object[]]$ArgumentList = @(),

        # Voor rapport/log, bv. internnummer.
        [string]$Target = ''
    )

    $result = [pscustomobject]@{
        PSTypeName = 'Leerlingenbeheer.OperationResult'
        Provider   = $Provider.Name
        Operation  = $Operation
        Target     = $Target
        Status     = 'Skipped'   # Succeeded | Failed | Skipped
        Output     = $null
        Error      = $null
        Message    = $null       # opmerking bij een geslaagde operatie
        Timestamp  = [datetime]::UtcNow
    }

    # GetState wijzigt niets en draait dus ook bij -WhatIf.
    $isRead = $Operation -eq 'GetState'
    if (-not $isRead -and -not $PSCmdlet.ShouldProcess("$($Provider.Name): $Target", $Operation)) {
        return $result
    }

    if (-not $Provider.$Operation) {
        $result.Status = 'Failed'
        $result.Error = "Provider '$($Provider.Name)' ondersteunt $Operation niet."
        return $result
    }

    try {
        $ErrorActionPreference = 'Stop'   # geldt ook in de scriptblock: een niet-stoppende fout mag geen 'Succeeded' geven
        $arguments = @(, $Provider.Context) + $ArgumentList
        $result.Output = & $Provider.$Operation @arguments
        $result.Status = 'Succeeded'
    }
    catch {
        $result.Status = 'Failed'
        $result.Error = $_.Exception.Message
        $result.Output = $_.Exception.Data['Account']   # NewAccount: account bestaat al, maar een latere stap mislukte
        Write-Verbose "[$($Provider.Name)] $Operation '$Target' mislukt: $($result.Error)"
    }
    $result
}
