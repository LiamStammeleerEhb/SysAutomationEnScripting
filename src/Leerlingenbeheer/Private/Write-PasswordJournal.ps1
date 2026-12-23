function Write-PasswordJournal {
    <#
    .SYNOPSIS
        Houdt het wachtwoordbestand tijdens een run bij, zodat een crash niets wist. Zie docs/functions.md.
    .DESCRIPTION
        Vóór de oproep: regel met '(onzeker)' erbij. Erna: Confirmed vervangt ze door de juiste regel, Undo haalt ze weg.
    #>
    [CmdletBinding()]
    param(
        # @{ Path; Stream; Mark }; Stream en Mark worden hier ingevuld.
        [Parameter(Mandatory)] [hashtable]$Journal,
        $Entry,
        [Parameter(Mandatory)] [ValidateSet('Pending', 'Confirmed', 'Undo')] [string]$State
    )

    # Met BOM: anders toont Excel op Windows namen met accenten verminkt.
    $first = -not $Journal.Stream
    if ($first) { $Journal.Stream = New-ProtectedFile -Path $Journal.Path }
    $stream = $Journal.Stream
    if ($State -eq 'Pending') { $Journal.Mark = $stream.Length }
    $stream.Position = $Journal.Mark

    if ($State -ne 'Undo') {
        $row = $Entry | Select-Object *
        if ($State -eq 'Pending') { $row.Platform = "$($row.Platform) (onzeker)" }
        $text = (@($row | ConvertTo-PasswordRow -Header:($Journal.Mark -eq 0)) -join "`r`n") + "`r`n"
        $bytes = [Text.Encoding]::UTF8.GetBytes($(if ($Journal.Mark -eq 0) { [string][char]0xFEFF }) + $text)
        $stream.Write($bytes, 0, $bytes.Length)
    }
    $stream.SetLength($stream.Position)
    $stream.Flush($true)   # tot op de schijf, ook bij stroomuitval
}
