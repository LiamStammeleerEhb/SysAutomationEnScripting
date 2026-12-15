Set-StrictMode -Version Latest
# Webpagina van de testapp (enkel lezen). Alles wat uit de state komt wordt HTML-gecodeerd.

$script:StatusLabel = @{ active = 'Actief'; inactive = 'Inactief'; administrative = 'Administratief'; unregistered = 'Uitgeschreven' }

$script:Style = @'
:root { color-scheme: light dark; --bg:#f4f5f7; --card:#fff; --text:#1d2430; --muted:#5d6878; --line:#dde1e7; --ok:#17693a; --bad:#b3261e; --warn:#fff3cd; --warntext:#5c4400 }
@media (prefers-color-scheme: dark) { :root { --bg:#14181f; --card:#1e242e; --text:#e8ebf0; --muted:#a2adbd; --line:#343c49; --ok:#7bd69b; --bad:#ff9d94; --warn:#4a3a08; --warntext:#ffe9a8 } }
* { box-sizing:border-box } body { margin:0; background:var(--bg); color:var(--text); font:16px/1.5 system-ui,sans-serif }
main { max-width:1200px; margin:auto; padding:24px } h1 { margin:0; font-size:26px } h2 { margin:32px 0 12px; font-size:20px } h3 { margin:0 0 8px; font-size:17px }
p { margin:4px 0 } .muted { color:var(--muted) } .ok { color:var(--ok) } .bad { color:var(--bad) }
.fault { background:var(--warn); color:var(--warntext); padding:12px 16px; border-radius:8px; margin-top:16px }
.grid { display:grid; grid-template-columns:repeat(auto-fill,minmax(330px,1fr)); gap:16px }
.card { background:var(--card); border:1px solid var(--line); border-radius:8px; padding:16px; overflow-x:auto }
table { width:100%; border-collapse:collapse; font-size:15px } th,td { text-align:left; padding:6px 8px 6px 0; border-top:1px solid var(--line); vertical-align:top } th { color:var(--muted); font-weight:600; border:0 }
'@

function ConvertTo-MockPage {
    <# .SYNOPSIS HTML-overzicht: klassen met leerlingen, actieve storing en logboek. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$State, [object[]]$Call = @())

    $e = { param($text) [Net.WebUtility]::HtmlEncode("$text") }
    $users = @($State.Users.Values)
    $enrolled = @($users | Where-Object { $_.Status -ne 'unregistered' })
    $left = @($users | Where-Object { $_.Status -eq 'unregistered' } | Sort-Object { $_.LastName }, { $_.FirstName })
    $classes = @($State.Classes.Values | Where-Object { $_.type -eq 'K' } | Sort-Object { $_.code })

    $table = {
        param($rows, [bool]$showClass)
        $head = if ($showClass) { '<th>Laatste klas</th>' } else { '' }
        "<table><thead><tr><th>Nr.</th><th>Naam</th><th>Gebruikersnaam</th>$head<th>Status</th></tr></thead><tbody>"
        foreach ($u in $rows) {
            $class = if ($showClass) { "<td>$(& $e $u.Class)</td>" } else { '' }
            $css = if ($u.Status -eq 'active') { 'ok' } else { 'bad' }
            "<tr><td>$(& $e $u.InternalNumber)</td><td>$(& $e "$($u.FirstName) $($u.LastName)")</td><td>$(& $e $u.Username)</td>$class" +
            "<td class=`"$css`">$(& $e $script:StatusLabel[$u.Status])</td></tr>"
        }
        '</tbody></table>'
    }

    $filled = foreach ($class in $classes) {
        $members = @($enrolled | Where-Object { $_.Class -eq $class.code } | Sort-Object { $_.LastName }, { $_.FirstName })
        if ($members) { "<section class=`"card`"><h3>$(& $e $class.code) <span class=`"muted`">($($members.Count))</span></h3>$(& $table $members $false)</section>" }
    }
    $empty = @($classes | Where-Object { $_.code -notin @($enrolled | ForEach-Object { $_.Class }) } | ForEach-Object { & $e $_.code })
    $noClass = @($enrolled | Where-Object { -not $_.Class })

    $fault = $State.Fault
    $faultText = switch ($fault.Mode) {
        'Error' { 'elke oproep geeft een serverfout' }
        'ErrorCode' { "antwoord is foutcode $($fault.ErrorCode) ($($State.ErrorCodes[$fault.ErrorCode]))" }
        'Slow' { "antwoord komt $($fault.DelaySeconds) seconden later" }
    }
    $scope = if ($fault.Method) { " Enkel voor $($fault.Method)." } else { '' }

    @(
        '<!DOCTYPE html><html lang="nl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
        "<meta http-equiv=`"refresh`" content=`"5`"><title>Testplatform leerlingen</title><style>$script:Style</style></head><body><main>"
        '<h1>Testplatform leerlingen</h1><p class="muted">Nabootsing van een schoolplatform met fictieve leerlingen. Ververst elke 5 seconden.</p>'
        "<p><strong>$($enrolled.Count)</strong> ingeschreven, <strong>$($left.Count)</strong> uitgeschreven</p>"
        if ($faultText) { "<p class=`"fault`" role=`"status`"><strong>Storing actief:</strong> $(& $e "$faultText.$scope")</p>" }
        '<h2>Klassen</h2>'
        if ($filled) { "<div class=`"grid`">$(-join $filled)</div>" } else { '<p>Nog geen leerlingen in een klas.</p>' }
        if ($empty) { "<p class=`"muted`">Lege klassen: $($empty -join ', ')</p>" }
        if ($noClass) { "<h2>Zonder klas</h2><div class=`"card`">$(& $table $noClass $false)</div>" }
        if ($left) { "<h2>Uitgeschreven</h2><div class=`"card`">$(& $table $left $true)</div>" }
        '<h2>Laatste oproepen</h2>'
        if ($Call) {
            '<div class="card"><table><thead><tr><th>Tijd (UTC)</th><th>Methode</th><th>Doel</th><th>Resultaat</th></tr></thead><tbody>'
            foreach ($c in $Call) {
                $css = if ($c.ok) { 'ok' } else { 'bad' }
                $time = ([datetime]$c.at).ToUniversalTime().ToString('dd/MM HH:mm:ss', [cultureinfo]::InvariantCulture)
                "<tr><td>$time</td><td>$(& $e $c.method)</td><td>$(& $e $c.target)</td><td class=`"$css`">$(& $e $c.result)</td></tr>"
            }
            '</tbody></table></div>'
        }
        else { '<p>Nog geen oproepen ontvangen.</p>' }
        '</main></body></html>'
    ) -join "`n"
}

Export-ModuleMember -Function ConvertTo-MockPage
