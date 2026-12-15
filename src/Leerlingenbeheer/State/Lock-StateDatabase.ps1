function Lock-StateDatabase {
    <#
    .SYNOPSIS
        Exclusief slot voor een uitvoering (<database>.lock), over processen heen. Geeft de open stream terug; Dispose() geeft het slot vrij.
        Het besturingssysteem geeft het ook vrij als het proces crasht. Al bezet = exception met Data['Refused'].
    #>
    [CmdletBinding()]
    [OutputType([IO.FileStream])]
    param(
        [Parameter(Mandatory)]
        [string]$Database
    )

    $path = $PSCmdlet.GetUnresolvedProviderPathFromPSPath("$Database.lock")
    try { [IO.FileStream]::new($path, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] {
        $exception = [InvalidOperationException]::new("Er loopt al een andere uitvoering op deze database, of '$path' is niet beschikbaar.", $_.Exception)
        $exception.Data['Refused'] = $true
        throw $exception
    }
}
