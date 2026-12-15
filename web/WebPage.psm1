Set-StrictMode -Version Latest
# HTML van de webinterface. Alle gegevens gaan door ConvertTo-WebText (HTML-codering); geen JavaScript.

$script:OperationLabel = @{
    Create = 'Aanmaken'; MoveClass = 'Klas wijzigen'; Disable = 'Uitschrijven'; EnsureClass = 'Klas voorzien'
    NewAccount = 'Aanmaken'; DisableAccount = 'Uitschrijven'
}
$script:StatusLabel = @{ Running = 'Bezig'; Succeeded = 'Gelukt'; PartiallyFailed = 'Deels mislukt'; Failed = 'Mislukt'; Skipped = 'Overgeslagen' }
$script:KindLabel = @{ Import = 'Import'; JaarOvergang = 'Jaarovergang'; Manual = 'Manueel' }
$script:PromotionLabel = @{ Promoted = 'Schuift door'; Pending = 'Wacht op klaskeuze'; Repeated = 'Blijver'; Graduated = 'Laatste jaar (uitschrijven)'; AlreadyDone = 'Al verwerkt' }
$script:RepeaterLabel = @{ Kept = 'Houdt klas'; KeptNotListed = 'Niet in lijst, blijft actief'; NotInState = 'Geen actieve leerling' }

function ConvertTo-WebText {
    <# .SYNOPSIS HTML-codering voor tekst en attributen. #>
    [OutputType([string])]
    param([AllowNull()] $Text)
    [Net.WebUtility]::HtmlEncode("$Text")
}

function Get-WebLabel {
    <# .SYNOPSIS Nederlands label voor een code, of de code zelf als die onbekend is. #>
    param([hashtable]$Map, [AllowNull()] $Key)
    if ($null -ne $Key -and $Map.ContainsKey("$Key")) { $Map["$Key"] } else { "$Key" }
}

