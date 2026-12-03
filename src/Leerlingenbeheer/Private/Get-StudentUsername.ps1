function Get-StudentUsername {
    <#
    .SYNOPSIS
        Bouwt een unieke gebruikersnaam volgens een formaat. Botsingen krijgen suffix 2, 3, ...
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.Student')]
        $Student,

        # Tokens: {first} {last} {f} {id}. Andere tekens blijven behouden ('.', '-', '_').
        [ValidatePattern('\{(first|last|f|id)\}')]
        [string]$Format = '{first}.{last}',

        [ValidateRange(3, 256)]
        [int]$MaxLength = 20,

        # Reeds bezette namen (case-insensitive).
        [string[]]$Existing = @()
    )

    $first = ConvertTo-NormalizedText $Student.FirstName -AsciiOnly
    $tokens = @{
        '{first}' = $first
        '{last}'  = ConvertTo-NormalizedText $Student.LastName -AsciiOnly
        '{f}'     = if ($first) { $first.Substring(0, 1) } else { '' }
        '{id}'    = ConvertTo-NormalizedText $Student.InternalNumber -AsciiOnly
    }
    $base = $Format
    foreach ($token in $tokens.Keys) { $base = $base.Replace($token, $tokens[$token]) }
    $base = ($base -replace '[^a-z0-9._-]', '').Trim('.', '-', '_')
    if (-not $base) { throw "Geen geldige gebruikersnaam mogelijk voor leerling '$($Student.InternalNumber)'." }

    $taken = [Collections.Generic.HashSet[string]]::new([string[]]$Existing, [StringComparer]::OrdinalIgnoreCase)
    $candidate = $base.Substring(0, [Math]::Min($base.Length, $MaxLength)).TrimEnd('.', '-', '_')
    $suffix = 1
    while ($taken.Contains($candidate)) {
        $suffix++
        $room = $MaxLength - "$suffix".Length
        $candidate = $base.Substring(0, [Math]::Min($base.Length, $room)).TrimEnd('.', '-', '_') + $suffix
    }
    $candidate
}
