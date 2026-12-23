function Test-SimilarName {
    <#
    .SYNOPSIS
        Liggen twee genormaliseerde namen hoogstens Limit tikfouten uit elkaar (letter te veel, te weinig of anders)?
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)] [string]$Left,
        [Parameter(Mandatory)] [string]$Right,
        [ValidateRange(0, 2)] [int]$Limit = 1
    )

    if ($Left -ceq $Right) { return $true }
    if (-not $Limit -or [math]::Abs($Left.Length - $Right.Length) -gt $Limit) { return $false }
    # Met hoogstens k fouten blijft minstens één van k+1 stukken intact: snel de meeste paren uitsluiten.
    $size = [math]::Floor($Left.Length / ($Limit + 1))
    if ($size) {
        $hit = $false
        for ($i = 0; $i -le $Limit -and -not $hit; $i++) {
            $piece = if ($i -eq $Limit) { $Left.Substring($i * $size) } else { $Left.Substring($i * $size, $size) }
            $hit = $Right.Contains($piece)
        }
        if (-not $hit) { return $false }
    }

    $previous = [int[]](0..$Right.Length)
    for ($i = 1; $i -le $Left.Length; $i++) {
        $row = [int[]]::new($Right.Length + 1)
        $row[0] = $i
        for ($j = 1; $j -le $Right.Length; $j++) {
            $cost = if ($Left[$i - 1] -ceq $Right[$j - 1]) { 0 } else { 1 }
            $row[$j] = [math]::Min([math]::Min($row[$j - 1], $previous[$j]) + 1, $previous[$j - 1] + $cost)
        }
        $previous = $row
    }
    $previous[$Right.Length] -le $Limit
}