function ConvertTo-WebTable {
    <# .SYNOPSIS Tabel uit kolomkoppen en rijen (arrays van cellen). Cellen worden gecodeerd, tenzij ze @{ Html = ... } zijn. #>
    [OutputType([string])]
    param([string[]]$Head, [object[]]$Row)

    $text = [Text.StringBuilder]::new('<div class="card"><table><thead><tr>')
    foreach ($h in $Head) { [void]$text.Append("<th scope=`"col`">$(ConvertTo-WebText $h)</th>") }
    [void]$text.Append('</tr></thead><tbody>')
    foreach ($r in $Row) {
        [void]$text.Append('<tr>')
        foreach ($cell in $r) {
            $html = if ($cell -is [hashtable]) { $cell.Html } else { ConvertTo-WebText $cell }
            [void]$text.Append("<td>$html</td>")
        }
        [void]$text.Append('</tr>')
    }
    [void]$text.Append('</tbody></table></div>')
    $text.ToString()
}

function ConvertTo-WebLayout {
    <# .SYNOPSIS Volledige pagina rond een HTML-fragment. #>
    [OutputType([string])]
    param([string]$Title, [string]$Active, [object[]]$Body, [int]$Refresh)

    $links = foreach ($item in @('/', 'Overzicht'), @('/import', 'Import'), @('/jaarovergang', 'Jaarovergang'), @('/runs', 'Runs')) {
        "<a href=`"$($item[0])`"$(if ($item[0] -eq $Active) { ' aria-current="page"' })>$($item[1])</a>"
    }
    @(
        '<!DOCTYPE html><html lang="nl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
        if ($Refresh) { "<meta http-equiv=`"refresh`" content=`"$Refresh`">" }
        "<title>$(ConvertTo-WebText $Title) - Leerlingenbeheer</title><link rel=`"stylesheet`" href=`"/style.css`"></head><body>"
        "<header><div><strong>Leerlingenbeheer</strong><nav aria-label=`"Hoofdmenu`">$(-join $links)</nav></div></header><main>"
        "<h1>$(ConvertTo-WebText $Title)</h1>"
        $Body
        '</main></body></html>'
    ) -join "`n"
}

function ConvertTo-WebList {
    <# .SYNOPSIS Kader met een titel en opsomming; niets bij een lege lijst. #>
    [OutputType([string])]
    param([string]$Class, [string]$Title, [string[]]$Item)
    if (-not $Item) { return }
    "<div class=`"$Class`" role=`"status`"><strong>$(ConvertTo-WebText $Title)</strong><ul>$(-join ($Item | ForEach-Object { "<li>$(ConvertTo-WebText $_)</li>" }))</ul></div>"
}

function ConvertTo-WebErrorBox {
    <# .SYNOPSIS Foutkader uit een exception, met de foute rijen van de lijst. #>
    [OutputType([string])]
    param([AllowNull()] [Exception]$Exception)
    if (-not $Exception) { return }
    $rows = @($Exception.Data['RowErrors'] | Where-Object { $_ } | Select-Object -First 50 | ForEach-Object { "<li>$(ConvertTo-WebText $_)</li>" })
    $message = (ConvertTo-WebText $Exception.Message) -replace '\r?\n', '<br>'
    "<div class=`"error`" role=`"alert`"><strong class=`"bad`">Geen plan gemaakt.</strong> $message$(if ($rows) { "<ul>$(-join $rows)</ul>" })</div>"
}

function ConvertTo-WebStatus {
    <# .SYNOPSIS Statuscel met kleur. #>
    param([AllowNull()] $Status)
    $css = switch ("$Status") { 'Succeeded' { 'ok' } 'Failed' { 'bad' } 'PartiallyFailed' { 'bad' } default { 'muted' } }
    @{ Html = "<span class=`"$css`">$(ConvertTo-WebText (Get-WebLabel $script:StatusLabel $Status))</span>" }
}

function ConvertTo-WebTime {
    <# .SYNOPSIS Tijdstip in de tijdzone van de server. #>
    param([AllowNull()] $Time)
    if ($Time) { ([datetime]$Time).ToLocalTime().ToString('dd/MM/yyyy HH:mm:ss', [cultureinfo]::InvariantCulture) } else { '' }
}

function ConvertTo-WebRunTable {
    <# .SYNOPSIS Tabel met runs, nieuwste eerst. #>
    param([object[]]$Run)
    if (-not $Run) { return '<p>Nog geen runs.</p>' }
    ConvertTo-WebTable -Head 'Gestart', 'Soort', 'Status', 'Gelukt', 'Mislukt', 'Overgeslagen' -Row @(foreach ($r in $Run) {
            $link = "<a href=`"/runs/$(ConvertTo-WebText $r.RunId)`">$(ConvertTo-WebTime $r.StartedAt)</a>"
            , @(@{ Html = $link }, "$(Get-WebLabel $script:KindLabel $r.Kind)$(if ($r.Preview) { ' (preview)' })", (ConvertTo-WebStatus $r.Status), $r.Succeeded, $r.Failed, $r.Skipped)
        })
}

function ConvertTo-WebOverviewPage {
    <# .SYNOPSIS Startscherm: actieve leerlingen, providers en laatste runs. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Overview)

    $providers = foreach ($p in $Overview.Providers) {
        , @($p.Name, @{ Html = $(if ($p.Enabled) { '<span class="ok">Aan</span>' } else { '<span class="muted">Uit</span>' }) })
    }
    ConvertTo-WebLayout -Title 'Overzicht' -Active '/' -Body @(
        "<p class=`"muted`">$(ConvertTo-WebText $Overview.SchoolName)</p>"
        if ($Overview.ConfigError) { "<div class=`"error`" role=`"alert`"><strong class=`"bad`">Configuratie niet bruikbaar.</strong> $(ConvertTo-WebText $Overview.ConfigError)</div>" }
        if ($Overview.Pending) { "<p class=`"notice`">$($Overview.Pending.Count) leerling(en) wachten nog op een klaskeuze. <a href=`"/jaarovergang`">Bekijk wie</a></p>" }
        '<div class="grid"><section><h2>Actieve leerlingen</h2><div class="card">'
        "<p class=`"number`">$($Overview.StudentCount)</p>"
        "<p class=`"muted`">$(if ($Overview.Classes) { ConvertTo-WebText (($Overview.Classes | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', ') } else { 'Nog geen leerlingen. Begin met een import.' })</p>"
        '</div></section><section><h2>Providers</h2>'
        if ($providers) { ConvertTo-WebTable -Head 'Naam', 'Status' -Row $providers } else { '<p>Geen providers gevonden.</p>' }
        '</section></div><h2>Laatste runs</h2>'
        ConvertTo-WebRunTable $Overview.Runs
    )
}

function ConvertTo-WebImportPage {
    <# .SYNOPSIS Formulier voor een leerlingenlijst. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string]$Token, [Exception]$Exception)

    ConvertTo-WebLayout -Title 'Import' -Active '/import' -Body @(
        '<p>Laad de volledige leerlingenlijst op. Je krijgt eerst een plan te zien; er wijzigt niets tot je het goedkeurt.</p>'
        ConvertTo-WebErrorBox $Exception
        '<p class="notice">Wie niet in de lijst staat, wordt uitgeschreven. Gebruik dus altijd de volledige lijst.</p>'
        '<form class="card" method="post" action="/import" enctype="multipart/form-data">'
        "<input type=`"hidden`" name=`"token`" value=`"$(ConvertTo-WebText $Token)`">"
        '<label for="list">Leerlingenlijst</label><input type="file" id="list" name="InputPath" accept=".csv,.xlsx" required>'
        '<p class="muted">CSV (UTF-8) of Excel (.xlsx), maximum 5 MB.</p>'
        '<button>Plan maken</button></form>'
    )
}

function ConvertTo-WebPromotionPage {
    <# .SYNOPSIS Formulier voor de jaarovergang en wie nog op een klaskeuze wacht. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string]$Token, [Parameter(Mandatory)] [hashtable]$Overview, [Exception]$Exception)

    ConvertTo-WebLayout -Title 'Jaarovergang' -Active '/jaarovergang' -Body @(
        '<p>Schuift alle actieve leerlingen door volgens de klassen in de configuratie (<code>ClassProgression</code>). Je krijgt eerst een plan te zien.</p>'
        ConvertTo-WebErrorBox $Exception
        if (-not $Overview.HasMapping) { '<p class="notice">In de configuratie staat nog geen <code>ClassProgression</code>.</p>' }
        '<form class="card" method="post" action="/jaarovergang" enctype="multipart/form-data">'
        "<input type=`"hidden`" name=`"token`" value=`"$(ConvertTo-WebText $Token)`">"
        "<label for=`"date`">Ingangsdatum</label><input type=`"date`" id=`"date`" name=`"EffectiveDate`" value=`"$($Overview.EffectiveDate.ToString('yyyy-MM-dd'))`" required>"
        '<p class="muted">Bepaalt ook het schooljaar. AD kent geen ingangsdatum en voert alles meteen uit.</p>'
        '<label for="choices">Keuzelijst (optioneel)</label><input type="file" id="choices" name="ChoicePath" accept=".csv">'
        '<p class="muted">CSV met Internnummer en Klas, voor klassen die splitsen.</p>'
        '<label for="repeaters">Blijverslijst (optioneel)</label><input type="file" id="repeaters" name="RepeaterPath" accept=".csv">'
        '<p class="muted">CSV met Internnummer. Blijvers houden hun klas.</p>'
        '<button>Plan maken</button></form>'
        '<h2>Wacht nog op een klaskeuze</h2>'
        if ($Overview.Pending) {
            ConvertTo-WebTable -Head 'Internnummer', 'Naam', 'Klas', 'Mogelijke klassen', 'Schooljaar' -Row @(foreach ($p in $Overview.Pending) {
                    , @($p.InternalNumber, $p.Name, $p.ClassCode, ($p.Targets -join ' of '), $p.SchoolYear)
                })
        }
        else { '<p>Niemand. Na een uitgevoerde jaarovergang staan hier de leerlingen zonder keuze.</p>' }
    )
}

function ConvertTo-WebReport {
    <# .SYNOPSIS Rapport per provider en de fouten van een run. #>
    param([object[]]$Report)
    if (-not $Report) { return '<p>Deze run bevat geen acties.</p>' }
    ConvertTo-WebTable -Head 'Provider', 'Gelukt', 'Mislukt', 'Overgeslagen' -Row @(foreach ($r in $Report) { , @($r.Provider, $r.Succeeded, $r.Failed, $r.Skipped) })
    ConvertTo-WebList -Class 'error' -Title 'Fouten' -Item @(foreach ($r in $Report) { foreach ($err in $r.Errors) { "$($r.Provider): $err" } })
}

function ConvertTo-WebPlanPage {
    <#
    .SYNOPSIS
        Plan met waarschuwingen en knop, voortgang of rapport, naargelang de status van het plan.
    .PARAMETER Problem
        Waarom een open plan niet meer uitgevoerd mag worden (Get-WebPlanProblem).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Entry,
        [Parameter(Mandatory)] [string]$Token,
        [string]$Problem,
        $Run,
        [object[]]$Report = @()
    )

    $plan = $Entry.Plan
    $isPromotion = $plan.Kind -eq 'JaarOvergang'
    $active = if ($isPromotion) { '/jaarovergang' } else { '/import' }
    $count = @($plan.Items).Count
    $intro = "<p class=`"muted`">$(if ($Entry.Source) { "Lijst: $(ConvertTo-WebText $Entry.Source). " })$(@($plan.Students).Count) leerling(en) in het plan.$(if ($plan.EffectiveDate) { " Ingangsdatum $($plan.EffectiveDate.ToString('dd/MM/yyyy', [cultureinfo]::InvariantCulture))." }) Providers: $(ConvertTo-WebText ($plan.Providers -join ', ')).</p>"

    if ($Entry.Status -eq 'Running') {
        $done = $Run.Succeeded + $Run.Failed + $Run.Skipped
        return ConvertTo-WebLayout -Title 'Plan wordt uitgevoerd' -Active $active -Refresh 2 -Body @(
            $intro
            "<div class=`"card`"><label for=`"p`">$done van $count acties</label><progress id=`"p`" max=`"$count`" value=`"$done`"></progress></div>"
            '<p class="muted">Deze pagina ververst vanzelf. Je mag ze sluiten; stop de server niet tijdens de uitvoering.</p>'
        )
    }

    if ($Entry.Status -in 'Done', 'Failed') {
        $title = if ($Entry.Status -eq 'Failed') { 'Uitvoering afgebroken' } elseif ($Run.Status -eq 'Succeeded') { 'Plan uitgevoerd' } else { 'Plan uitgevoerd met fouten' }
        return ConvertTo-WebLayout -Title $title -Active $active -Body @(
            $intro
            if ($Entry.Message) { "<div class=`"error`" role=`"alert`"><strong class=`"bad`">Fout.</strong> $(ConvertTo-WebText $Entry.Message)</div>" }
            if ($Entry.RunId) {
                '<h2>Rapport</h2>'
                ConvertTo-WebReport $Report
                if ($Run.Failed) { '<p>Mislukte acties: los de oorzaak op en maak een nieuw plan met dezelfde invoer. Wat gelukt is, wordt niet herhaald.</p>' }
                "<p><a href=`"/runs/$(ConvertTo-WebText $Entry.RunId)`">Alle acties van deze run</a></p>"
            }
            if ($Entry.PasswordPath -or $Entry.RollbackPath) {
                '<h2>Bestanden op de server</h2><div class="card">'
                if ($Entry.PasswordPath) { "<p>Startwachtwoorden: <code>$(ConvertTo-WebText $Entry.PasswordPath)</code></p><p class=`"muted`">Bewaar veilig en verwijder na het uitdelen.</p>" }
                if ($Entry.RollbackPath) { "<p>Rollback-bestand: <code>$(ConvertTo-WebText $Entry.RollbackPath)</code></p><p class=`"muted`">Bevat persoonsgegevens. Terugdraaien: dit bestand importeren en daarna in PowerShell <code>Undo-Promotion</code> met run <code>$(ConvertTo-WebText $Entry.RunId)</code>.</p>" }
                '</div>'
            }
        )
    }

    if ($Entry.Status -eq 'Refused') { $Problem = $Entry.Message }
    $names = @{}
    foreach ($s in @($plan.Students) + @($plan.Leavers)) { $names[$s.InternalNumber] = "$($s.FirstName) $($s.LastName)" }
    ConvertTo-WebLayout -Title "Plan: $(Get-WebLabel $script:KindLabel $plan.Kind)" -Active $active -Body @(
        $intro
        if ($Problem) { "<div class=`"error`" role=`"alert`"><strong class=`"bad`">Dit plan kan niet uitgevoerd worden.</strong> $(ConvertTo-WebText $Problem)</div>" }
        ConvertTo-WebList -Class 'notice' -Title 'Waarschuwingen' -Item $Entry.Warnings
        if ($count) {
            '<h2>Samenvatting</h2>'
            ConvertTo-WebTable -Head 'Provider', 'Actie', 'Aantal' -Row @(foreach ($g in $plan.Items | Group-Object Provider, Operation | Sort-Object Name) {
                    , @($g.Group[0].Provider, (Get-WebLabel $script:OperationLabel $g.Group[0].Operation), $g.Count)
                })
        }
        else { '<p><strong>Niets te doen.</strong> Alles is al in orde.</p>' }
        if ($Problem -or -not $count) { "<a class=`"button`" href=`"$active`">Nieuw plan maken</a>" }
        else {
            "<form method=`"post`" action=`"/plan/$(ConvertTo-WebText $Entry.Id)`"><input type=`"hidden`" name=`"token`" value=`"$(ConvertTo-WebText $Token)`">"
            "<button>Goedkeuren en $count actie(s) uitvoeren</button></form>"
        }
        if ($plan.Promotions) {
            '<h2>Doorschuiven</h2>'
            ConvertTo-WebTable -Head 'Status', 'Aantal' -Row @(foreach ($g in $plan.Promotions | Group-Object Status | Sort-Object Name) { , @((Get-WebLabel $script:PromotionLabel $g.Name), $g.Count) })
            $special = @($plan.Promotions | Where-Object Status -In 'Pending', 'Repeated' | Sort-Object Status, FromClass, InternalNumber)
            if ($special) {
                '<h2>Wacht op klaskeuze en blijvers</h2>'
                ConvertTo-WebTable -Head 'Internnummer', 'Naam', 'Klas', 'Status' -Row @(foreach ($p in $special) { , @($p.InternalNumber, $names[$p.InternalNumber], $p.FromClass, (Get-WebLabel $script:PromotionLabel $p.Status)) })
            }
        }
        if ($plan.Repeaters) {
            '<h2>Blijvers</h2>'
            ConvertTo-WebTable -Head 'Internnummer', 'Klas', 'Status' -Row @(foreach ($r in $plan.Repeaters) { , @($r.InternalNumber, $r.CurrentClass, (Get-WebLabel $script:RepeaterLabel $r.Status)) })
        }
        if ($count) {
            '<h2>Acties</h2>'
            ConvertTo-WebTable -Head 'Provider', 'Actie', 'Internnummer', 'Naam', 'Gebruikersnaam', 'Klas', 'Reden' -Row @(foreach ($i in $plan.Items | Sort-Object Provider, Operation, InternalNumber, ClassCode) {
                    , @($i.Provider, (Get-WebLabel $script:OperationLabel $i.Operation), $i.InternalNumber, $(if ($i.InternalNumber) { $names[$i.InternalNumber] }), $i.Username, $i.ClassCode, $i.Reason)
                })
        }
    )
}

function ConvertTo-WebRunListPage {
    <# .SYNOPSIS Lijst met runs. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([object[]]$Run = @())
    ConvertTo-WebLayout -Title 'Runs' -Active '/runs' -Body @(
        '<p>De laatste 100 runs, ook die van het script. Klik op een tijdstip voor het rapport.</p>'
        ConvertTo-WebRunTable $Run
    )
}

function ConvertTo-WebRunPage {
    <# .SYNOPSIS Rapport, fouten en alle acties van één run. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] $Run, [object[]]$Report = @())

    ConvertTo-WebLayout -Title "Run: $(Get-WebLabel $script:KindLabel $Run.Kind)$(if ($Run.Preview) { ' (preview)' })" -Active '/runs' -Body @(
        "<p>Status: $((ConvertTo-WebStatus $Run.Status).Html)</p>"
        "<p class=`"muted`">Gestart $(ConvertTo-WebTime $Run.StartedAt)$(if ($Run.FinishedAt) { ", klaar $(ConvertTo-WebTime $Run.FinishedAt)" }). Run-ID <code>$(ConvertTo-WebText $Run.RunId)</code></p>"
        '<h2>Rapport</h2>'
        ConvertTo-WebReport $Report
        if ($Report) {
            '<h2>Acties</h2>'
            ConvertTo-WebTable -Head 'Tijd', 'Provider', 'Actie', 'Doel', 'Resultaat', 'Melding' -Row @(foreach ($a in $Run.Audit) {
                    , @((ConvertTo-WebTime $a.timestamp), $a.provider, (Get-WebLabel $script:OperationLabel $a.operation), $a.target, (ConvertTo-WebStatus $a.status), $a.message)
                })
        }
    )
}

function ConvertTo-WebMessagePage {
    <# .SYNOPSIS Eenvoudige pagina met een melding (fout 403, 404, 500). #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string]$Title, [Parameter(Mandatory)] [string]$Message)
    ConvertTo-WebLayout -Title $Title -Active '' -Body "<p>$(ConvertTo-WebText $Message)</p>"
}

Export-ModuleMember -Function ConvertTo-WebText, ConvertTo-WebOverviewPage, ConvertTo-WebImportPage, ConvertTo-WebPromotionPage, ConvertTo-WebPlanPage,
ConvertTo-WebRunListPage, ConvertTo-WebRunPage, ConvertTo-WebMessagePage
