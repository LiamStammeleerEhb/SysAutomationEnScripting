# Handoff — volgende stap: alles testen op de lab-VM

Lees eerst `CLAUDE.md`. **Feature freeze sinds 2026-12-30:** geen nieuwe functies of providers. Deadline: 8 januari 2027, 23:59.

## Feedback docent (ontvangen 2026-12-30)
- Testapp + lijst van te controleren aannames (`docs/smartschool-api.md`) is een aanvaardbaar alternatief voor de test op de echte Smartschool. Beide gebruiken in de demo.
- Demo op eigen AD-VM met fictieve leerlingen volstaat.
- Stoppen met uitbreiden: elke wijziging moet opnieuw getest worden.
- Alles opnieuw draaien op de AD-VM: volledig script, installatiescript en webinterface.
- Analyse uitwerken (meer punten dan extra's): hoe de school vandaag werkt, aantal wijzigingen, tijd, fouten, privacy.
- AI mag, op voorwaarde dat alles uitgelegd kan worden op de mondelinge verdediging. Op tijd beginnen met demo en verdediging.

## Planning
| Wanneer | Wat | Wie |
|---|---|---|
| 30/12 – 2/1 | AD-VM: checklist hieronder | gebruiker draait, Claude lost fouten op |
| 2/1 – 5/1 | Analyse in `docs/analyse.md` | gebruiker levert cijfers |
| 4/1 – 5/1 | Quickstart fixen, akkoord docent in README en `smartschool-api.md` | Claude, na ok |
| 6/1 – 7/1 | Zip maken en testen in een lege map | samen |
| doorlopend | Verdediging en demo oefenen | gebruiker |

## Status (2026-12-23)
Webinterface v1.1 en installatiescript zijn gemerged. **CSV-export** op branch `feature/csv-export-provider`: extra providers als losse module in `providers/<Type>/`, `Type` in de config, `NoPassword`, gedeelde contracttest `tests/Unit/ProviderContract.Tests.ps1`. Zie functions.md (Extra providers) en decisions.md.
**Login webinterface** op branch `feature/web-login` (bouwt verder op de CSV-export): eigen gebruikers met rollen Beheerder/Medewerker (`web_users`, migratie 003), sessies en CSRF-token per sessie, pagina's Gebruikers en Wachtwoord, `scripts/New-WebUser.ps1`, `runs.initiator`. Eerste beheerder via `/setup` (eerste bezoeker, 30 minuten na de start) en `-Address`/`-HostName` op `web/server.ps1`. Zie functions.md (Webinterface, Webgebruikers) en decisions.md.

**Extensies** op branch `feature/web-extensions` (bouwt verder op de login): pagina Extensies, instellingen en versleutelde geheimen in de database (migratie 004), sleutel in `config/school.key`, velden beschreven in het manifest (`PrivateData.Leerlingenbeheer`). Zie functions.md (Extensies, Extra providers) en decisions.md.
**REST API** op branch `feature/rest-extension` (bouwt verder op Extensies): algemene koppeling met een JSON-API in `providers/RestApi`, test-API in `mock/rest` (compose-service `rest-mock`, poort 8081), `Group` in het manifest. Nog niet tegen een echt programma getest. Zie README en functions.md (New-RestApiProvider).
**Kern veiliger** op branch `fix/core-safety` (bouwt verder op REST API), na een kritische review: stop bij massale uitschrijving (`-AllowMassDisable`), actieve bestaande accounts behouden naam en wachtwoord (`AccountResult`), klasgroepen herstellen zich. Tests over kern én provider: `tests/Unit/CoreSafety.Tests.ps1`. AD-deel nog niet op de lab-VM gedraaid.
**Wachtwoordbestand** op branch `fix/password-export` (bouwt verder op `fix/core-safety`): per account meteen weggeschreven, kolom `Platform`, enkel leesbaar voor wie de run start. Tests: `tests/Unit/PasswordExport.Tests.ps1`. Rechten op Windows nog niet getest.
**Eigen nummers** op branch `feature/own-numbers` (bouwt verder op `fix/password-export`): sleutel = `L00001`, per platform het ID van het account (migratie 005, met kopie `.v4.bak`), lijsten zonder nummer (`Resolve-StudentIdentity`, vragen op `/import/vragen`), klein formulier voor één leerling. Een import schrijft standaard niemand uit: enkel met `-Full` of het vinkje onder *Anders…*. Providers krijgen `AccountId` in plaats van het internnummer. Tests: `tests/Unit/StudentIdentity.Tests.ps1`. **AD-deel en Graph-deel zijn enkel met mocks getest: lab-VM opnieuw doen.**

Klaar en getest: config, leerlingimport + normalisatie, gebruikersnamen, providercontract + fake provider, SQLite-state, Smartschool SOAP-laag + mock + provider, plan/apply-kern, entry-script `scripts/Sync-Students.ps1` (plan tonen → bevestigen/`-Force` → apply → rapport, transcript in `logs/`, exitcodes 0/1/2), AD-provider `Providers/AD/` (koppeling `ObjectGUID`, klas = OU, optionele klasgroep, idempotente `NewAccount`), jaarovergang (`New-SyncPlan -Kind JaarOvergang -EffectiveDate`, optionele contractoperatie `EnsureClass` (AD: klas-OU + klasgroep), script `-JaarOvergang`, waarschuwingen toekomstige datum en > 30% uitschrijvingen; zie functions.md).
**Graph-provider** `Providers/Graph/` (REST, certificaat-auth via JWT-assertion, koppeling object-ID, afbakening `employeeType`, klas = `department` + optionele klasgroep, uitschrijven = `accountEnabled=false` + sessies intrekken; zie functions.md en decisions.md).
**Blijvers + rollback**: `New-SyncPlan -Repeater` (klas uit state gaat voor, blijver niet in lijst blijft actief, `plan.Repeaters`), `Import-RepeaterList`, `Export-StateSnapshot` (rollback-bestand = state als leerlingenlijst; terugdraaien = gewone import), script `-Repeater`/`-RepeaterPath`/`-RollbackPath` (snapshot na bevestiging, vóór apply). Voorbeeld `examples/blijvers.csv`.
**Klasmapping + doorschuiven**: `ClassProgression` in de config (klas → doel / lijst van doelen / `$null` = laatste jaar), `Import-ClassChoiceList` (keuze per leerling bij splitsende klassen), `Get-PromotedStudent` (state → lijst volgend jaar; `Pending` blijft in oude klas), tabel `promotions` (migratie 002; voorkomt dubbel doorschuiven, toont wie wacht: `Get-StatePromotion -Status Pending`), `New-SyncPlan -Promotion`, `Invoke-JaarOvergang`, `Undo-Promotion`, `Get-SchoolYear`. Script: `-JaarOvergang` zonder `-InputPath` = mapping (+ `-ChoicePath`); met `-InputPath` = CSV-route (uitzonderingen). Beslissingen in decisions.md.
**Helpfiles**: `about_Leerlingenbeheer` (`src/Leerlingenbeheer/en-US/`, Nederlandse tekst) + per geëxporteerde functie Synopsis, parameters en `.EXAMPLE`, afgedwongen door `tests/Unit/Help.Tests.ps1`.
README afgewerkt (installatie, config, gebruik, jaarovergang, tests, beperkingen); fictieve voorbeeldlijsten in `examples/`.
**Smartschool-testapp** (2026-12-15): mock uitgebreid met SQLite, webpagina, logboek en storingen; zie README. De stage valt na de deadline, dus geen test op de echte Smartschool vóór het indienen.
**Webinterface v1** (2026-12-15) `web/`: overzicht, import, jaarovergang via `ClassProgression`, runs; zie README en functions.md. Nieuw in de module: `Import-SyncInput` (invoerlogica uit het script), `Get-NextEffectiveDate`, `Get-StateFingerprint`, `Invoke-SyncPlan -ExpectedState` en een slot tegen gelijktijdige uitvoeringen. Getest in de container tegen de testapp; nog niet met AD aan.
**Installatiescript** (2026-12-15) `scripts/Install-Leerlingenbeheer.ps1`: modules, config uit het domein, OU's, klassen, snelkoppeling; zie README. Webinterface start op de lab-VM (overzicht gezien, nog zonder config); installatiescript zelf nog niet op Windows gedraaid.
**Webinterface v1.1** (2026-12-16): pagina Leerlingen (zoeken, filters, afwijkingen), detail met geschiedenis, klas wijzigen/uitschrijven/toevoegen, klaskeuzes per leerling en in bulk. Module: `New-SyncPlan -InternalNumber`, `New-StudentPlan`, `New-ClassChoicePlan`, `Get-PendingPromotion`, `Get-StudentOverview`, `Get-StudentHistory`. Opgelost: dubbel doorschuiven met een andere datum, geen waarschuwing bij een ontbrekende klas, CSV in Windows-codering, overzicht toonde de gewenste toestand als de echte. Geen migratie: bestaande databases werken zonder meer. Wachtwoordbestand heeft nieuwe (Nederlandse) kolommen. Wachtenden: klas, "Blijft zitten" of "Nog niet beslist". Plan toont een samenvatting in aantallen leerlingen (`Get-WebPlanSummary`). Jaarovergang: beslissing per klas met uitzonderingen per leerling (`BLIJVER`, `ONZEKER`, `UITSCHRIJVEN`, ook in de keuzelijst-CSV). Wie na de jaarovergang toegevoegd is, wordt bij een tweede run voor hetzelfde schooljaar `Pending` (module, script en pagina).
Tests: 676 unit, 118 integratie (mock) + lab-tests AD en Graph (overgeslagen zonder AD/tenant), lint clean. CI: `.github/workflows/ci.yml` (unit + integratie tegen mock, via `docker compose` met `.env.example`).

Demo: `docker compose run --rm pwsh -File ./scripts/Sync-Students.ps1 -InputPath ./examples/leerlingen.csv -WhatIf`
Jaarovergang (mapping): `... -JaarOvergang -EffectiveDate 2027-09-01 -ChoicePath ./examples/keuzes.csv -RepeaterPath ./examples/blijvers.csv -WhatIf`
Jaarovergang (lijst): `... -InputPath ./examples/klassen-2027.csv -JaarOvergang -EffectiveDate 2027-09-01 -RepeaterPath ./examples/blijvers.csv -WhatIf`

Flow in de module (wat het script doet):
```powershell
$db = Initialize-StateDatabase -Path ./data/state.sqlite
$config = Import-SchoolConfig ./config/school.psd1 -Database $db   # met de extensies uit de database
$providers = Initialize-AccountProvider -Config $config
$invoer = (Import-SyncInput -Config $config -Database $db -InputPath ./examples/leerlingen.csv).PlanArguments
$plan = New-SyncPlan -Database $db -Provider $providers -Config $config @invoer   # lijst-jaarovergang: -Kind JaarOvergang -EffectiveDate 2027-09-01
$plan | Invoke-SyncPlan -Database $db -Provider $providers -WhatIf
$plan | Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath ./out/pw.csv
Get-SyncReport -Database $db
Invoke-JaarOvergang -Database $db -Provider $providers -Config $config -EffectiveDate 2027-09-01 -Choice (Import-ClassChoiceList ./examples/keuzes.csv) -WhatIf
```

## Volgende taak: checklist AD-VM
Gebruik de huidige `main`. Enkel fictieve leerlingen. Noteer per stap: datum, geslaagd of niet, foutmelding.

**Voorbereiden**
- [ ] Snapshot van de VM nemen, zodat je van nul kan herbeginnen.
- [ ] `git pull` (of een nieuwe clone) op de VM.
- [ ] Testapp op de laptop, bereikbaar vanaf de VM (README, *Vanaf de lab-VM*): `SMARTSCHOOL_MOCK_BIND=192.168.122.1`.

**Installatie**
- [ ] `./scripts/Install-Leerlingenbeheer.ps1 -WhatIf`, daarna zonder `-WhatIf` (nog nooit op Windows gedraaid). Nog eens draaien: niets mag veranderen.
- [ ] In `config/school.psd1` Smartschool aanzetten met de `Url` van de testapp; `SMARTSCHOOL_ACCESSCODE` zetten.

**Script en tests**
- [ ] `Sync-Students.ps1` met `examples/leerlingen.csv`: eerst `-WhatIf`, dan echt. Controleren in AD en in de testapp.
- [ ] Klaswissel en uitschrijving (`-Full`), daarna dezelfde leerling terug: heractiveren met dezelfde gebruikersnaam.
- [ ] Jaarovergang: `-WhatIf` (toont ook `EnsureClass`), dan echt. Rollback: rollback-bestand importeren en `Undo-Promotion`.
- [ ] `ADProvider.Tests.ps1` (OU's `1AA`/`2AA` en `LB_AD_*`, zie README) en `ChainADSmartschool.Tests.ps1`.

**Webinterface** (`./web/server.ps1 -Browse`, AD aan)
- [ ] Eerste beheerder via `/setup`, import en jaarovergang met de lijsten uit `examples/`.
- [ ] Pagina Leerlingen: kolom AD, uitschrijven en heractiveren, klas wijzigen. Een klas zonder OU faalt bewust.

**Randgevallen**
- [ ] Klasgroep verwijderen, klas wijzigen (faalt), groep terugzetten, opnieuw: leerling zit in de groep.
- [ ] Vooraf zelf een AD-gebruiker met dezelfde gebruikersnaam maken en importeren: moet mislukken zonder iets te wijzigen.
- [ ] Gekoppeld account hernoemen in AD en de klas wijzigen: moet lukken.
- [ ] Wachtwoordbestand in `out/`: `icacls` toont enkel de eigen gebruiker, accenten correct in Excel.
- [ ] `icacls` op `config/school.key` nakijken.

Elke fout oplossen met een test; mocks moeten teruggeven wat echte AD teruggeeft.

**Gekende fouten, als er tijd is** (fixes, geen nieuwe functies; eerst een voorstel):
- Voorbeeldimport faalt op een schone installatie: AD staat aan in de voorbeeldconfig (Quickstart, gepland).
- Klascodes niet gevalideerd: `1A,OU=ADMINS` wordt aanvaard en komt ongefilterd in de DN.
- Een waarde die met `=` begint komt als formule in het wachtwoordbestand (CSV).
- Een gecrashte run blijft op `Running`.

**Niet meer vóór de deadline** (feature freeze): `feature/link-accounts`, `feature/web-classes`, wachtwoorden resetten, MCP-server, WISA-koppeling en andere nieuwe functies.
Na de deadline: test op de echte Smartschool (begin met enkel lezen), aannames uit `docs/smartschool-api.md` afvinken.

## Valkuilen
- Nieuwe webroute: standaard enkel voor een Beheerder. Mag een Medewerker ze ook, dan toevoegen aan `$StaffRoute` in `WebLogic.psm1` én aan de lijst in `tests/Integration/WebLogin.Tests.ps1`. Gebruik enkel `Add-PodeRoute` met vaste `-Method` en `-Path`: de test leest ze uit `server.ps1`.
- Pode-middleware die niets teruggeeft, laat de aanvraag door: altijd expliciet `return $false` bij een weigering.
- `Set-PodeCookie` kent geen `SameSite`: het cookie wordt gezet met de header uit `Get-WebCookie`.
- `Invoke-WebRequest -WebSession` onthoudt ook headers en Content-Type van vorige aanvragen: in tests telkens een nieuwe sessie met hetzelfde cookie.
- De foutlog van Pode (terminal) is niet te zien als de uitvoer naar een bestand gaat: bij een 500 in een integratietest tijdelijk `New-PodeLoggingMethod -File` gebruiken.
- Pode: elke route en taak draait in een eigen runspace. Geef plannen (gegevens) door via `PodeState`, nooit providers: hun scriptblocks horen bij de runspace die ze maakte.
- Pode bewaart uploads per bestandsnaam en geeft 400 bij twee gelijke of lege namen. De POST-routes met uploads staan daarom op `-ContentType application/octet-stream` en de middleware leest het formulier zelf.
- `-ErrorVariable` bevat ook fouten die binnenin opgevangen zijn (daarom controleert `Read-CsvFile` UTF-8 zonder uitzondering); gebruik `2>&1` om enkel echte fouten te zien.
- Nieuwe module in `Dockerfile` (Pode): eerst `docker compose build pwsh web`. Anders falen 5 tests in `InstallScript.Tests.ps1`.
- Provider in `providers/`: bestanden schrijven via .NET, niet via cmdlets die `-WhatIf` volgen. Relatieve paden vanaf de projectmap.
- `Should -Match` op een lijst eist dat élk element klopt; eerst `-join`.
- Graph: extensiemethodes (`GetRSAPrivateKey`) werken niet in PS; gebruik `[RSACertificateExtensions]::GetRSAPrivateKey($cert)`.
- Fakes moeten kopieën teruggeven (`PSObject.Copy()`), anders wijzigt een PATCH het object dat de provider nog vasthoudt.
- Graph-fouten: `$_.Exception.Data['StatusCode']` (gezet door `Invoke-GraphRequest`).
- Scriptblocks van providers nooit met `GetNewClosure()` (verliest module-scope).
- SOAP-parameters: `[ordered]@{}` meegeven; type in signatures is `[IDictionary]` (Pester).
- Tests altijd met `-NonInteractive`.
- Website in Docker zonder accesscode gestart: import faalt met "geen AccessCode". Invullen op de pagina Extensies, of starten met `docker compose run -d --name eindwerk-web -e SMARTSCHOOL_ACCESSCODE=mock-accesscode web`.
- Integratietests wissen de testapp. Een nieuwe import herstelt dat niet (de sync vergelijkt met de database, niet met het platform). Demo-gegevens sparen: apart project, `SMARTSCHOOL_MOCK_PORT=18080 docker compose -p lbtest ...`.
- `.env` is geblokkeerd voor Claude. Mock moet met accesscode starten, anders falen álle integratietests met "AccessCode ... empty string":
  `SMARTSCHOOL_ACCESSCODE=mock-accesscode docker compose up -d --force-recreate --wait smartschool-mock`
  en testcontainer met `-e SMARTSCHOOL_ACCESSCODE=mock-accesscode -e SMARTSCHOOL_URL=http://smartschool-mock:8080/Webservices/V3`.
- Strict mode: hashtable-sleutels die mogelijk ontbreken lezen met `$h['key']`.
- `[Nullable[datetime]]` heeft in PS geen `.Value` (wordt automatisch uitgepakt).
- Functies met pipeline-input hebben een `process {}`-blok nodig (lint).
- Mocks die een script (`& ./scripts/...`) aanroept: in de mockbody geen `$script:`-variabelen (wijst dan naar de scriptscope van het aangeroepen script).
- `Start-/Stop-Transcript` respecteren `-WhatIf`: in scripts `-WhatIf:$false` meegeven.
- `Move-ADObject -PassThru` geeft een ADObject zonder `SamAccountName`: het oorspronkelijke gebruikersobject blijven gebruiken. Mocks moeten teruggeven wat echte AD teruggeeft.
- AD-cmdlets bestaan niet in de container: unit-tests definiëren globale stubs (zie `tests/Unit/ADProvider.Tests.ps1`), anders kan Pester niet mocken.
- `Invoke-SyncPlan` heeft geen `-Kind`/`-EffectiveDate` meer: die staan op het plan.
- Scripttests: altijd `-RollbackPath` in `$TestDrive` meegeven, anders schrijft een jaarovergangstest naar `out/`.
- `ForEach-Object Eigenschap` (member-naam) respecteert `-WhatIf` ("Retrieve the value for property ...") en geeft dan niets terug: in module/script `Select-Object -ExpandProperty` gebruiken.
- Nieuwe geëxporteerde functie: help met Synopsis, elke parameter en `.EXAMPLE`, anders faalt `Help.Tests.ps1`.
- Nieuwe migratie = schemaversietest in `tests/Unit/State.Tests.ps1` ophogen.
- Providerscriptblocks: een ongebruikte parameter vóór een die je wel nodig hebt: `$null = $EffectiveDate`; achteraan weglaten (extra argumenten vallen in `$args`).

- `Get-StateFingerprint` vraagt een bijgewerkte database (eerst `Initialize-StateDatabase`).
- `Invoke-StateQuery` zonder rijen: `(...).kolom` faalt in strict mode; gebruik `ForEach-Object { $_.kolom }`.
- Het adres in `.env` van de gebruiker heeft geen pad: geef bij integratietests altijd `-e SMARTSCHOOL_URL=http://smartschool-mock:8080/Webservices/V3` mee, anders "ongeldig XML-antwoord".

- `foreach ($x in Functie)` met een functie die `, $lijst` teruggeeft, loopt één keer met de hele lijst: eerst in een variabele zetten.
- `*.localhost` wijst in een container altijd naar die container zelf, ook met een netwerkalias.

## Open punten
- `config/school.key` op Windows erft de rechten van de map `config/`: nakijken op de lab-VM.
- `Import-ListFile` neemt bij meerdere passende kolommen de eerste in het bestand, niet die uit `ColumnMap` (`Import-StudentList` doet dat wel).
- Graph nog niet tegen een tenant gedraaid: navragen bij de middelbare school (Office 365) of een M365 developer tenant. Dan `LB_GRAPH_*` zetten en `tests/Integration/GraphProvider.Tests.ps1` draaien. Te checken: `employeeType`-filter zonder advanced query, replicatievertraging bij klasgroep.
- AD draait niet in de container: lokaal demo'en met `AD.Enabled = $false`.
- Bij ICT-coördinator: Smartschool-aannames in `docs/smartschool-api.md`.
- Wijziging van naam/geboortedatum wordt in state bijgewerkt maar niet naar providers gepusht (geen contractoperatie). Gebruikersnaam blijft bewust gelijk.
- Klasmapping: `GroupCode` wordt leeg na doorschuiven. Rollback = snapshot importeren + `Undo-Promotion -RunId` (twee stappen). Een run zonder plan-items (bv. enkel `Pending`/blijvers) schrijft geen `promotions`.
- Ketentest `tests/Integration/ChainADSmartschool.Tests.ps1` slaagt met nagebootste AD; nog te draaien op de lab-VM. Bereikbaarheid VM → testapp (`SMARTSCHOOL_MOCK_BIND=192.168.122.1`) nog niet geprobeerd.
- Jaarovergang in AD verplaatst meteen (geen ingangsdatum): pas eind augustus draaien. Lege klas-OU's van vorig jaar worden niet opgeruimd.
- AD-provider bewezen op de lab-VM (`school.lab`, 2026-12-15, commit 4ff2544): aanmaken, klaswissel, uitschrijven, heractiveren en klasgroepen, 1 passed. Opnieuw draaien (PowerShell 7 op de VM): `LB_AD_STUDENTSOU`/`LB_AD_DISABLEDOU`/`LB_AD_UPNSUFFIX` zetten, OU's `1AA`/`2AA` moeten bestaan, `Invoke-Pester ./tests/Integration/ADProvider.Tests.ps1`. Volledig script (`Sync-Students.ps1`) nog niet tegen AD gedraaid.
