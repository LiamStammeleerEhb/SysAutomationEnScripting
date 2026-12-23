function Export-StudentPassword {
    <#
    .SYNOPSIS
        Vervangt het wachtwoordbestand van een run door de definitieve lijst, gesorteerd per klas en naam.
    .PARAMETER Entry
        Zie ConvertTo-PasswordRow. Zonder regels verdwijnt het bestand.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Entry
    )

    $full = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not $Entry.Count) { [IO.File]::Delete($full); return }

    $lines = $Entry | Sort-Object ClassCode, LastName, FirstName, InternalNumber, Username | ConvertTo-PasswordRow -Header
    # Eerst volledig wegschrijven, dan pas vervangen: het bestand van tijdens de run blijft tot het laatste moment bestaan.
    $temp = "$full.tmp"
    $stream = New-ProtectedFile -Path $temp
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes([char]0xFEFF + ($lines -join "`r`n") + "`r`n")
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
        $stream.Dispose()
        [IO.File]::Move($temp, $full, $true)
    }
    catch {
        $stream.Dispose()
        [IO.File]::Delete($temp)
        throw
    }
}
