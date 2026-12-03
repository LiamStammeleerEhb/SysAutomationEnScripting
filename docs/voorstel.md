# Voorstel v2: Leerlingenbeheer-automatisering (stageplaats)

**Vak:** System Automation & Scripting
**Taal/tooling:** PowerShell 7, Active Directory, SQLite, Pester, PSScriptAnalyzer, ImportExcel, Smartschool-webservice (mock + echt), later Microsoft Graph, Pode

## Wijzigingen t.o.v. v1

- Extra toegevoegd: wachtwoordbeleid per integratie (`Generated`, `Default`, `None`).
- Extra toegevoegd: MCP-toolset met lokaal model (suggestie lesgever), met menselijke goedkeuring voor uitvoering.
- Extra toegevoegd: groepen (`1A`) en klassen (`1AA`, `1AB`). Blijverslijst bij de jaarovergang zit in de MVP.
- MVP sterk uitgebreid: Smartschool (mock), jaarovergang met preview, configbestand per school, provider-architectuur en SQL-state zitten nu in de MVP.
- SWOT, designalternatieven en argumentatie per rubric-criterium toegevoegd.
- Nieuw: stop-vlag per integratie voor de ICT-coördinator, goedkeuringsmodus, event-gedreven aanmaak (extra).
- Bronnen aangevuld. De Smartschool-API-documentatie heb ik ondertussen van de ICT-coördinator ontvangen.

## 1. Probleem

