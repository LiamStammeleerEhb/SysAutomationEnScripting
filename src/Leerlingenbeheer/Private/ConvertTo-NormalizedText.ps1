function ConvertTo-NormalizedText {
    <#
    .SYNOPSIS
        Trimt en reduceert meervoudige spaties. Met -AsciiOnly: accenten weg, enkel [a-z0-9], lowercase.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Text,

        [switch]$AsciiOnly
    )

    process {
        if ([string]::IsNullOrWhiteSpace($Text)) { return '' }

        $clean = ($Text.Trim() -replace '\s+', ' ')
        if (-not $AsciiOnly) { return $clean }

        $decomposed = $clean.Normalize([Text.NormalizationForm]::FormD)
        $builder = [Text.StringBuilder]::new()
        foreach ($char in $decomposed.ToCharArray()) {
            if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($char) -ne
                [Globalization.UnicodeCategory]::NonSpacingMark) {
                [void]$builder.Append($char)
            }
        }
        ($builder.ToString().ToLowerInvariant() -replace '[^a-z0-9]', '')
    }
}
