function Get-ManualChangeWarning {
    <#
    .SYNOPSIS
        Vaste waarschuwing bij elke manuele wijziging.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    'Manuele wijziging: de volgende import draait ze terug als de leerlingenlijst (WISA) niet mee aangepast is.'
}
