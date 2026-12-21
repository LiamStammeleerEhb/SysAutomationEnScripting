#Requires -Version 7.2
# Draait unit-tests en PSScriptAnalyzer met compacte output. Exitcode 1 bij fouten (bruikbaar in CI).
param([string]$Path = "$PSScriptRoot/../tests/Unit")

$root = Resolve-Path "$PSScriptRoot/.."
$result = Invoke-Pester -Path $Path -PassThru -Output None
"Pester: $($result.PassedCount) geslaagd, $($result.FailedCount) mislukt"
$result.Failed | ForEach-Object { "  FAIL $($_.ExpandedPath): $($_.ErrorRecord[0])" }

# Een testbestand dat niet laadt (bv. syntaxfout), telt niet als mislukte test: apart melden, anders lijkt alles in orde.
$broken = @($result.FailedContainers)
$broken | ForEach-Object { "  FAIL testbestand laadt niet: $($_.Item): $("$($_.ErrorRecord[0])".Split("`n")[0])" }
$failedBlocks = @($result.FailedBlocks)
$failedBlocks | ForEach-Object { "  FAIL blok $($_.ExpandedPath): $($_.ErrorRecord[0])" }

$issues = "$root/src", "$root/providers", "$root/mock", "$root/web", "$root/scripts" | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Recurse -Settings "$root/PSScriptAnalyzerSettings.psd1" }
"ScriptAnalyzer: $(@($issues).Count) issue(s)"
$issues | ForEach-Object { "  $($_.RuleName) $($_.ScriptName):$($_.Line) $($_.Message)" }

if ($result.FailedCount -or $broken -or $failedBlocks -or $issues) { exit 1 }
