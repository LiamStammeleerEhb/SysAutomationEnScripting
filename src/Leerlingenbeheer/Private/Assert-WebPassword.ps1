function Assert-WebPassword {
    <#
    .SYNOPSIS
        Minimumlengte van een wachtwoord voor de webinterface.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [securestring]$Password
    )

    if ($Password.Length -lt 12) { throw 'Een wachtwoord moet minstens 12 tekens lang zijn.' }
}