Elk schooljaar schrijven ongeveer 100 leerlingen zich in en vertrekken er ongeveer 80 (dit jaar zo'n 560 leerlingen in totaal). Elke wijziging wordt handmatig herhaald op meerdere platformen: Active Directory, Smartschool en Microsoft 365. Wachtwoorden belanden in een Excel-bestand. Brongegevens komen onregelmatig binnen (één naam per mail, soms een Excel). Aan het einde van het jaar moeten alle klassen doorschuiven. Gevolg: vergeten uitschrijvingen, dubbele accounts, wachtwoorden in Excel en veel werk voor ICT in een drukke periode.

## 2. Oplossing

Eén PowerShell-module met een kern en losse **providers** (AD, Smartschool, later Graph). De kern leest leerlingenlijsten in, normaliseert ze, vergelijkt ze met de toestand in een SQLite-database en maakt een **plan** (wie nieuw, wie weg, wie van klas wisselt). Dat plan kan eerst bekeken worden (preview) en daarna uitgevoerd, met logging en rapport.

## 3. MVP versus extra's

**MVP (moet werken):**
1. Import van CSV, Excel en losse invoer, genormaliseerd naar één leerlingobject.
2. Provider-architectuur: elke provider implementeert dezelfde functies (`Get-State`, `New-Account`, `Disable-Account`, `Move-Class`). De kern kent enkel die interface.
3. AD-provider (lab-VM): aanmaken (OU, klasgroep, wachtwoord), uitschrijven (uitschakelen + archief-OU, niet verwijderen).
4. Smartschool-provider tegen een lokale mock, gebouwd op de officiële API-documentatie. Minstens één test tegen de echte omgeving tijdens de stage, vastgelegd.
5. SQLite-state: welke leerling heeft een account op welk platform. Basis voor vergelijking, idempotentie en audit.
6. Plan/apply met `-WhatIf`/preview, logging en rapport per run (aangemaakt, mislukt, overgeslagen).
7. `Invoke-JaarOvergang`: klassen doorschuiven, laatstejaars uitschrijven, **blijverslijst** (leerlingen die niet mogen overgaan, via CSV of parameter, ze houden hun huidige klas), preview-rapport en rollback-bestand. De preview toont expliciet wie als blijver is overgeslagen en meldt blijvers die niet in de database staan.
8. Configbestand per school (OU's, klasmapping inclusief de volgorde voor de jaarovergang, naamconventie, welke providers actief zijn). Per provider een `Enabled`-vlag, zodat de ICT-coördinator een integratie kan stopzetten zonder codewijziging.
9. Wachtwoorden niet blijvend bewaard: eenmalige export.
10. Pester-tests (parsers, gebruikersnaamlogica, kern met fake provider, elke provider apart), PSScriptAnalyzer, documentatie (README + helpfiles).

**Extra's (in volgorde van prioriteit):**
1. Event-gedreven aanmaak vanuit WISA (nieuwe leerling), met instelling `Auto` of `ApprovalRequired`. Eerst uitzoeken wat WISA aanbiedt (webhook, API of export), anders polling.
2. **Groepen en klassen:** een leerling heeft een **groep** (bv. `1A`) en een **klas** (bv. `1AA`, `1AB`). Config bepaalt de mapping naar AD-groepen en Smartschool-klassen en de doorschuifregels (bv. `1A` wordt `2A`, `1AA` wordt `2AA`). In de MVP werkt de jaarovergang met één klasniveau via de klasmapping in de config.
3. Microsoft 365-licenties via Graph.
4. Dunne web-UI (Pode) bovenop dezelfde cmdlets, of een tekstmenu als fallback.
5. CI met GitHub Actions (Pester + PSScriptAnalyzer op elke push).
6. Providers verspreiden via een interne feed (PSResourceGet), later met ondertekening en versiecontrole.
7. Foutmeldingen naar ICT via mail of Teams-webhook, retry met backoff, GDPR-retentie voor archiefaccounts.
8. **Wachtwoordbeleid per integratie:** instelling `PasswordMode` per provider: `Generated` (standaard), `Default` (vast startwachtwoord voor apps waar dat nodig is) of `None`. Het standaardwachtwoord staat niet in de repo of het gewone configbestand maar in `SecretManagement` of een omgevingsvariabele. Waar de app het ondersteunt wordt een wachtwoordwissel bij eerste aanmelding afgedwongen. Een standaardwachtwoord dat niet voldoet aan het beleid van de provider wordt geweigerd. Waar de provider geen wissel kan afdwingen, staat dat in de documentatie.
9. **MCP-server (op suggestie van de lesgever):** de module wordt als toolset beschikbaar voor een AI-model. Tools: `get_student_status`, `plan_import`, `plan_jaarovergang`, `list_providers`, `get_run_report` (alleen lezen of plannen) en `apply_plan` (enkel met een door een mens goedgekeurd plan-ID). Het model draait **lokaal** (bv. via Ollama), zodat leerlinggegevens de school niet verlaten. Tools geven geen wachtwoorden terug en beperken persoonsgegevens tot het minimum. Parameters worden gevalideerd, omdat kleine modellen niet altijd betrouwbaar tools aanroepen. Open punt: bestaat er een bruikbare SDK voor MCP-servers in PowerShell, of is een dunne wrapper nodig? Dat zoek ik uit en bespreek ik met de lesgever. Welk lokaal model werkt, test ik en leg ik vast.

## 4. Analyse (SWOT van de huidige situatie)

| | |
|---|---|
| **Sterktes** | ICT-coördinator als vaste contactpersoon; officiële Smartschool-API-docs beschikbaar; stageplaats geeft toegang tot een realistische omgeving |
| **Zwaktes** | Volledig handmatig proces; geen centrale bron van waarheid; wachtwoorden in Excel; brongegevens in wisselend formaat |
| **Kansen** | Eén plan/apply-flow voor alle platformen; automatisch aanmaken bij nieuwe inschrijving; tijdwinst in de drukke periode |
| **Bedreigingen** | GDPR (persoonsgegevens, wachtwoorden); een fout bij de jaarovergang raakt honderden accounts; API-wijzigingen bij leveranciers; ICT wil integraties kunnen stoppen |

## 5. Design: alternatieven en keuze

| Onderdeel | Alternatieven | Keuze en reden | Status |
|---|---|---|---|
| Excel inlezen | ImportExcel, COM (Excel nodig), CSV-export | ImportExcel: geen Excel-installatie nodig, werkt op PS7 | te testen fase 1 |
| AD | ActiveDirectory-module, ADSI/.NET | AD-module: leesbaar, goed gedocumenteerd, `-WhatIf` ondersteund | te testen fase 1 |
| Microsoft 365 | Graph PowerShell SDK, Graph REST | SDK voor leesbaarheid; REST als de SDK te zwaar blijkt | te testen fase 5 |
| State | SQLite, JSON-bestand, CSV | SQLite: queries, transacties en audit zonder aparte server | te testen fase 2 |
| Smartschool | Mock + echte API | Mock voor reproduceerbare tests, echte omgeving voor validatie | fase 3 |
| UI (extra) | Pode, Polaris, tekstmenu | Pode of tekstmenu; UI blijft dun | later |

Ik werk deze tabel bij met wat ik effectief getest heb en waarom iets afviel.

## 6. Testomgeving en veiligheid

- AD: Windows Server-VM als lab. Smartschool: lokale mock (Docker Compose samen met de database). Echte omgeving: minstens één gedocumenteerde test tijdens de stage.
- Enkel fictieve testdata in tests. In productie geen blijvende opslag van wachtwoorden en beperkte logging van persoonsgegevens.
- Echte AD-tests draaien lokaal op de VM. In CI draaien alleen unit-tests met gemockte providers.

## 7. Waarom dit voldoet aan de rubric

- **Analyse:** SWOT hierboven, gebaseerd op het echte proces en contact met de ICT-coördinator.
- **Design:** alternatieventabel met keuzes en reden. Originaliteit: provider-architectuur met plan/apply en een stop-vlag per integratie.
- **Kennisverwerving:** PowerShell-modules, AD, SQLite, Pester, de Smartschool-API en (extra) Graph en Pode. Ik leer ze zelf uit de officiële documentatie.
- **Usability:** README en helpfiles, preview voor elke wijziging, duidelijk rapport per run, goedkeuringsmodus en (extra) UI of menu.
- **Robust:** parametervalidatie, try/catch per provider zodat een fout bij één platform de rest niet corrupt maakt, idempotentie via de database, rollback-bestand, stop-vlag.
- **Uitbreidbaarheid:** een nieuw platform is één nieuwe provider. Gedrag zit in configuratie, niet in code.
- **Best practices / structuur:** PowerShell-modulestructuur, goedgekeurde werkwoorden (`Verb-Noun`), PSScriptAnalyzer, scheiding tussen kern en providers.
- **Testing:** Pester voor kern (fake provider) en voor elke provider, plus CI als extra.

## 8. Planning (indicatief)

| Fase | Inhoud |
|---|---|
| 1 | Analyse (SWOT, overleg ICT-coördinator), AD-lab, alternatieven testen |
| 2 | Normalisatie, parsers, SQLite-state, provider-interface, Pester-tests |
| 3 | AD-provider, Smartschool-provider + mock, plan/apply, logging |
| 4 | Jaarovergang, config per school, documentatie, MVP afronden en testen |
| 5 | Extra's in volgorde van prioriteit |

## 9. Bronnen

- Microsoft Learn: ActiveDirectory PowerShell-module
- Microsoft Learn: Microsoft Graph PowerShell SDK
- Microsoft Learn: PSResourceGet (`Install-PSResource`, `Register-PSResourceRepository`)
- Pester: https://pester.dev
- ImportExcel (Doug Finke): https://github.com/dfinke/ImportExcel
- PSScriptAnalyzer: https://github.com/PowerShell/PSScriptAnalyzer
- Pode: https://badgerati.github.io/Pode
- SQLite en een PowerShell-wrapper (bv. SimplySql of PSSQLite)
- Smartschool-webservice-documentatie: ontvangen van de ICT-coördinator (enkel met Smartschool-login beschikbaar)
