#Requires -Version 7.2
# Draait unit-tests en PSScriptAnalyzer met compacte output. Exitcode 1 bij fouten (bruikbaar in CI).
param([string]$Path = "$PSScriptRoot/../tests/Unit")

$root = Resolve-Path "$PSScriptRoot/.."
$result = Invoke-Pester -Path $Path -PassThru -Output None
"Pester: $($result.PassedCount) geslaagd, $($result.FailedCount) mislukt"
$result.Failed | ForEach-Object { "  FAIL $($_.ExpandedPath): $($_.ErrorRecord[0])" }

$issues = Invoke-ScriptAnalyzer -Path "$root/src" -Recurse -Settings "$root/PSScriptAnalyzerSettings.psd1"
"ScriptAnalyzer: $(@($issues).Count) issue(s)"
$issues | ForEach-Object { "  $($_.RuleName) $($_.ScriptName):$($_.Line) $($_.Message)" }

if ($result.FailedCount -or $issues) { exit 1 }
