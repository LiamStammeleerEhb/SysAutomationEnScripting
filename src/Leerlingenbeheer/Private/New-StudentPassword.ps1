function New-StudentPassword {
    <#
    .SYNOPSIS
        Genereert een willekeurig startwachtwoord als SecureString (CSPRNG, geen verwarrende tekens).
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een object in het geheugen.')]
    [OutputType([securestring])]
    param(
        [ValidateRange(8, 128)]
        [int]$Length = 12
    )

    # Geen 0/O, 1/l/I: leerlingen typen dit over van papier.
    $sets = 'ABCDEFGHJKLMNPQRSTUVWXYZ', 'abcdefghijkmnopqrstuvwxyz', '23456789', '!?#%+-'
    $all = -join $sets
    $rng = [Security.Cryptography.RandomNumberGenerator]

    # Eén teken uit elke set, rest uit alles, daarna schudden (Fisher-Yates).
    $chars = [Collections.Generic.List[char]]::new()
    foreach ($set in $sets) { $chars.Add($set[$rng::GetInt32($set.Length)]) }
    while ($chars.Count -lt $Length) { $chars.Add($all[$rng::GetInt32($all.Length)]) }
    for ($i = $chars.Count - 1; $i -gt 0; $i--) {
        $j = $rng::GetInt32($i + 1)
        $chars[$i], $chars[$j] = $chars[$j], $chars[$i]
    }
    # Nooit een leesteken vooraan: Excel leest '+' en '-' in de wachtwoordexport als formule.
    while ($sets[3].Contains($chars[0])) {
        $j = $rng::GetInt32($chars.Count)
        $chars[0], $chars[$j] = $chars[$j], $chars[0]
    }

    $secure = [securestring]::new()
    foreach ($c in $chars) { $secure.AppendChar($c) }
    $chars.Clear()
    $secure.MakeReadOnly()
    $secure
}
