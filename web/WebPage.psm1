Set-StrictMode -Version Latest
# HTML van de webinterface. Alle gegevens gaan door ConvertTo-WebText (HTML-codering); geen JavaScript.

$script:OperationLabel = @{
    Create = 'Aanmaken'; MoveClass = 'Klas wijzigen'; Disable = 'Uitschrijven'; EnsureClass = 'Klas aanmaken als ze nog niet bestaat'
    NewAccount = 'Aanmaken'; DisableAccount = 'Uitschrijven'
}
$script:StatusLabel = @{ Running = 'Bezig'; Succeeded = 'Gelukt'; PartiallyFailed = 'Deels mislukt'; Failed = 'Mislukt'; Skipped = 'Overgeslagen' }
$script:KindLabel = @{ Import = 'Import'; JaarOvergang = 'Jaarovergang'; Manual = 'Manueel' }
$script:PromotionLabel = @{ Promoted = 'Schuift door'; Pending = 'Nog niet beslist'; Repeated = 'Blijft zitten'; Graduated = 'Laatste jaar (uitschrijven)'; AlreadyDone = 'Al verwerkt' }
$script:StudentLabel = @{ Active = 'Actief'; Left = 'Uitgeschreven' }
$script:AccountLabel = @{ Active = 'Actief'; Disabled = 'Uitgeschakeld'; None = 'Geen account' }
$script:DeviationLabel = @{ NoAccount = 'geen account'; Disabled = 'account uitgeschakeld'; OtherClass = 'andere klas'; StillActive = 'nog actief na uitschrijving' }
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
    # -Class: andere klassen voor het kader, bv. 'card menus' (geen scrollbalk, zodat een menu er buiten mag vallen).
    param([object[]]$Head, [object[]]$Row, [string]$Class = 'card')

    $text = [Text.StringBuilder]::new("<div class=`"$Class`"><table><thead><tr>")
    foreach ($h in $Head) { [void]$text.Append("<th scope=`"col`">$(if ($h -is [hashtable]) { $h.Html } else { ConvertTo-WebText $h })</th>") }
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
    # -Narrow: smalle kaart in het midden, voor aanmelden, setup en wachtwoord. -Lead: korte uitleg onder de titel.
    param([string]$Title, [string]$Active, [object[]]$Body, [int]$Refresh, [AllowNull()] [hashtable]$Session, [switch]$Narrow, [string]$Lead, [string]$SchoolName)

    # Het menu toont enkel wat mag; de server controleert zelf (Get-WebAccess).
    $user = if ($Session) { $Session.User }
    $items = @(
        if (-not $user) { }
        elseif (-not $user.MustChangePassword) {
            , @('/', 'Overzicht'); , @('/leerlingen', 'Leerlingen')
            if ($user.Role -eq 'Beheerder') { , @('/import', 'Import'); , @('/jaarovergang', 'Jaarovergang') }
            , @('/runs', 'Runs')
        }
    )
    # data-label: de vette tekst neemt al plaats in (style.css), zodat het menu niet verspringt bij het actieve item.
    $links = foreach ($item in $items) { "<a href=`"$($item[0])`" data-label=`"$($item[1])`"$(if ($item[0] -eq $Active) { ' aria-current="page"' })>$($item[1])</a>" }
    $nav = if ($links) { "<nav aria-label=`"Hoofdmenu`">$(-join $links)</nav>" }
    # Accountmenu zonder JavaScript: <details> klapt open en dicht.
    $account = if ($user) {
        $name = ConvertTo-WebText $user.DisplayName
        # Beheer van de website zelf staat hier, niet in het hoofdmenu.
        $admin = if ($user.Role -eq 'Beheerder' -and -not $user.MustChangePassword) {
            "<a href=`"/extensies`"$(if ($Active -eq '/extensies') { ' aria-current="page"' })>Extensies</a>" +
            "<a href=`"/gebruikers`"$(if ($Active -eq '/gebruikers') { ' aria-current="page"' })>Gebruikers</a><hr>"
        }
        "<details class=`"account$(if ($Active -in '/extensies', '/gebruikers', '/wachtwoord') { ' current' })`"><summary aria-label=`"Account van $name`">$name</summary><div class=`"account-menu`">" +
        "<p><strong>$name</strong><span class=`"muted`">$(ConvertTo-WebText $user.Role)</span></p>" +
        "$admin<a href=`"/wachtwoord`"$(if ($Active -eq '/wachtwoord') { ' aria-current="page"' })>Wachtwoord wijzigen</a>" +
        "<form method=`"post`" action=`"/uitloggen`">$(ConvertTo-WebTokenField $Session.Token)<input type=`"submit`" value=`"Afmelden`"></form></div></details>"
    }
    @(
        '<!DOCTYPE html><html lang="nl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
        if ($Refresh) { "<meta http-equiv=`"refresh`" content=`"$Refresh`">" }
        "<title>$(ConvertTo-WebText $Title) - Leerlingenbeheer</title><link rel=`"stylesheet`" href=`"/style.css`"></head><body>"
        "<header><div><strong>Leerlingenbeheer</strong>$nav$account</div></header>"
        if ($Narrow) { '<main class="narrow"><div class="panel">' } else { '<main>' }
        if ($Narrow -and $SchoolName) { "<p class=`"eyebrow`">$(ConvertTo-WebText $SchoolName)</p>" }
        "<h1>$(ConvertTo-WebText $Title)</h1>"
        if ($Lead) { "<p class=`"lead`">$(ConvertTo-WebText $Lead)</p>" }
        $Body
        if ($Narrow) { '</div></main></body></html>' } else { '</main></body></html>' }
    ) -join "`n"
}

function ConvertTo-WebList {
    <# .SYNOPSIS Kader met een titel en opsomming; niets bij een lege lijst. #>
    [OutputType([string])]
    param([string]$Class, [string]$Title, [string[]]$Item)
    if (-not $Item) { return }
    "<div class=`"$Class`" role=`"status`"><strong>$(ConvertTo-WebText $Title)</strong><ul>$(-join ($Item | ForEach-Object { "<li>$(ConvertTo-WebText $_)</li>" }))</ul></div>"
}

function ConvertTo-WebSelect {
    <# .SYNOPSIS Keuzelijst. Option = arrays van waarde en tekst, of enkel een waarde. #>
    [OutputType([string])]
    param([string]$Name, [string]$Id, [string]$Label, [object[]]$Option, [AllowNull()] [string]$Selected, [switch]$Required)
    $items = foreach ($o in $Option) {
        $value = @($o)[0]
        $text = @($o)[-1]
        $mark = if ("$value" -eq "$Selected") { ' selected' }
        "<option value=`"$(ConvertTo-WebText $value)`"$mark>$(ConvertTo-WebText $text)</option>"
    }
    $attributes = "name=`"$(ConvertTo-WebText $Name)`""
    if ($Id) { $attributes += " id=`"$(ConvertTo-WebText $Id)`"" }
    if ($Label) { $attributes += " aria-label=`"$(ConvertTo-WebText $Label)`"" }
    if ($Required) { $attributes += ' required' }
    "<select $attributes>$(-join $items)</select>"
}

function ConvertTo-WebTokenField {
    <# .SYNOPSIS Verborgen veld met het CSRF-token. #>
    [OutputType([string])]
    param([string]$Token)
    "<input type=`"hidden`" name=`"token`" value=`"$(ConvertTo-WebText $Token)`">"
}

function ConvertTo-WebQuery {
    <# .SYNOPSIS URL met queryparameters; lege waarden vallen weg. Nog te coderen met ConvertTo-WebText in een attribuut. #>
    [OutputType([string])]
    param([string]$Path, [Collections.IDictionary]$Value)
    $parts = @(foreach ($key in $Value.Keys) { if ("$($Value[$key])") { "$key=$([uri]::EscapeDataString("$($Value[$key])"))" } })
    if ($parts) { "$Path`?$($parts -join '&')" } else { $Path }
}

function ConvertTo-WebStudentLink {
    <# .SYNOPSIS Tabelcel met een link naar de detailpagina. #>
    param([AllowNull()] $InternalNumber, [AllowNull()] $Text)
    $url = ConvertTo-WebQuery '/leerling' @{ nummer = $InternalNumber }
    @{ Html = "<a href=`"$(ConvertTo-WebText $url)`">$(ConvertTo-WebText $Text)</a>" }
}

function Test-WebAdmin {
    <# .SYNOPSIS Hoort deze sessie bij een Beheerder? Enkel om knoppen en links te tonen. #>
    [OutputType([bool])]
    param([AllowNull()] [hashtable]$Session)
    [bool]($Session -and $Session.User -and $Session.User.Role -eq 'Beheerder')
}

function ConvertTo-WebErrorBox {
    <# .SYNOPSIS Foutkader uit een exception, met de foute rijen van de lijst. #>
    [OutputType([string])]
    param([AllowNull()] [Exception]$Exception, [string]$Title = 'Geen plan gemaakt.')
    if (-not $Exception) { return }
    $rows = @($Exception.Data['RowErrors'] | Where-Object { $_ } | Select-Object -First 50 | ForEach-Object { "<li>$(ConvertTo-WebText $_)</li>" })
    $message = (ConvertTo-WebText $Exception.Message) -replace '\r?\n', '<br>'
    "<div class=`"error`" role=`"alert`"><strong class=`"bad`">$(ConvertTo-WebText $Title)</strong> $message$(if ($rows) { "<ul>$(-join $rows)</ul>" })</div>"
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

function Get-WebInitiator {
    <# .SYNOPSIS Wie een run startte. #>
    [OutputType([string])]
    param([Parameter(Mandatory)] $Run)
    if ($Run.Initiator) { $Run.Initiator } else { 'Onbekend' }
}

function ConvertTo-WebRunTable {
    <# .SYNOPSIS Tabel met runs, nieuwste eerst. #>
    param([object[]]$Run)
    if (-not $Run) { return '<p>Nog geen runs.</p>' }
    ConvertTo-WebTable -Head 'Gestart', 'Door', 'Soort', 'Status', 'Gelukt', 'Mislukt', 'Overgeslagen' -Row @(foreach ($r in $Run) {
            $link = "<a href=`"/runs/$(ConvertTo-WebText $r.RunId)`">$(ConvertTo-WebTime $r.StartedAt)</a>"
            , @(@{ Html = $link }, (Get-WebInitiator $r), "$(Get-WebLabel $script:KindLabel $r.Kind)$(if ($r.Preview) { ' (preview)' })", (ConvertTo-WebStatus $r.Status), $r.Succeeded, $r.Failed, $r.Skipped)
        })
}

function ConvertTo-WebOverviewPage {
    <# .SYNOPSIS Startscherm: actieve leerlingen, providers en laatste runs. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Overview, [hashtable]$Session)

    $providers = foreach ($p in $Overview.Providers) {
        , @($p.Name, @{ Html = $(if ($p.Enabled) { '<span class="ok">Aan</span>' } else { '<span class="muted">Uit</span>' }) })
    }
    ConvertTo-WebLayout -Session $Session -Title 'Overzicht' -Active '/' -Body @(
        "<p class=`"muted`">$(ConvertTo-WebText $Overview.SchoolName)</p>"
        if ($Overview.ConfigError) { "<div class=`"error`" role=`"alert`"><strong class=`"bad`">Configuratie niet bruikbaar.</strong> $(ConvertTo-WebText $Overview.ConfigError)</div>" }
        if ($Overview.Pending) { "<p class=`"notice`">$($Overview.Pending.Count) leerling(en) zijn nog niet beslist voor de jaarovergang.$(if (Test-WebAdmin $Session) { ' <a href="/jaarovergang">Bekijk wie</a>' })</p>" }
        '<p class="muted">Actieve leerlingen is de gewenste toestand (laatste lijst en wijzigingen). Een mislukte actie staat bij de afwijkingen.</p>'
        '<div class="grid"><section><h2>Actieve leerlingen</h2><div class="card">'
        "<p class=`"number`">$($Overview.StudentCount)</p>"
        "<p class=`"muted`">$(if ($Overview.Classes) { ConvertTo-WebText (($Overview.Classes | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', ') } else { 'Nog geen leerlingen. Een beheerder begint met een import.' })</p>"
        '<p><a class="button" href="/leerlingen/toevoegen">Leerling toevoegen</a></p><p><a href="/leerlingen">Alle leerlingen</a></p>'
        '</div></section><section><h2>Wijkt af op een platform</h2><div class="card">'
        "<p class=`"number$(if ($Overview.DeviatingCount) { ' bad' })`">$($Overview.DeviatingCount)</p>"
        if ($Overview.DeviatingCount) {
            "<ul>$(-join ($Overview.Deviations | ForEach-Object { "<li>$(ConvertTo-WebText "$($_.Provider): $($_.Count) $(Get-WebLabel $script:DeviationLabel $_.Deviation)")</li>" }))</ul>"
            '<p><a href="/leerlingen?status=afwijkend">Bekijk wie</a></p>'
        }
        elseif ($Overview.ConfigError) { '<p class="muted">Niet te bepalen zonder bruikbare configuratie.</p>' }
        else { '<p class="muted">Volgens de laatste acties is elk account zoals gewenst.</p>' }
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
    param([Parameter(Mandatory)] [hashtable]$Session, [Exception]$Exception)

    ConvertTo-WebLayout -Session $Session -Title 'Import' -Active '/import' -Body @(
        '<p>Je krijgt eerst een plan te zien; er wijzigt niets tot je het goedkeurt. Gaat het om één leerling? Gebruik dan <a href="/leerlingen/toevoegen">Leerling toevoegen</a>.</p>'
        ConvertTo-WebErrorBox $Exception
        '<form class="card" method="post" action="/import" enctype="multipart/form-data">'
        ConvertTo-WebTokenField $Session.Token
        '<label for="list">Leerlingenlijst</label><input type="file" id="list" name="InputPath" accept=".csv,.xlsx" required>'
        '<p>Leerlingen uit de lijst worden toegevoegd of bijgewerkt. Wie niet in de lijst staat, blijft zoals hij is.</p>'
        '<p class="muted">CSV of Excel (.xlsx), maximum 5 MB. CSV bij voorkeur als "CSV UTF-8"; een lijst in Windows-codering wordt ook gelezen, met een waarschuwing.</p>'
        '<p><strong>Verplichte kolommen:</strong> Voornaam, Naam en Klas. Optioneel: Geboortedatum, Gebruikersnaam, Internnummer en Groep.</p>'
        '<p class="muted">Leerlingenbeheer geeft elke leerling zelf een nummer. Zonder nummer in de lijst herkent het een leerling op zijn naam; bij twijfel vraagt het wie het is.</p>'
        '<p class="muted">Worden ook herkend: Stamboeknummer, Achternaam, Familienaam, Klascode en de namen uit <code>ColumnMap</code> in de configuratie.</p>'
        # Dichtgeklapt en nooit vooraf aangevinkt: uitschrijven is een bewuste keuze.
        '<details class="other"><summary>Anders…</summary>'
        '<label class="option"><input type="checkbox" name="volledig" value="ja"> <span>Dit is de volledige lijst van de school<small>Wie er niet in staat, wordt uitgeschreven. Je bevestigt dat nog eens bij het plan.</small></span></label></details>'
        '<button>Plan maken</button></form>'
    )
}

function ConvertTo-WebIdentityField {
    <# .SYNOPSIS Keuzerondjes bij twijfel: welke bestaande leerling is dit, of is het een nieuwe? #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Gebruikt in het scriptblok $option.')]
    [OutputType([string])]
    param([Parameter(Mandatory)] $Question, [Parameter(Mandatory)] [string]$Name, [string]$Selected)

    $date = { param($s) if ($s.BirthDate) { ", geboren $($s.BirthDate.ToString('dd/MM/yyyy', [cultureinfo]::InvariantCulture))" } }
    $s = $Question.Student
    $option = {
        param($Value, $Text, $Note)
        "<label class=`"option`"><input type=`"radio`" name=`"$(ConvertTo-WebText $Name)`" value=`"$(ConvertTo-WebText $Value)`" required$(if ($Selected -eq $Value) { ' checked' })> <span>$(ConvertTo-WebText $Text)<small>$(ConvertTo-WebText $Note)</small></span></label>"
    }
    "<fieldset><legend>$(ConvertTo-WebText "$($s.FirstName) $($s.LastName), $($s.ClassCode)$(& $date $s)")</legend>"
    foreach ($c in $Question.Candidates) {
        & $option $c.InternalNumber "Dezelfde als $($c.FirstName) $($c.LastName), $($c.ClassCode)" "$($c.InternalNumber), $(if ($c.Status -eq 'Active') { 'ingeschreven' } else { 'uitgeschreven' })$(& $date $c)"
    }
    & $option 'NIEUW' 'Een andere, nieuwe leerling' 'Krijgt een eigen nummer en een nieuw account.'
    '</fieldset>'
}

function ConvertTo-WebQuestionPage {
    <# .SYNOPSIS Vragen na het opladen van een lijst: wie lijkt op een bestaande leerling. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Session, [Parameter(Mandatory)] [hashtable]$Question)

    $count = @($Question.Questions).Count
    ConvertTo-WebLayout -Session $Session -Title 'Wie is wie?' -Active '/import' -Body @(
        "<p>$(if ($count -eq 1) { 'Eén leerling' } else { "$count leerlingen" }) uit $(ConvertTo-WebText $Question.Source) $(if ($count -eq 1) { 'lijkt' } else { 'lijken' }) op iemand die al bestaat. Kies telkens of het dezelfde leerling is. Daarna zie je het plan.</p>"
        "<form class=`"card`" method=`"post`" action=`"/import/vragen`">$(ConvertTo-WebTokenField $Session.Token)<input type=`"hidden`" name=`"id`" value=`"$(ConvertTo-WebText $Question.QuestionId)`">"
        foreach ($q in $Question.Questions) { ConvertTo-WebIdentityField -Question $q -Name "rij:$($q.Key)" }
        '<button>Verder naar het plan</button> &nbsp; <a href="/import">Annuleren</a></form>'
    )
}

function ConvertTo-WebChoiceSelect {
    <# .SYNOPSIS Beslissing voor een wachtende leerling: nog niet beslist (leeg), een geldig doel, blijft zitten of (laatstejaars) uitschrijven. #>
    [OutputType([string])]
    param([Parameter(Mandatory)] $Pending, [AllowNull()] [string]$Selected, [string]$Id)
    $options = @(, @('', 'Nog niet beslist')) + @($Pending.Targets | Where-Object { $_ } | ForEach-Object { , @($_, "Naar $_") }) + @(, @('BLIJVER', "Blijft zitten in $($Pending.ClassCode)"))
    if ($Pending.FinalYear) { $options += , @('UITSCHRIJVEN', 'Verlaat de school') }
    ConvertTo-WebSelect -Name "keuze:$($Pending.InternalNumber)" -Id $Id -Label "Beslissing voor $($Pending.FirstName) $($Pending.LastName)" -Selected $Selected -Option $options
}

function ConvertTo-WebPromotionGroup {
    <# .SYNOPSIS Eén klas bij de jaarovergang: een beslissing voor de hele klas en daaronder de uitzonderingen per leerling. #>
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Group, [hashtable]$Choice = @{}, [hashtable]$ClassDecision = @{})

    $class = $Group.ClassCode
    $targets = @($Group.Targets | Where-Object { $_ } | ForEach-Object { , @($_, "Naar $_") })
    $stay = @(@('BLIJVER', "Blijft zitten in $class"), @('ONZEKER', 'Nog niet beslist'))
    # Lege waarde = wat er zonder ingreep gebeurt.
    if ($Group.Late) {
        # Kwam erbij na de jaarovergang: nooit vanzelf doorschuiven of uitschrijven.
        $default = 'Nog niet beslist'
        $leave = @(if ($Group.FinalYear) { , @('UITSCHRIJVEN', 'Verlaat de school') })
        $forClass = $targets + @(, $stay[0]) + $leave
        $forStudent = $targets + $stay + $leave
    }
    elseif ($Group.FinalYear) { $default = 'Verlaat de school'; $forClass = $stay; $forStudent = @(, @('UITSCHRIJVEN', 'Verlaat de school')) + $stay }
    elseif (-not $Group.Mapped) { $default = 'Kies (klas staat niet in de configuratie)'; $forClass = $stay; $forStudent = $stay }
    elseif ($targets.Count -eq 1) { $default = "Naar $($Group.Targets[0])"; $forClass = $stay; $forStudent = $targets + $stay }
    else { $default = 'Nog niet beslist'; $forClass = $targets + @(, $stay[0]); $forStudent = $targets + $stay }

    $count = @($Group.Students).Count
    $exceptions = @($Group.Students | Where-Object { $Choice[$_.InternalNumber] }).Count
    "<div class=`"class-row`"><div class=`"class-head`"><strong>$(ConvertTo-WebText $class)</strong> <span class=`"muted`">$count leerling$(if ($count -ne 1) { 'en' })</span>"
    ConvertTo-WebSelect -Name "klas:$class" -Label "Hele klas $class" -Selected $ClassDecision[$class] -Option (@(, @('', $default)) + $forClass)
    "</div><details$(if ($exceptions) { ' open' })><summary>Uitzonderingen per leerling</summary>"
    ConvertTo-WebTable -Head 'Naam', 'Internnummer', 'Beslissing' -Row @(foreach ($s in $Group.Students) {
            , @((ConvertTo-WebStudentLink $s.InternalNumber "$($s.FirstName) $($s.LastName)"), $s.InternalNumber, @{ Html = (ConvertTo-WebSelect -Name "keuze:$($s.InternalNumber)" `
                            -Label "Beslissing voor $($s.FirstName) $($s.LastName)" -Selected $Choice[$s.InternalNumber] -Option (@(, @('', 'Zoals de klas')) + $forStudent)) })
        })
    '</details></div>'
}

function ConvertTo-WebPromotionPage {
    <# .SYNOPSIS Formulier voor de jaarovergang met een beslissing per klas en leerling, en wie nog niet beslist is. #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Session,
        [Parameter(Mandatory)] [hashtable]$Overview,
        [Exception]$Exception,
        [hashtable]$Choice = @{},
        [hashtable]$ClassDecision = @{},
        [string]$EffectiveDate
    )

    if (-not $EffectiveDate) { $EffectiveDate = $Overview.EffectiveDate.ToString('yyyy-MM-dd') }
    $year = ConvertTo-WebText $Overview.SchoolYear
    ConvertTo-WebLayout -Session $Session -Title 'Jaarovergang' -Active '/jaarovergang' -Body @(
        '<p>Beslis wie doorgaat, blijft zitten of vertrekt. Je krijgt eerst een plan te zien.</p>'
        ConvertTo-WebErrorBox $Exception
        if (-not $Overview.HasMapping) { '<p class="notice">In de configuratie staat nog geen <code>ClassProgression</code>.</p>' }
        if ($Overview.Pending) {
            "<h2>Nog niet beslist ($(@($Overview.Pending).Count))</h2>"
            "<p>Voor schooljaar $(ConvertTo-WebText $Overview.Pending[0].SchoolYear). Wie op <strong>Nog niet beslist</strong> blijft staan, komt niet in het plan: die blijft actief in de huidige klas en je beslist later.</p>"
            "<form method=`"post`" action=`"/jaarovergang/keuzes`">$(ConvertTo-WebTokenField $Session.Token)"
            ConvertTo-WebTable -Head 'Naam', 'Huidige klas', 'Beslissing', 'Internnummer' -Row @(foreach ($p in $Overview.Pending) {
                    , @((ConvertTo-WebStudentLink $p.InternalNumber "$($p.FirstName) $($p.LastName)"), $p.ClassCode, @{ Html = (ConvertTo-WebChoiceSelect $p $Choice[$p.InternalNumber]) }, $p.InternalNumber)
                })
            '<button>Plan maken voor wie beslist is</button></form>'
            '<h2>Jaarovergang voor alle klassen</h2>'
        }
        '<form class="card" method="post" action="/jaarovergang" enctype="multipart/form-data">'
        ConvertTo-WebTokenField $Session.Token
        "<label for=`"date`">Ingangsdatum</label><input type=`"date`" id=`"date`" name=`"EffectiveDate`" value=`"$(ConvertTo-WebText $EffectiveDate)`" required>"
        '<p class="muted">Bepaalt ook het schooljaar. AD kent geen ingangsdatum en voert alles meteen uit.</p>'
        if ($Overview.Pending) { "<p class=`"muted`">Voorgesteld: de start van $(ConvertTo-WebText $Overview.Pending[0].SchoolYear), want voor dat schooljaar zijn nog leerlingen niet beslist.</p>" }
        if ($Overview.Promotable) {
            '<h3 class="class-title">Beslissing per klas</h3>'
            '<p class="muted">Kies voor de hele klas en duid daaronder enkel de uitzonderingen aan. Wie <strong>Nog niet beslist</strong> is, blijft actief in de huidige klas tot je later beslist.</p>'
            if ($Overview.Promotable[0].Late) { "<p class=`"notice`">Deze leerlingen kwamen erbij na de jaarovergang naar $year. Ze schuiven niet vanzelf door. Zitten ze al in hun klas voor $year, kies dan <strong>Blijft zitten</strong>.</p>" }
            foreach ($g in $Overview.Promotable) { ConvertTo-WebPromotionGroup -Group $g -Choice $Choice -ClassDecision $ClassDecision }
        }
        elseif ($Overview.HasMapping -and $Overview.StudentCount) { "<p>Alle leerlingen zijn al verwerkt voor $year$(if ($Overview.Pending) { ', behalve wie hierboven staat' }).</p>" }
        '<details class="class-row"><summary>Beslissingen uit een CSV-bestand</summary>'
        '<label for="choices">Keuzelijst</label><input type="file" id="choices" name="ChoicePath" accept=".csv">'
        '<p class="muted">Kolommen Internnummer en Klas. In Klas mag ook <code>BLIJVER</code>, <code>ONZEKER</code> of <code>UITSCHRIJVEN</code> (laatstejaars) staan.</p>'
        '<label for="repeaters">Blijverslijst</label><input type="file" id="repeaters" name="RepeaterPath" accept=".csv">'
        '<p class="muted">Kolom Internnummer. Wat je hierboven per leerling kiest, gaat voor op de lijsten; de lijsten gaan voor op de keuze per klas.</p></details>'
        '<button>Plan maken</button></form>'
    )
}

function ConvertTo-WebReport {
    <# .SYNOPSIS Rapport per provider en de fouten van een run, met de naam van de leerling. #>
    param([object[]]$Report, [object[]]$Audit, [hashtable]$Name = @{})
    if (-not $Report) { return '<p>Deze run bevat geen acties.</p>' }
    ConvertTo-WebTable -Head 'Provider', 'Gelukt', 'Mislukt', 'Overgeslagen' -Row @(foreach ($r in $Report) { , @($r.Provider, $r.Succeeded, $r.Failed, $r.Skipped) })
    ConvertTo-WebList -Class 'error' -Title 'Fouten' -Item @(foreach ($a in $Audit | Where-Object { $_ -and $_.status -eq 'Failed' }) {
            $who = if ($a.operation -ne 'EnsureClass') { $Name["$($a.target)"] }
            "$($a.provider): $(Get-WebLabel $script:OperationLabel $a.operation) $($a.target)$(if ($who) { " ($who)" }): $($a.message)"
        })
}

function Get-WebPlanSummary {
    <# .SYNOPSIS Wat het plan betekent in aantallen leerlingen, niet in acties. Eén zin per regel; een leerling telt per regel één keer. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] $Plan)

    function Format-Line([object[]]$Id, [string]$One, [string]$Many) {
        $n = @($Id | Where-Object { $_ } | Sort-Object -Unique).Count
        if ($n) { "$n $(if ($n -eq 1) { "leerling $One" } else { "leerlingen $Many" })" }
    }
    $moved = @($Plan.Items | Where-Object Operation -EQ 'MoveClass' | ForEach-Object InternalNumber)
    $leaving = @($Plan.Leavers | Where-Object Status -EQ 'Active' | ForEach-Object InternalNumber)
    $retryLeave = @($Plan.Leavers | Where-Object Status -NE 'Active' | ForEach-Object InternalNumber)
    $of = @{}
    foreach ($p in $Plan.Promotions) { $of[$p.Status] = @($of[$p.Status]) + $p.InternalNumber }

    if ($Plan.Promotions) {
        Format-Line $of['Promoted'] 'gaat door naar een volgende klas' 'gaan door naar een volgende klas'
        # Klaswissels van wie al verwerkt was: een eerdere actie mislukte.
        Format-Line @($moved | Where-Object { $_ -notin $of['Promoted'] }) 'krijgt een klaswijziging die eerder niet lukte' 'krijgen een klaswijziging die eerder niet lukte'
    }
    else { Format-Line $moved 'verandert van klas' 'veranderen van klas' }
    Format-Line (@($of['Repeated']) + @($Plan.Repeaters | Where-Object Status -NE 'NotInState' | ForEach-Object InternalNumber)) 'blijft zitten' 'blijven zitten'
    Format-Line $leaving 'verlaat de school' 'verlaten de school'
    Format-Line $of['Pending'] 'is nog niet beslist en blijft voorlopig in de huidige klas' 'zijn nog niet beslist en blijven voorlopig in hun huidige klas'
    Format-Line @($Plan.Items | Where-Object { $_.Operation -eq 'Create' -and $_.Reason -ne 'Heractivatie' } | ForEach-Object InternalNumber) 'krijgt een nieuw account' 'krijgen een nieuw account'
    Format-Line @($Plan.Items | Where-Object { $_.Operation -eq 'Create' -and $_.Reason -eq 'Heractivatie' } | ForEach-Object InternalNumber) 'krijgt het oude account terug' 'krijgen hun oude account terug'
    Format-Line $retryLeave 'was al uitgeschreven, maar heeft nog een actief account dat uitgeschakeld wordt' 'waren al uitgeschreven, maar hebben nog een actief account dat uitgeschakeld wordt'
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
        [Parameter(Mandatory)] [hashtable]$Session,
        [string]$Problem,
        $Run,
        [object[]]$Report = @(),
        [hashtable]$Name = @{}
    )

    $plan = $Entry.Plan
    $isPromotion = $plan.Kind -eq 'JaarOvergang'
    $active = if ($isPromotion) { '/jaarovergang' } elseif ($plan.Kind -eq 'Manual') { '/leerlingen' } else { '/import' }
    $returnUrl = ConvertTo-WebText $Entry.ReturnUrl
    $count = @($plan.Items).Count
    $intro = "<p class=`"muted`">$(if ($Entry.Source) { "$(if ($plan.Full) { 'Volledige lijst' } else { 'Lijst' }): $(ConvertTo-WebText $Entry.Source). " })$(@($plan.Students).Count + @($plan.Leavers).Count) leerling(en) in het plan.$(if ($plan.EffectiveDate) { " Ingangsdatum $($plan.EffectiveDate.ToString('dd/MM/yyyy', [cultureinfo]::InvariantCulture))." }) Providers: $(ConvertTo-WebText ($plan.Providers -join ', ')).</p>"

    if ($Entry.Status -eq 'Running') {
        $done = $Run.Succeeded + $Run.Failed + $Run.Skipped
        return ConvertTo-WebLayout -Session $Session -Title 'Plan wordt uitgevoerd' -Active $active -Refresh 2 -Body @(
            $intro
            "<div class=`"card`"><label for=`"p`">$done van $count acties</label><progress id=`"p`" max=`"$([math]::Max(1, $count))`" value=`"$done`"></progress></div>"
            '<p class="muted">Deze pagina ververst vanzelf. Je mag ze sluiten; stop de server niet tijdens de uitvoering.</p>'
        )
    }

    if ($Entry.Status -in 'Done', 'Failed') {
        $title = if ($Entry.Status -eq 'Failed') { 'Uitvoering afgebroken' } elseif ($Run.Status -eq 'Succeeded') { 'Plan uitgevoerd' } else { 'Plan uitgevoerd met fouten' }
        return ConvertTo-WebLayout -Session $Session -Title $title -Active $active -Body @(
            $intro
            if ($Entry.Message) { "<div class=`"error`" role=`"alert`"><strong class=`"bad`">Fout.</strong> $(ConvertTo-WebText $Entry.Message)</div>" }
            if ($Entry.RunId) {
                '<h2>Rapport</h2>'
                ConvertTo-WebReport -Report $Report -Audit $Run.Audit -Name $Name
                if ($Run.Failed -and $plan.Scoped) { '<p>Mislukte acties: los de oorzaak op en kies op de pagina van de leerling opnieuw dezelfde klas (of uitschrijven). Enkel wat nog openstaat, komt dan in het plan.</p>' }
                elseif ($Run.Failed) { '<p>Mislukte acties: los de oorzaak op en maak een nieuw plan met dezelfde invoer. Wat gelukt is, wordt niet herhaald.</p>' }
                "<p><a href=`"/runs/$(ConvertTo-WebText $Entry.RunId)`">Alle acties van deze run</a></p>"
            }
            if ($Entry.PasswordPath -or $Entry.RollbackPath) {
                '<h2>Bestanden op de server</h2><div class="card">'
                if ($Entry.PasswordPath) { "<p>Startwachtwoorden: <code>$(ConvertTo-WebText $Entry.PasswordPath)</code></p><p class=`"muted`">Bewaar veilig en verwijder na het uitdelen.</p>" }
                if ($Entry.RollbackPath) { "<p>Rollback-bestand: <code>$(ConvertTo-WebText $Entry.RollbackPath)</code></p><p class=`"muted`">Bevat persoonsgegevens. Terugdraaien: dit bestand importeren als volledige lijst (onder <em>Anders…</em>) en daarna in PowerShell <code>Undo-Promotion</code> met run <code>$(ConvertTo-WebText $Entry.RunId)</code>.</p>" }
                '</div>'
            }
            if ($returnUrl) { "<p><a class=`"button`" href=`"$returnUrl`">Terug</a></p>" }
        )
    }

    if ($Entry.Status -eq 'Refused') { $Problem = $Entry.Message }
    $leaving = @($plan.Leavers | Where-Object Status -EQ 'Active').Count
    $names = @{}
    foreach ($s in @($plan.Students) + @($plan.Leavers)) { $names[$s.InternalNumber] = "$($s.FirstName) $($s.LastName)" }
    ConvertTo-WebLayout -Session $Session -Title "Plan: $(if ($isPromotion -and $plan.Scoped) { 'Klaskeuze' } elseif ($plan.Kind -eq 'Manual') { 'Manuele wijziging' } else { Get-WebLabel $script:KindLabel $plan.Kind })" -Active $active -Body @(
        $intro
        if ($Problem) { "<div class=`"error`" role=`"alert`"><strong class=`"bad`">Dit plan kan niet uitgevoerd worden.</strong> $(ConvertTo-WebText $Problem)</div>" }
        if ($Entry['ConfirmLeave']) { "<div class=`"error`" role=`"alert`"><strong class=`"bad`">$(if ($leaving -eq 1) { '1 leerling wordt' } else { "$leaving leerlingen worden" }) uitgeschreven.</strong> Hun accounts worden uitgeschakeld.</div>" }
        if ($plan.NotListed) { "<p class=`"muted`">$(if ($plan.NotListed -eq 1) { '1 actieve leerling staat niet in de lijst en blijft zoals hij is' } else { "$($plan.NotListed) actieve leerlingen staan niet in de lijst en blijven zoals ze zijn" }).</p>" }
        ConvertTo-WebList -Class 'notice' -Title 'Waarschuwingen' -Item $Entry.Warnings
        if ($Entry['Matches']) {
            "<details class=`"class-row`"><summary>$(@($Entry.Matches).Count) leerling(en) herkend zonder nummer</summary>"
            ConvertTo-WebTable -Head 'In de lijst', 'Klas', 'Gekoppeld aan', 'Klas nu', 'Internnummer', 'Herkend op' -Row @(foreach ($m in $Entry.Matches) { , @($m.Name, $m.ClassCode, $m.KnownName, $m.KnownClass, $m.InternalNumber, $(if ($m.How -eq 'Antwoord') { 'Jouw antwoord' } else { $m.How })) })
            '</details>'
        }
        if ($count -or $plan.StateChanges) {
            $summary = @(Get-WebPlanSummary -Plan $plan)
            if ($summary) { "<h2>Samenvatting</h2><ul class=`"summary`">$(-join ($summary | ForEach-Object { "<li>$(ConvertTo-WebText $_)</li>" }))</ul>" }
        }
        if (-not $count -and $plan.StateChanges) { "<p>Geen acties op de platformen. Goedkeuren werkt enkel de eigen registratie bij ($($plan.StateChanges) leerling(en)).</p>" }
        elseif (-not $count) { '<p><strong>Niets te doen.</strong> Alles is al in orde.</p>' }
        if ($Problem -or -not ($count -or $plan.StateChanges)) { "<a class=`"button`" href=`"$(if ($returnUrl) { $returnUrl } else { $active })`">Nieuw plan maken</a>" }
        else {
            if ($Entry.Notice) { "<div class=`"error`" role=`"alert`">$(ConvertTo-WebText $Entry.Notice)</div>" }
            "<form method=`"post`" action=`"/plan/$(ConvertTo-WebText $Entry.Id)`">$(ConvertTo-WebTokenField $Session.Token)"
            if ($Entry['ConfirmLeave']) { "<p><label><input type=`"checkbox`" name=`"massaal`" value=`"ja`" required> $(if ($leaving -eq 1) { 'Ja, deze leerling mag' } else { "Ja, deze $leaving leerlingen mogen" }) uitgeschreven worden.</label></p>" }
            "<button>$(if ($count) { 'Goedkeuren en uitvoeren' } else { 'Goedkeuren' })</button></form>"
        }
        if ($plan.Promotions) {
            $special = @($plan.Promotions | Where-Object Status -In 'Pending', 'Repeated' | Sort-Object Status, FromClass, InternalNumber)
            if ($special) {
                '<h2>Nog niet beslist en blijvers</h2>'
                ConvertTo-WebTable -Head 'Internnummer', 'Naam', 'Klas', 'Status' -Row @(foreach ($p in $special) { , @($p.InternalNumber, $names[$p.InternalNumber], $p.FromClass, (Get-WebLabel $script:PromotionLabel $p.Status)) })
            }
        }
        if ($plan.Repeaters) {
            '<h2>Blijvers</h2>'
            ConvertTo-WebTable -Head 'Internnummer', 'Klas', 'Status' -Row @(foreach ($r in $plan.Repeaters) { , @($r.InternalNumber, $r.CurrentClass, (Get-WebLabel $script:RepeaterLabel $r.Status)) })
        }
        if ($count) {
            '<h2>Acties</h2>'
            "<p class=`"muted`">Wat er op de platformen gebeurt: $count actie(s). Eén leerling kan meerdere acties hebben, bv. één per platform.</p>"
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
    param([object[]]$Run = @(), [hashtable]$Session)
    ConvertTo-WebLayout -Session $Session -Title 'Runs' -Active '/runs' -Body @(
        '<p>De laatste 100 runs, ook die van het script. Klik op een tijdstip voor het rapport.</p>'
        ConvertTo-WebRunTable $Run
    )
}

function ConvertTo-WebRunPage {
    <# .SYNOPSIS Rapport, fouten en alle acties van één run. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] $Run, [object[]]$Report = @(), [hashtable]$Name = @{}, [hashtable]$Session)

    ConvertTo-WebLayout -Session $Session -Title "Run: $(Get-WebLabel $script:KindLabel $Run.Kind)$(if ($Run.Preview) { ' (preview)' })" -Active '/runs' -Body @(
        "<p>Status: $((ConvertTo-WebStatus $Run.Status).Html)</p>"
        "<p class=`"muted`">Gestart door $(ConvertTo-WebText (Get-WebInitiator $Run)) op $(ConvertTo-WebTime $Run.StartedAt)$(if ($Run.FinishedAt) { ", klaar $(ConvertTo-WebTime $Run.FinishedAt)" }). Run-ID <code>$(ConvertTo-WebText $Run.RunId)</code></p>"
        '<h2>Rapport</h2>'
        ConvertTo-WebReport -Report $Report -Audit $Run.Audit -Name $Name
        if ($Report) {
            '<h2>Acties</h2>'
            ConvertTo-WebTable -Head 'Tijd', 'Provider', 'Actie', 'Doel', 'Naam', 'Resultaat', 'Melding' -Row @(foreach ($a in $Run.Audit) {
                    $who = if ($a.operation -ne 'EnsureClass' -and $Name["$($a.target)"]) { ConvertTo-WebStudentLink $a.target $Name["$($a.target)"] } else { '' }
                    , @((ConvertTo-WebTime $a.timestamp), $a.provider, (Get-WebLabel $script:OperationLabel $a.operation), $a.target, $who, (ConvertTo-WebStatus $a.status), $a.message)
                })
        }
    )
}

function ConvertTo-WebAccountCell {
    <# .SYNOPSIS Toestand van een account op één platform, kort, voor de lijst. #>
    param([AllowNull()] $Account)
    if (-not $Account) { return '' }
    $text = Get-WebLabel $script:AccountLabel $Account.Status
    if ($Account.Deviation -eq 'OtherClass') { $text += ", in $($Account.ClassCode)" }
    $css = if ($Account.Deviation) { 'bad' } elseif ($Account.Status -eq 'Active') { 'ok' } else { 'muted' }
    @{ Html = "<span class=`"$css`">$(ConvertTo-WebText $text)$(if ($Account.Deviation) { ' (wijkt af)' })</span>" }
}

function ConvertTo-WebStudentListPage {
    <# .SYNOPSIS Leerlingen met zoekveld, filters en pagina's. Gewoon GET-formulier. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$List, [hashtable]$Session)

    $statusOptions = @(@('actief', 'Actief'), @('uitgeschreven', 'Uitgeschreven'), @('afwijkend', 'Wijkt af op een platform'), @('alle', 'Alle'))
    $pager = if ($List.PageCount -gt 1) {
        $links = foreach ($n in 1..$List.PageCount) {
            $url = ConvertTo-WebQuery '/leerlingen' ([ordered]@{ zoek = $List.Search; klas = $List.ClassCode; status = $List.Status; pagina = $n })
            "<a href=`"$(ConvertTo-WebText $url)`"$(if ($n -eq $List.Page) { ' aria-current="page"' })>$n</a>"
        }
        "<nav class=`"pages`" aria-label=`"Pagina's`">Pagina $(-join $links)</nav>"
    }
    ConvertTo-WebLayout -Session $Session -Title 'Leerlingen' -Active '/leerlingen' -Body @(
        if ($List.ConfigError) { "<div class=`"error`" role=`"alert`"><strong class=`"bad`">Configuratie niet bruikbaar, afwijkingen zijn niet te bepalen.</strong> $(ConvertTo-WebText $List.ConfigError)</div>" }
        '<form class="card filter" method="get" action="/leerlingen">'
        "<div><label for=`"zoek`">Zoeken</label><input type=`"search`" id=`"zoek`" name=`"zoek`" value=`"$(ConvertTo-WebText $List.Search)`" placeholder=`"Naam, nummer of gebruikersnaam`"></div>"
        "<div><label for=`"klas`">Klas</label>$(ConvertTo-WebSelect -Name 'klas' -Id 'klas' -Selected $List.ClassCode -Option (@(, @('', 'Alle klassen')) + @($List.Classes)))</div>"
        "<div><label for=`"status`">Status</label>$(ConvertTo-WebSelect -Name 'status' -Id 'status' -Selected $List.Status -Option $statusOptions)</div>"
        '<button>Tonen</button></form>'
        "<p>$($List.Total) leerling(en) gevonden.</p><p><a class=`"button`" href=`"/leerlingen/toevoegen`">Leerling toevoegen</a></p>"
        $pager
        if ($List.Students) {
            ConvertTo-WebTable -Head (@('Naam', 'Internnummer', 'Klas', 'Status') + @($List.Platforms) + 'Gebruikersnaam') -Row @(foreach ($s in $List.Students) {
                    $cells = foreach ($name in $List.Platforms) { ConvertTo-WebAccountCell ($s.Accounts | Where-Object Provider -EQ $name) }
                    , (@((ConvertTo-WebStudentLink $s.InternalNumber "$($s.LastName) $($s.FirstName)"), $s.InternalNumber, $s.ClassCode, (Get-WebLabel $script:StudentLabel $s.Status)) + @($cells) + $s.Username)
                })
        }
        $pager
        '<p class="muted">De toestand per platform is die van de laatste geslaagde actie. Ze wordt niet live opgevraagd.</p>'
    )
}

function ConvertTo-WebStudentPage {
    <# .SYNOPSIS Detail van één leerling: toestand per platform, formulieren en geschiedenis. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Detail, [Parameter(Mandatory)] [hashtable]$Session, [Exception]$Exception)

    $s = $Detail.Student
    $isActive = $s.Status -eq 'Active'
    $deviations = @(foreach ($a in $s.Accounts | Where-Object { $_ -and $_.Deviation }) {
            switch ($a.Deviation) {
                'OtherClass' { "$($a.Provider): het account zit in klas $($a.ClassCode), gewenst is $($s.ClassCode)." }
                'NoAccount' { "$($a.Provider): er is nog geen account." }
                'Disabled' { "$($a.Provider): het account is uitgeschakeld, terwijl de leerling ingeschreven is." }
                'StillActive' { "$($a.Provider): het account is nog actief, terwijl de leerling uitgeschreven is." }
            }
        })
    $hidden = "$(ConvertTo-WebTokenField $Session.Token)<input type=`"hidden`" name=`"nummer`" value=`"$(ConvertTo-WebText $s.InternalNumber)`">"

    ConvertTo-WebLayout -Session $Session -Title "$($s.FirstName) $($s.LastName)" -Active '/leerlingen' -Body @(
        ConvertTo-WebErrorBox $Exception
        "<dl class=`"card`"><div><dt>Internnummer</dt><dd>$(ConvertTo-WebText $s.InternalNumber)</dd></div>$(if ($s.ListNumber) { "<div><dt>Nummer in de lijst</dt><dd>$(ConvertTo-WebText $s.ListNumber)</dd></div>" })<div><dt>$(if ($isActive) { 'Gewenste klas' } else { 'Laatste klas' })</dt><dd>$(ConvertTo-WebText $s.ClassCode)</dd></div><div><dt>Status</dt><dd>$(Get-WebLabel $script:StudentLabel $s.Status)</dd></div><div><dt>Geboortedatum</dt><dd>$(if ($s.BirthDate) { $s.BirthDate.ToString('dd/MM/yyyy', [cultureinfo]::InvariantCulture) } else { 'Onbekend' })</dd></div></dl>"
        ConvertTo-WebList -Class 'notice' -Title 'Wijkt af van de gewenste toestand' -Item $deviations
        if ($Detail.Pending) { "<p class=`"notice`">Nog niet beslist voor schooljaar $(ConvertTo-WebText $Detail.Pending.SchoolYear).</p>" }
        '<h2>Platformen</h2>'
        if ($s.Accounts) {
            ConvertTo-WebTable -Head 'Platform', 'Account', 'Gebruikersnaam', 'ID op platform', 'Klas op platform', 'Laatste wijziging' -Row @(foreach ($a in $s.Accounts) {
                    , @("$($a.Provider)$(if (-not $a.Enforced) { ' (staat uit)' })", (ConvertTo-WebAccountCell $a), $a.Username, $a.ExternalId, $a.ClassCode, (ConvertTo-WebTime $a.UpdatedAt))
                })
            '<p class="muted">Volgens de laatste geslaagde actie, niet live opgevraagd.</p>'
        }
        else { '<p>Geen platformen ingeschakeld en geen accounts gekend.</p>' }
        if ($Detail.LastError) {
            $e = $Detail.LastError.Entry
            '<h2>Laatste fout</h2>'
            "<div class=`"$(if ($Detail.LastError.Solved) { 'card' } else { 'error' })`"><p>$(ConvertTo-WebTime $e.Timestamp), $(ConvertTo-WebText $e.Provider), $(ConvertTo-WebText (Get-WebLabel $script:OperationLabel $e.Operation)): $(ConvertTo-WebText $e.Message)</p>$(if ($Detail.LastError.Solved) { '<p class="muted">Daarna lukte een actie op hetzelfde platform.</p>' })</div>"
        }
        '<h2>Wijzigen</h2>'
        '<p>Je krijgt eerst een plan te zien, enkel voor deze leerling. <strong>Pas ook de leerlingenlijst (WISA) aan</strong>, anders draait de volgende import de wijziging terug.</p>'
        '<div class="grid">'
        if ($Detail.Pending -and (Test-WebAdmin $Session)) {
            "<form class=`"card`" method=`"post`" action=`"/leerling`"><h3>Beslissing $(ConvertTo-WebText $Detail.Pending.SchoolYear)</h3>$hidden<input type=`"hidden`" name=`"actie`" value=`"keuze`">"
            "<label for=`"keuze`">Beslissing</label>$(ConvertTo-WebChoiceSelect $Detail.Pending -Id 'keuze')"
            '<div><button>Plan maken</button></div></form>'
        }
        if ($isActive) {
            "<form class=`"card`" method=`"post`" action=`"/leerling`"><h3>Klas wijzigen</h3>$hidden<input type=`"hidden`" name=`"actie`" value=`"klas`">"
            "<label for=`"klas`">Klas</label>$(ConvertTo-WebSelect -Name 'klas' -Id 'klas' -Selected $s.ClassCode -Option $Detail.Classes -Required)"
            if ($deviations) { '<p class="muted">Kies de huidige klas om enkel de openstaande acties opnieuw te plannen.</p>' }
            '<div><button>Plan maken</button></div></form>'
        }
        if ($isActive -or @($s.Accounts | Where-Object { $_ -and $_.Status -eq 'Active' })) {
            "<form class=`"card`" method=`"post`" action=`"/leerling`"><h3>$(if ($isActive) { 'Uitschrijven' } else { 'Uitschrijving opnieuw proberen' })</h3>$hidden<input type=`"hidden`" name=`"actie`" value=`"uitschrijven`">"
            '<p>Schakelt de accounts uit. Ze worden niet verwijderd.</p><div><button>Plan maken</button></div></form>'
        }
        if (-not $isActive) {
            "<div class=`"card`"><h3>Opnieuw inschrijven</h3><p>Heractiveert dezelfde accounts.</p><a class=`"button`" href=`"$(ConvertTo-WebText (ConvertTo-WebQuery '/leerlingen/toevoegen' @{ nummer = $s.InternalNumber }))`">Formulier openen</a></div>"
        }
        '</div><h2>Geschiedenis</h2>'
        if ($Detail.History) {
            ConvertTo-WebTable -Head 'Datum', 'Platform', 'Actie', 'Resultaat', 'Melding', 'Run' -Row @(foreach ($h in $Detail.History) {
                    $action = Get-WebLabel $script:OperationLabel $h.Operation
                    if ($h.FromClass -and $h.ToClass) { $action += ": $($h.FromClass) naar $($h.ToClass)" }
                    , @((ConvertTo-WebTime $h.Timestamp), $h.Provider, $action, (ConvertTo-WebStatus $h.Status), $h.Message,
                        @{ Html = "<a href=`"/runs/$(ConvertTo-WebText $h.RunId)`">$(ConvertTo-WebText (Get-WebLabel $script:KindLabel $h.Kind))</a>" })
                })
            '<p class="muted">Oude en nieuwe klas staan er enkel bij een jaarovergang: bij andere acties worden ze niet bewaard.</p>'
        }
        else { '<p>Nog geen acties voor deze leerling.</p>' }
    )
}

function ConvertTo-WebStudentAddPage {
    <# .SYNOPSIS Formulier om één leerling toe te voegen of opnieuw in te schrijven. Form = eerder ingevulde waarden. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Session, [object[]]$Class = @(), [hashtable]$Form = @{}, [Exception]$Exception)

    $questions = @(if ($Exception) { $Exception.Data['Questions'] | Where-Object { $_ } })
    $known = $Form['InternalNumber'] -and $Form['InternalNumber'] -ne 'NIEUW'
    $field = {
        param($Id, $Name, $Label, $Type, $Extra)
        "<label for=`"$Id`">$Label</label><input type=`"$Type`" id=`"$Id`" name=`"$Name`" value=`"$(ConvertTo-WebText $Form[$Name])`" $Extra>"
    }
    ConvertTo-WebLayout -Session $Session -Title 'Leerling toevoegen' -Active '/leerlingen' -Body @(
        "<p>$(if ($known) { 'De accounts van deze leerling worden opnieuw geactiveerd.' } else { 'Voor één nieuwe leerling, bijvoorbeeld uit een mail.' }) Je krijgt eerst een plan te zien.</p>"
        if (-not $questions) { ConvertTo-WebErrorBox $Exception }
        "<form class=`"card`" method=`"post`" action=`"/leerlingen/toevoegen`">$(ConvertTo-WebTokenField $Session.Token)"
        if ($questions) {
            '<p class="notice">Deze naam lijkt op een leerling die al bestaat. Is het dezelfde?</p>'
            foreach ($q in $questions) { ConvertTo-WebIdentityField -Question $q -Name 'InternalNumber' -Selected $Form['InternalNumber'] }
        }
        elseif ($Form['InternalNumber']) { "<input type=`"hidden`" name=`"InternalNumber`" value=`"$(ConvertTo-WebText $Form['InternalNumber'])`">" }
        & $field 'voornaam' 'FirstName' 'Voornaam' 'text' 'required maxlength="100"'
        & $field 'naam' 'LastName' 'Naam' 'text' 'required maxlength="100"'
        "<label for=`"klas`">Klas</label>$(ConvertTo-WebSelect -Name 'ClassCode' -Id 'klas' -Selected $Form['ClassCode'] -Option (@(, @('', 'Kies een klas')) + @($Class)) -Required)"
        if (-not $Class) { '<p class="muted">Nog geen klassen: vul <code>ClassProgression</code> in de configuratie in of doe eerst een import.</p>' }
        & $field 'geboorte' 'BirthDate' 'Geboortedatum (optioneel)' 'date' ''
        '<div><button>Plan maken</button></div></form>'
        '<p class="muted">Voeg de leerling ook toe aan de leerlingenlijst. Anders schrijft de volgende import van de volledige lijst hem of haar weer uit.</p>'
    )
}

function ConvertTo-WebLoginPage {
    <# .SYNOPSIS Aanmelden, of uitleg als er nog geen gebruikers zijn. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Session, [string]$ReturnUrl = '/', [string]$Username, [switch]$NoUsers, [switch]$Failed, [string]$SchoolName)

    $lead = if ($NoUsers) { 'Er zijn nog geen gebruikers.' } else { 'Meld je aan met je account voor Leerlingenbeheer.' }
    ConvertTo-WebLayout -Narrow -Title 'Aanmelden' -Active '/login' -Lead $lead -SchoolName $SchoolName -Body @(
        if ($NoUsers) { "<div class=`"notice`">$(-join (ConvertTo-WebSetupHelp))</div>" }
        if ($Failed) { '<div class="error" role="alert"><strong class="bad">Aanmelden mislukt.</strong> De gebruikersnaam of het wachtwoord klopt niet, of het account is niet actief of tijdelijk geblokkeerd. Na 5 mislukte pogingen duurt een blokkering 15 minuten.</div>' }
        if (-not $NoUsers) {
            "<form method=`"post`" action=`"/login`">$(ConvertTo-WebTokenField $Session.Token)<input type=`"hidden`" name=`"terug`" value=`"$(ConvertTo-WebText $ReturnUrl)`">"
            "<label for=`"naam`">Gebruikersnaam</label><input type=`"text`" id=`"naam`" name=`"gebruikersnaam`" value=`"$(ConvertTo-WebText $Username)`" required maxlength=`"64`" autocomplete=`"username`"$(if (-not $Username) { ' autofocus' })>"
            "<label for=`"ww`">Wachtwoord</label><input type=`"password`" id=`"ww`" name=`"wachtwoord`" required autocomplete=`"current-password`"$(if ($Username) { ' autofocus' })>"
            '<button class="wide">Aanmelden</button></form>'
            '<p class="foot">Wachtwoord vergeten? Een beheerder kan het opnieuw instellen.</p>'
        }
    )
}

function ConvertTo-WebSetupHelp {
    <# .SYNOPSIS Uitleg als het setupvenster voorbij is. #>
    [OutputType([string])]
    param()
    '<p>De eerste beheerder maken via de website kan tot 30 minuten na het starten. Herstart de webinterface en open deze pagina meteen.</p>'
    '<p>Of in PowerShell, in de map van het project:</p><p><code>./scripts/New-WebUser.ps1</code></p><p>Met Docker: <code>docker compose run --rm pwsh -File ./scripts/New-WebUser.ps1</code></p>'
}

function ConvertTo-WebSetupPage {
    <# .SYNOPSIS Eerste beheerder maken, of uitleg als het setupvenster voorbij is. #>
    [CmdletBinding()]
    [OutputType([string])]
    # -MinutesLeft: resterende minuten van het setupvenster; relatief, dus juist in elke tijdzone (ook in Docker).
    param([Parameter(Mandatory)] [hashtable]$Session, [switch]$Expired, [int]$MinutesLeft, [string]$Username, [string]$DisplayName, [Exception]$Exception, [string]$SchoolName)

    $lead = if ($Expired) { 'Er zijn nog geen gebruikers.' } else { 'Er zijn nog geen gebruikers. Wie dit formulier als eerste invult, wordt beheerder.' }
    ConvertTo-WebLayout -Narrow -Title 'Eerste beheerder' -Active '/setup' -Lead $lead -SchoolName $SchoolName -Body @(
        if ($Expired) { "<div class=`"notice`">$(-join (ConvertTo-WebSetupHelp))</div>" }
        else {
            if ($MinutesLeft -gt 0) { "<p class=`"timer`">Nog $MinutesLeft $(if ($MinutesLeft -eq 1) { 'minuut' } else { 'minuten' }) beschikbaar. Daarna herstart je de webinterface.</p>" }
            ConvertTo-WebErrorBox $Exception -Title 'Geen beheerder gemaakt.'
            "<form method=`"post`" action=`"/setup`">$(ConvertTo-WebTokenField $Session.Token)"
            "<label for=`"naam`">Gebruikersnaam</label><input type=`"text`" id=`"naam`" name=`"gebruikersnaam`" value=`"$(ConvertTo-WebText $Username)`" required maxlength=`"64`" autocomplete=`"username`" autofocus>"
            "<label for=`"weergave`">Naam op het scherm <span class=`"optional`">(mag leeg)</span></label><input type=`"text`" id=`"weergave`" name=`"naam`" value=`"$(ConvertTo-WebText $DisplayName)`" maxlength=`"100`" autocomplete=`"name`">"
            '<label for="nieuw">Wachtwoord</label><input type="password" id="nieuw" name="wachtwoord" required minlength="12" autocomplete="new-password" aria-describedby="ww-hint">'
            '<p class="hint" id="ww-hint">Minstens 12 tekens.</p>'
            '<label for="herhaal">Herhaal het wachtwoord</label><input type="password" id="herhaal" name="herhaal" required minlength="12" autocomplete="new-password">'
            '<button class="wide">Beheerder maken</button></form>'
            '<p class="foot">Daarna maak je bij Gebruikers de andere accounts.</p>'
        }
    )
}

function ConvertTo-WebPasswordPage {
    <# .SYNOPSIS Eigen wachtwoord wijzigen; verplicht na een tijdelijk wachtwoord. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Session, [Exception]$Exception, [string]$SchoolName)

    ConvertTo-WebLayout -Narrow -Session $Session -SchoolName $SchoolName -Title 'Wachtwoord wijzigen' -Active '/wachtwoord' -Lead 'Op andere toestellen en browsers word je daarna afgemeld.' -Body @(
        if ($Session.User.MustChangePassword) { '<p class="notice">Je wachtwoord is tijdelijk. Kies eerst een eigen wachtwoord.</p>' }
        ConvertTo-WebErrorBox $Exception -Title 'Wachtwoord niet gewijzigd.'
        "<form method=`"post`" action=`"/wachtwoord`">$(ConvertTo-WebTokenField $Session.Token)"
        '<label for="huidig">Huidig wachtwoord</label><input type="password" id="huidig" name="huidig" required autocomplete="current-password" autofocus>'
        '<label for="nieuw">Nieuw wachtwoord</label><input type="password" id="nieuw" name="nieuw" required minlength="12" autocomplete="new-password" aria-describedby="ww-hint">'
        '<p class="hint" id="ww-hint">Minstens 12 tekens.</p>'
        '<label for="herhaal">Herhaal het nieuwe wachtwoord</label><input type="password" id="herhaal" name="herhaal" required minlength="12" autocomplete="new-password">'
        '<button class="wide">Wachtwoord wijzigen</button></form>'
    )
}

function ConvertTo-WebUserPage {
    <#
    .SYNOPSIS
        Gebruikers van de webinterface met hun acties.
    .PARAMETER Changed
        Gebruiker met TemporaryPassword (Invoke-WebUserAction): dat wachtwoord staat enkel op deze ene pagina.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Session, [object[]]$User = @(), $Changed, [Exception]$Exception, [hashtable]$Form = @{})

    $roles = 'Medewerker', 'Beheerder'
    $button = {
        param($Id, $Action, $Label)
        "<form method=`"post`" action=`"/gebruikers`">$(ConvertTo-WebTokenField $Session.Token)<input type=`"hidden`" name=`"id`" value=`"$Id`"><button class=`"item`" name=`"actie`" value=`"$Action`">$Label</button></form>"
    }
    ConvertTo-WebLayout -Session $Session -Title 'Gebruikers' -Active '/gebruikers' -Body @(
        '<p>Wie mag aanmelden op deze webinterface. Een <strong>Beheerder</strong> mag alles; een <strong>Medewerker</strong> raadpleegt leerlingen en runs en wijzigt één leerling tegelijk.</p>'
        ConvertTo-WebErrorBox $Exception -Title 'Niet gewijzigd.'
        if ($Changed) {
            "<div class=`"notice`" role=`"status`"><strong>Tijdelijk wachtwoord voor $(ConvertTo-WebText $Changed.Username):</strong> <code>$(ConvertTo-WebText ([Net.NetworkCredential]::new('', $Changed.TemporaryPassword).Password))</code>"
            '<p>Je ziet dit maar één keer. Geef het persoonlijk door; bij de eerste login moet het gewijzigd worden.</p></div>'
        }
        ConvertTo-WebTable -Class 'card menus' -Head 'Gebruikersnaam', 'Naam', 'Rol', 'Status', 'Laatste login', @{ Html = '<span class="visually-hidden">Acties</span>' } -Row @(foreach ($u in $User) {
                $status = if (-not $u.Active) { '<span class="muted">Niet actief</span>' } elseif ($u.Locked) { "<span class=`"bad`">Geblokkeerd tot $(ConvertTo-WebTime $u.LockedUntil)</span>" } else { '<span class="ok">Actief</span>' }
                if ($u.MustChangePassword) { $status += '<br><span class="muted">Tijdelijk wachtwoord</span>' }
                $who = ConvertTo-WebText $u.Username
                $hidden = "$(ConvertTo-WebTokenField $Session.Token)<input type=`"hidden`" name=`"id`" value=`"$($u.Id)`">"
                # Menu en deelvensters met <details>, zonder JavaScript. Verwijderen vraagt zo een tweede klik.
                $edit = "<details class=`"sub`"><summary class=`"item`">Wijzigen…</summary><form class=`"sub-form`" method=`"post`" action=`"/gebruikers`">$hidden" +
                "<label for=`"naam-$($u.Id)`">Naam</label><input type=`"text`" id=`"naam-$($u.Id)`" name=`"naam`" value=`"$(ConvertTo-WebText $u.DisplayName)`" maxlength=`"100`">" +
                "<label for=`"rol-$($u.Id)`">Rol</label>$(ConvertTo-WebSelect -Name 'rol' -Id "rol-$($u.Id)" -Selected $u.Role -Option $roles)" +
                "<button class=`"small`" name=`"actie`" value=`"wijzigen`">Opslaan</button><p class=`"muted`">De gebruikersnaam blijft vast: daarmee staan de runs op naam.</p></form></details>"
                $remove = if (-not $u.Active -and -not $u.HasRuns -and $u.Id -ne $Session.User.Id) {
                    "<hr><details class=`"sub`"><summary class=`"item danger-text`">Verwijderen…</summary><form class=`"sub-form`" method=`"post`" action=`"/gebruikers`">$hidden" +
                    "<p>Gebruiker <strong>$who</strong> definitief verwijderen? Dit kan niet ongedaan worden.</p><button class=`"small danger`" name=`"actie`" value=`"verwijderen`">Definitief verwijderen</button></form></details>"
                }
                $items = @(
                    $edit
                    if ($u.Id -ne $Session.User.Id) { & $button $u.Id 'wachtwoord' 'Nieuw tijdelijk wachtwoord' }
                    if ($u.Locked) { & $button $u.Id 'ontgrendelen' 'Ontgrendelen' }
                    if ($u.Active) { & $button $u.Id 'deactiveren' 'Deactiveren' } else { & $button $u.Id 'activeren' 'Activeren' }
                    $remove
                ) -join ''
                $actions = "<details class=`"row-menu`"><summary aria-label=`"Acties voor $who`" title=`"Acties`">⋯</summary><div class=`"row-menu-list`">$items</div></details>"
                , @($u.Username, $u.DisplayName, $u.Role, @{ Html = $status }, (ConvertTo-WebTime $u.LastLoginAt), @{ Html = $actions })
            })
        '<p class="muted">Deactiveren en een nieuw wachtwoord beëindigen open sessies meteen. Verwijderen kan enkel bij een gebruiker die niet actief is en nooit een run startte: bij de runs blijft zo altijd te zien wie wat deed.</p>'
        "<h2>Gebruiker toevoegen</h2><form class=`"card`" method=`"post`" action=`"/gebruikers`">$(ConvertTo-WebTokenField $Session.Token)<input type=`"hidden`" name=`"actie`" value=`"toevoegen`">"
        "<label for=`"gebruikersnaam`">Gebruikersnaam</label><input type=`"text`" id=`"gebruikersnaam`" name=`"gebruikersnaam`" value=`"$(ConvertTo-WebText $Form['gebruikersnaam'])`" required maxlength=`"64`" autocomplete=`"off`">"
        "<label for=`"naam`">Naam</label><input type=`"text`" id=`"naam`" name=`"naam`" value=`"$(ConvertTo-WebText $Form['naam'])`" maxlength=`"100`">"
        "<label for=`"rol`">Rol</label>$(ConvertTo-WebSelect -Name 'rol' -Id 'rol' -Selected $Form['rol'] -Option $roles)"
        '<p class="muted">Je krijgt een tijdelijk wachtwoord te zien om door te geven.</p><div><button>Toevoegen</button></div></form>'
    )
}

function ConvertTo-WebMessagePage {
    <# .SYNOPSIS Eenvoudige pagina met een melding (fout 403, 404, 500). #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string]$Title, [Parameter(Mandatory)] [string]$Message, [hashtable]$Session)
    ConvertTo-WebLayout -Session $Session -Title $Title -Active '' -Body "<p>$(ConvertTo-WebText $Message)</p>"
}

function ConvertTo-WebExtensionListPage {
    <# .SYNOPSIS Alle platformen met hun acties, de soorten om toe te voegen en het logboek. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Session, [Parameter(Mandatory)] [hashtable]$Page, [string]$Message, [Exception]$Exception)

    $tokenField = ConvertTo-WebTokenField $Session.Token
    $rows = @(foreach ($e in $Page.Extensions) {
            $name = ConvertTo-WebText $e.Name
            $link = [uri]::EscapeDataString($e.Name)
            $hidden = "$tokenField<input type=`"hidden`" name=`"naam`" value=`"$name`">"
            $button = { param($Action, $Label) "<form method=`"post`" action=`"/extensies`">$hidden<button class=`"item`" name=`"actie`" value=`"$Action`">$Label</button></form>" }
            $status = if ($e.Enabled) { '<span class="ok">Aan</span>' } else { '<span class="muted">Uit</span>' }
            if ($e.Error) { $status += "<br><span class=`"bad`">$(ConvertTo-WebText $e.Error)</span>" }
            $editLabel = if ($e.Editable) { 'Wijzigen' } else { 'Instellingen' }
            $items = @(
                "<a class=`"item`" href=`"/extensies/bewerken?naam=$link`">$editLabel</a>"
                & $button 'testen' 'Testen'
                if ($e.File) { "<a class=`"item`" href=`"/extensies/bestand?naam=$link`">Bestand downloaden</a>" }
                if ($e.Source -ne 'Builtin') { if ($e.Enabled) { & $button 'uit' 'Uitzetten' } else { & $button 'aan' 'Aanzetten' } }
                if ($e.Source -eq 'Database' -and -not $e.InConfig -and -not $e.HasHistory) {
                    "<hr><details class=`"sub`"><summary class=`"item danger-text`">Verwijderen…</summary><form class=`"sub-form`" method=`"post`" action=`"/extensies`">$hidden" +
                    "<p>Extensie <strong>$name</strong> definitief verwijderen? Dit kan niet ongedaan worden.</p><button class=`"small danger`" name=`"actie`" value=`"verwijderen`">Definitief verwijderen</button></form></details>"
                }
            ) -join ''
            $menu = "<details class=`"row-menu`"><summary aria-label=`"Acties voor $name`" title=`"Acties`">⋯</summary><div class=`"row-menu-list`">$items</div></details>"
            $origin = switch ($e.Source) { 'Builtin' { 'Ingebouwd' } 'Config' { 'school.psd1' } default { 'Deze pagina' } }
            , @($e.Name, $e.TypeLabel, $origin, @{ Html = $status }, @{ Html = $menu })
        })
    ConvertTo-WebLayout -Session $Session -Title 'Extensies' -Active '/extensies' -Body @(
        '<p>De platformen waar leerlingen naartoe gaan. Een extensie voegt een platform toe; wat aanstaat, doet mee met de volgende import of jaarovergang.</p>'
        ConvertTo-WebErrorBox $Page.Error -Title 'Configuratie niet bruikbaar.'
        ConvertTo-WebErrorBox $Exception -Title 'Niet gelukt.'
        if ($Message) { "<div class=`"notice`" role=`"status`">$(ConvertTo-WebText $Message)</div>" }
        if ($rows) { ConvertTo-WebTable -Class 'card menus' -Head 'Naam', 'Soort', 'Beheerd in', 'Status', @{ Html = '<span class="visually-hidden">Acties</span>' } -Row $rows }
        '<p class="muted">Een wijziging hier maakt open plannen ongeldig. Uitzetten verandert niets aan de accounts op dat platform. Verwijderen kan enkel zolang een extensie nooit gebruikt is.</p>'
        '<h2>Extensie toevoegen</h2>'
        if ($Page.Types) {
            '<div class="grid">'
            foreach ($t in $Page.Types) {
                "<section class=`"card`"><h3>$(ConvertTo-WebText $t.Label)</h3><p class=`"muted`">$(ConvertTo-WebText $t.Description)</p>"
                if ($t.Error) { "<p class=`"bad`">$(ConvertTo-WebText $t.Error)</p>" }
                elseif ($t.Described) { "<a class=`"button`" href=`"/extensies/toevoegen?soort=$([uri]::EscapeDataString($t.Type))`">Toevoegen</a>" }
                else { '<p class="muted">Beschrijft haar instellingen niet; stel ze in via school.psd1.</p>' }
                '</section>'
            }
            '</div>'
        }
        else { '<p>Geen extensies gevonden in de map providers.</p>' }
        '<p class="muted">Een nieuwe soort installeer je op de server zelf, in de map <code>providers</code>. Ze verschijnt dan vanzelf hier.</p>'
        if ($Page.Log) {
            '<h2>Laatste wijzigingen</h2>'
            ConvertTo-WebTable -Head 'Tijdstip', 'Wie', 'Platform', 'Wijziging' -Row @(foreach ($l in $Page.Log) { , @((ConvertTo-WebTime $l.LoggedAt), $l.Username, $l.Provider, $l.Action) })
        }
    )
}

function ConvertTo-WebExtensionField {
    <# .SYNOPSIS Formulierveld voor één instelling uit het manifest van een extensie. #>
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Field, [AllowNull()] $Value)

    $id = ConvertTo-WebText "veld:$($Field.Name)"
    $label = ConvertTo-WebText $Field.Label
    $required = if ($Field.Required) { ' required' }
    $help = if ($Field.Help) { "<p class=`"muted`">$(ConvertTo-WebText $Field.Help)</p>" }
    if ($null -eq $Value -and $Field.Kind -ne 'Map') { $Value = $Field.Default }
    switch ($Field.Kind) {
        'Secret' { }
        'Boolean' { "<label><input type=`"checkbox`" name=`"$id`" value=`"1`"$(if ($Value) { ' checked' })> $label</label>$help" }
        'Choice' {
            $options = @(foreach ($o in $Field.Options) { , @($o.Value, $o.Label) })
            # Een waarde uit school.psd1 die niet in de lijst staat, mag blijven.
            if ("$Value" -and "$Value" -cnotin @($Field.Options.Value)) { $options += , @("$Value", "$Value") }
            "<label for=`"$id`">$label</label>$(ConvertTo-WebSelect -Name "veld:$($Field.Name)" -Id "veld:$($Field.Name)" -Selected "$Value" -Option $options)$help"
        }
        'Map' {
            "<fieldset><legend>$label</legend>$help<div class=`"fields`">"
            foreach ($f in $Field.Fields) {
                $current = if ($Value -and "$($Value[$f.Name])") { $Value[$f.Name] } else { $f.Default }
                "<div><label for=`"${id}:$($f.Name)`">$(ConvertTo-WebText $(if ($f['Label']) { $f.Label } else { $f.Default }))</label><input type=`"text`" id=`"${id}:$($f.Name)`" name=`"${id}:$($f.Name)`" value=`"$(ConvertTo-WebText $current)`" maxlength=`"100`"></div>"
            }
            '</div></fieldset>'
        }
        default {
            $text = if ($Field.Kind -eq 'File' -and $Value) { [IO.Path]::GetFileName("$Value") } else { "$Value" }
            "<label for=`"$id`">$label</label><input type=`"text`" id=`"$id`" name=`"$id`" value=`"$(ConvertTo-WebText $text)`" maxlength=`"500`" autocomplete=`"off`"$required>$help"
        }
    }
}

function ConvertTo-WebExtensionPage {
    <#
    .SYNOPSIS
        Eén platform toevoegen of bewerken. Het formulier komt uit het manifest; geheimen worden nooit getoond.
    .PARAMETER Extension
        Bestaand platform (Get-Extension); zonder is het een nieuwe extensie van soort Type.
    .PARAMETER Settings
        Ingevulde waarden na een fout, zodat ze niet verloren gaan.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Session, $Extension, $Type, [string]$Name, [hashtable]$Settings, [Exception]$Exception, [bool]$Secure)

    $tokenField = ConvertTo-WebTokenField $Session.Token
    $values = if ($Settings) { $Settings } elseif ($Extension) { $Extension.Settings } else { @{} }
    $title = if ($Extension) { $Extension.Name } else { "$($Type.Label) toevoegen" }
    $hidden = if ($Extension) { "$tokenField<input type=`"hidden`" name=`"naam`" value=`"$(ConvertTo-WebText $Extension.Name)`">" }
    ConvertTo-WebLayout -Session $Session -Title $title -Active '/extensies' -Body @(
        '<p><a href="/extensies">Alle extensies</a></p>'
        ConvertTo-WebErrorBox $Exception -Title 'Niet bewaard.'
        if ($Extension -and $Extension.Error) { "<p class=`"bad`">$(ConvertTo-WebText $Extension.Error)</p>" }
        if (-not $Extension -or $Extension.Editable) {
            "<form class=`"card`" method=`"post`" action=`"/extensies`">"
            if ($Extension) { $hidden }
            else {
                "$tokenField<input type=`"hidden`" name=`"soort`" value=`"$(ConvertTo-WebText $Type.Type)`">"
                "<label for=`"naam`">Naam</label><input type=`"text`" id=`"naam`" name=`"naam`" value=`"$(ConvertTo-WebText $Name)`" required maxlength=`"40`" autocomplete=`"off`"><p class=`"muted`">Bijvoorbeeld Refter. Ligt daarna vast: accounts en historiek staan op deze naam.</p>"
            }
            # Opeenvolgende velden met dezelfde Group staan samen in een kader.
            $group = ''
            foreach ($field in $Type.Settings | Where-Object Kind -NE 'Secret') {
                if ($field.Group -ne $group) {
                    if ($group) { '</div></fieldset>' }
                    $group = $field.Group
                    if ($group) { "<fieldset><legend>$(ConvertTo-WebText $group)</legend><div class=`"fields`">" }
                }
                $html = ConvertTo-WebExtensionField -Field $field -Value $values[$field.Name]
                if ($group) { "<div>$html</div>" } else { $html }
            }
            if ($group) { '</div></fieldset>' }
            if ($Extension) {
                if ($Extension.File) { '<p class="muted">Een bestaand bestand wordt mee omgezet naar de nieuwe naam, het scheidingsteken en de kolommen.</p>' }
                '<div><button name="actie" value="bewaren">Opslaan</button></div>'
            }
            else { "<p class=`"muted`">$(if ($Type.Settings | Where-Object Kind -EQ 'Secret') { 'In de volgende stap vul je het geheim in. ' })De extensie begint uitgeschakeld: test ze en zet ze aan in de lijst.</p><div><button name=`"actie`" value=`"toevoegen`">Toevoegen</button></div>" }
            '</form>'
        }
        else {
            '<p class="muted">Deze instellingen staan in school.psd1 en kun je hier enkel bekijken.</p>'
            $rows = @(foreach ($key in $Extension.Settings.Keys | Sort-Object) {
                    $value = $Extension.Settings[$key]
                    , @($key, $(if ($value -is [string] -or $value -is [ValueType]) { "$value" } else { ConvertTo-Json $value -Compress -Depth 4 }))
                })
            if ($rows) { ConvertTo-WebTable -Head 'Instelling', 'Waarde' -Row $rows } else { '<p>Geen instellingen.</p>' }
        }
        foreach ($s in @(if ($Extension) { $Extension.Secrets })) {
            $key = ConvertTo-WebText $s.Key
            $state = if ($s.IsSet) { "<span class=`"ok`">Ingesteld</span> op $(ConvertTo-WebTime $s.UpdatedAt) door $(ConvertTo-WebText $s.UpdatedBy)." }
            elseif ($s.Fallback) { "Komt nu uit $(ConvertTo-WebText $s.Fallback). Wat je hier invult, gaat voor." }
            else { '<span class="bad">Nog niet ingesteld.</span>' }
            "<h2 id=`"geheim`">$(ConvertTo-WebText $s.Label)</h2><div class=`"card`"><p>$state</p>"
            if ($Secure) {
                $verb = if ($s.IsSet) { 'Vervangen' } else { 'Instellen' }
                "<form method=`"post`" action=`"/extensies`">$hidden<input type=`"hidden`" name=`"sleutel`" value=`"$key`"><label for=`"geheim-$key`">Nieuwe waarde</label>" +
                "<input type=`"password`" id=`"geheim-$key`" name=`"geheim`" required maxlength=`"1000`" autocomplete=`"new-password`"><p class=`"muted`">Wordt versleuteld bewaard en nooit meer getoond.</p><button name=`"actie`" value=`"geheim`">$verb</button></form>"
            }
            else { '<p class="notice">Invullen kan enkel op de server zelf (127.0.0.1) of via HTTPS: deze verbinding is niet versleuteld.</p>' }
            if ($s.IsSet) {
                "<details><summary>Wissen…</summary><form method=`"post`" action=`"/extensies`">$hidden<input type=`"hidden`" name=`"sleutel`" value=`"$key`"><button class=`"small danger`" name=`"actie`" value=`"geheim-wissen`">Bewaarde waarde wissen</button></form></details>"
            }
            '</div>'
        }
    )
}

Export-ModuleMember -Function ConvertTo-WebExtensionListPage, ConvertTo-WebExtensionPage, ConvertTo-WebText, Get-WebPlanSummary, ConvertTo-WebStudentListPage, ConvertTo-WebStudentPage, ConvertTo-WebStudentAddPage, ConvertTo-WebOverviewPage, ConvertTo-WebImportPage, ConvertTo-WebQuestionPage, ConvertTo-WebPromotionPage, ConvertTo-WebPlanPage,
ConvertTo-WebRunListPage, ConvertTo-WebRunPage, ConvertTo-WebMessagePage, ConvertTo-WebLoginPage, ConvertTo-WebSetupPage, ConvertTo-WebPasswordPage, ConvertTo-WebUserPage
