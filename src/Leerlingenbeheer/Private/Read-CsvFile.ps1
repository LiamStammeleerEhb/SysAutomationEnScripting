function Read-CsvFile {
    <#
    .SYNOPSIS
        Leest een CSV en geeft de rijen terug. Eén plek voor alle CSV-invoer: codering en scheidingsteken.
        Strikt UTF-8 (met of zonder BOM). Lukt dat niet, dan Windows-1252 (zoals Excel vaak bewaart) met een waarschuwing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        # Leeg = automatisch (';' of ',').
        [string]$Delimiter
    )

    $bytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Path).ProviderPath)
    # Geen try/catch met een strikte decoder: een opgevangen uitzondering belandt toch in de -ErrorVariable van de aanroeper,
    # en Import-SyncInput zou die als ongeldige rij zien. Geldig UTF-8 komt ongewijzigd terug na decoderen en opnieuw coderen.
    $utf8 = [Text.UTF8Encoding]::new($false)
    $isUtf16 = $bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF))
    if ($isUtf16 -or [Convert]::ToBase64String($bytes) -ceq [Convert]::ToBase64String($utf8.GetBytes($utf8.GetString($bytes)))) {
        $reader = [IO.StreamReader]::new([IO.MemoryStream]::new($bytes), $utf8, $true)   # verwijdert ook de BOM
        $text = $reader.ReadToEnd()
        $reader.Dispose()
    }
    else {
        [Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
        $text = [Text.Encoding]::GetEncoding(1252).GetString($bytes)
        Write-Warning "'$Path' is geen UTF-8 en is gelezen als Windows-1252 (ANSI, zoals Excel vaak bewaart). Controleer namen met accenten; bewaar bij voorkeur als 'CSV UTF-8'."
    }
    if ([string]::IsNullOrWhiteSpace($text)) { return }

    if (-not $Delimiter) {
        $header = ($text -split '\r?\n', 2)[0]
        $Delimiter = if (($header -split ';').Count -ge ($header -split ',').Count) { ';' } else { ',' }
    }
    $text | ConvertFrom-Csv -Delimiter $Delimiter
}
