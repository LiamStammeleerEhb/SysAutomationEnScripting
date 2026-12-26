# Leerlingenbeheer

[![CI](https://github.com/LiamStammeleerEhb/SysAutomationEnScripting/actions/workflows/ci.yml/badge.svg)](https://github.com/LiamStammeleerEhb/SysAutomationEnScripting/actions/workflows/ci.yml)

PowerShell 7-module die leerlingaccounts synchroniseert vanuit de leerlingenlijst (CSV/XLSX uit WISA) naar Active Directory, Smartschool en Microsoft 365 (Graph).

Werkwijze **plan → apply**: eerst wordt een plan berekend (aanmaken, klas wijzigen, uitschrijven) en getoond. Pas na bevestiging wordt het uitgevoerd. Elke run komt met audit in een SQLite-statedatabase. Elk platform is een *provider* achter hetzelfde contract (`GetState`, `NewAccount`, `DisableAccount`, `MoveClass`, optioneel `EnsureClass`). Een fout bij één provider stopt de andere niet.

## Vereisten
- Voor gebruik met AD: een Windows-server of beheer-pc met PowerShell 7.2+ en de `ActiveDirectory`-module (op een domeincontroller al aanwezig, anders RSAT).
- Voor ontwikkeling en demo zonder AD: Docker + Docker Compose. PowerShell, Pester, PSScriptAnalyzer, ImportExcel, PSSQLite en Pode zitten in de container.
  In de container bestaat de AD-module niet. Zet daar `AD.Enabled = $false`.

## Installatie
### Windows Server met AD
Eén script, in **PowerShell 7** als administrator. Het toont eerst wat er ontbreekt en vraagt dan bevestiging:
```powershell
./scripts/Install-Leerlingenbeheer.ps1
```
Het installeert de modules, maakt `config/school.psd1` met de gegevens van je domein (enkel AD aan), maakt de OU's `Leerlingen` en `Uitgeschreven`, de klassen uit `ClassProgression`, en een snelkoppeling naar de webinterface.

- **Voorbeeldklassen:** een nieuwe config bevat een voorbeeld van een klasmapping. Het script vraagt apart of die klassen in AD mogen komen. Antwoord op een echte school **n**, vul eerst je eigen `ClassProgression` in en draai het script opnieuw.
- **Opnieuw draaien mag altijd:** wat al bestaat blijft ongemoeid, ook de config.
- Enkel kijken: `-WhatIf`. Lab of demo zonder vragen: `-Force -ExampleClasses`.

### Docker (ontwikkeling, demo zonder AD)
```bash
cp .env.example .env
cp config/school.example.psd1 config/school.psd1
docker compose build pwsh
```
`.env` en `config/school.psd1` worden niet gecommit.

## Configuratie
`config/school.psd1` (zie het voorbeeld voor alle sleutels):

| Blok | Inhoud |
|---|---|
| `SchoolName` | verplicht |
| `Username` | `Format` (tokens `{first}` `{last}` `{f}` `{id}`) en `MaxLength` (AD: 20) |
| `ColumnMap` | extra kolomnamen per veld, naast de standaard Nederlandse/Engelse namen |
| `ClassProgression` | klasmapping voor de jaarovergang: klas → doel, lijst van mogelijke doelen (keuze per leerling) of `$null` (laatste jaar) |
| `Providers.AD` | `StudentsOU` (per klas een OU eronder), `DisabledOU`, `UpnSuffix`, optioneel `Server`, `ClassGroupFormat` |
| `Providers.Smartschool` | `Url`, `RootGroup`, `BaseRole`, `DisableMethod` (`Unregister`/`Inactive`) |
| `Providers.Graph` | `TenantId`, `ClientId`, `CertificatePath` of `CertificateThumbprint`, `UpnSuffix`, optioneel `EmployeeType`, `ClassGroupFormat` |
| `Providers.<eigen naam>` | `Type = 'CsvExport'`, `Path`, optioneel `Delimiter`, `Columns`: platform zonder API |

Elke provider heeft `Enabled = $true/$false`. Is een provider ingeschakeld maar niet gevonden, dan stopt de sync vóór het plan. Secrets komen nooit in de config: de Smartschool-accesscode komt uit `SMARTSCHOOL_ACCESSCODE` (in `.env`; in productie via SecretManagement). Graph meldt aan met een certificaat; het pfx staat buiten de repo en het wachtwoord komt uit `LB_GRAPH_CERTPASSWORD`.

### Platform zonder API (CSV-export)
```powershell
Bibliotheek = @{ Enabled = $true; Type = 'CsvExport'; Path = './out/bibliotheek.csv' }
```
Dit bestand bevat altijd alle leerlingen, met status `Actief` of `Inactief`, en nooit wachtwoorden. Je laadt het zelf op in het platform. Verwijder of bewerk het niet: het is ook het geheugen van de provider. Een nieuw platform toevoegen: zie [`docs/functions.md`](docs/functions.md#extra-providers-providerstype).

### Microsoft 365 (Graph) instellen
1. Entra-beheercentrum → App-registraties → nieuwe registratie (één tenant).
2. Certificaat aanmaken en de publieke sleutel (`.cer`) uploaden onder *Certificaten en geheimen*. Geen client secret.
   ```powershell
   $cert = New-SelfSignedCertificate -Subject 'CN=Leerlingenbeheer' -CertStoreLocation Cert:\CurrentUser\My -KeySpec Signature -NotAfter (Get-Date).AddYears(2)
   Export-Certificate -Cert $cert -FilePath leerlingenbeheer.cer
   Export-PfxCertificate -Cert $cert -FilePath leerlingenbeheer.pfx -Password (Read-Host -AsSecureString)
   ```
3. API-machtigingen (toepassing) + beheerderstoestemming: `User.ReadWrite.All`, `User-PasswordProfile.ReadWrite.All`, en `Group.ReadWrite.All` als je `ClassGroupFormat` gebruikt.
4. `TenantId`, `ClientId`, `CertificatePath` en `UpnSuffix` invullen in `Providers.Graph` en `Enabled = $true`.

Licenties worden niet door de module toegewezen: gebruik groepsgebaseerde licenties in Entra.

## Gebruik
De invoerlijst heeft minstens de kolommen voornaam, naam en klas. Voorbeelden met fictieve leerlingen staan in `examples/` (`leerlingen2.csv` is een lijst zonder nummers).

**Nummers:** Leerlingenbeheer geeft elke leerling zelf een nummer (`L00001`). Daarbij houdt het per platform het ID van het account bij: AD, Smartschool, Microsoft 365 en elke extensie. Een nummer uit de lijst wordt onthouden en dient om de leerling later te herkennen, maar is nooit de sleutel.

**Lijst zonder nummers:** een leerling wordt herkend aan zijn gebruikersnaam (als die in de lijst staat) of zijn naam. Het plan toont wie zo herkend is. Bij twijfel (tikfout, andere geboortedatum, meerdere leerlingen met die naam) vraagt de website het je. Het script kan niets vragen: het stopt met uitleg en wijzigt niets. Een geboortedatum in de lijst geeft minder vragen.

```bash
# 1. preview: toont het plan en wijzigt niets (preview-run staat wel in de audit)
docker compose run --rm pwsh -File ./scripts/Sync-Students.ps1 -InputPath ./examples/leerlingen.csv -WhatIf
# 2. uitvoeren: toont het plan en vraagt "Doorvoeren? (j/n)"
docker compose run --rm pwsh -File ./scripts/Sync-Students.ps1 -InputPath ./examples/leerlingen.csv
# 3. geplande taak: zonder bevestiging
docker compose run --rm pwsh -NonInteractive -File ./scripts/Sync-Students.ps1 -InputPath ./examples/leerlingen.csv -Force
```

- **Uitschrijven is een bewuste keuze:** een import voegt enkel toe en wijzigt. Wie niet in de lijst staat, blijft zoals hij is; het plan toont hoeveel leerlingen dat zijn. Bevat de lijst alle leerlingen van de school, geef dan `-Full` mee (website: *Anders…* → *Dit is de volledige lijst van de school*). Enkel dan wordt uitgeschreven wie ontbreekt. De website vraagt daarvoor altijd een aparte bevestiging.
- **Codering:** een CSV wordt als UTF-8 gelezen (met of zonder BOM). Lukt dat niet, dan als Windows-1252 (zoals Excel vaak bewaart), met een waarschuwing. Geldt voor alle CSV-invoer.
- **Startwachtwoorden** komen eenmalig in `out/wachtwoorden-<tijd>.csv` (klas, naam, voornaam, internnummer, gebruikersnaam, startwachtwoord, platform; gesorteerd per klas), enkel voor nieuw aangemaakte of geheractiveerde accounts. Bezorg ze en verwijder het bestand daarna. Ze worden nergens anders opgeslagen.
  - Enkel de gebruiker die het script of de website draait, kan het bestand lezen. In Docker is dat root: `sudo cat out/wachtwoorden-<tijd>.csv`.
  - Valt de run hard uit, dan staan alle wachtwoorden tot dan in het bestand. De laatste regel kan "(onzeker)" vermelden: dat account was net in behandeling en bestaat misschien nog niet. Start de run gewoon opnieuw en bewaar **beide** bestanden.
- **Log**: transcript per run in `logs/`. **State**: `data/state.sqlite`.
- **Beveiliging tegen een onvolledige lijst:** zou een import met `-Full` meer dan 30% van de leerlingen uitschrijven (bij minder dan 10 leerlingen: meer dan de helft), dan stopt het script, ook met `-Force`. Klopt de lijst echt, voeg dan `-AllowMassDisable` toe.
- **Accounts die al gekoppeld zijn** worden teruggevonden met hun ID op het platform, ook als de gebruikersnaam daar gewijzigd is. Is zo'n account actief, dan blijven gebruikersnaam en wachtwoord zoals ze zijn. Het staat niet op de wachtwoordlijst; bij de run lees je "Bestond al en was actief".
- **Exitcodes**: `0` ok, afgebroken of niets te doen · `1` run (deels) mislukt · `2` config- of invoerfout (bv. een ongeldige rij: de run stopt, anders zou die leerling stil ontbreken, of met `-Full` uitgeschreven worden).
- `-CompareLive` vergelijkt de state met de providers zelf en toont verschillen (drift) als waarschuwing.

Uitgeschreven leerlingen worden uitgeschakeld, nooit verwijderd. AD verplaatst ze naar `DisabledOU`. Smartschool schrijft ze uit. Staat iemand later weer in de lijst, dan wordt het account geheractiveerd met dezelfde gebruikersnaam.

### Jaarovergang
**Via de klasmapping (standaard).** Het script schuift de leerlingen uit de state door volgens `ClassProgression`:
```bash
docker compose run --rm pwsh -File ./scripts/Sync-Students.ps1 -JaarOvergang -EffectiveDate 2027-09-01 -ChoicePath ./examples/keuzes.csv -WhatIf
```
- Klas met één doel: automatisch. Laatste jaar (`$null`): uitgeschreven.
- Klas met meerdere doelen (bv. `'4HA' = @('5HA','5AD')`): de keuze per leerling komt uit een ingevulde CSV (`Internnummer;Klas`, `-ChoicePath`). Wie nog geen keuze heeft, blijft voorlopig in zijn klas en actief. De preview meldt hoeveel leerlingen per klas nog wachten.
- In de kolom `Klas` mag ook `BLIJVER`, `ONZEKER` (blijft actief in de huidige klas tot je beslist, ook bij één vervolgklas of een laatste jaar) of `UITSCHRIJVEN` (enkel laatstejaars) staan.
- Draai later opnieuw met de aangevulde keuzelijst: wie al doorgeschoven is, schuift niet opnieuw door (tabel `promotions`). Wie nog wacht: `Get-StatePromotion -Database $db -Status Pending`.
- Een klas zonder mapping of een keuze die geen geldig doel is, stopt de run (exitcode 2).

**Via een volledige lijst** (uitzonderingen, bv. herindeling): de klasindeling van het volgende schooljaar als `-InputPath`:
```bash
docker compose run --rm pwsh -File ./scripts/Sync-Students.ps1 -InputPath ./examples/klassen-2027.csv -JaarOvergang -EffectiveDate 2027-09-01 -WhatIf
```

Voor beide routes:
- `-EffectiveDate` is standaard de eerstvolgende 1 september, of die van leerlingen die nog op een klaskeuze wachten. Smartschool krijgt die als ingangsdatum.
- Ontbrekende klassen worden aangemaakt via `EnsureClass`. Voor AD zijn dat de klas-OU en eventueel de klasgroep. Bij een gewone import is een ontbrekende klas-OU een fout.
- AD kent geen ingangsdatum en voert alles meteen uit. **Draai de jaarovergang dus pas eind augustus.** Het plan waarschuwt bij een datum in de toekomst.
- Niemand schuift ongemerkt twee keer door: een schooljaar vóór het laatst verwerkte is een fout. Een later schooljaar geeft een waarschuwing met aantallen zolang het verwerkte schooljaar nog loopt (tot 1 juni).
- Het plan (ook van een gewone import) waarschuwt als meer dan 30% van de actieve leerlingen uitgeschreven zou worden (onder de 10 leerlingen: meer dan de helft), als een hele klas verdwijnt (laatstejaars bij een jaarovergang niet), en bij klassen die nergens gekend zijn.
- **Blijvers** houden hun huidige klas, ook als de lijst iets anders zegt. Geef ze mee met `-RepeaterPath ./examples/blijvers.csv` (kolom `Internnummer`) of `-Repeater 9003,9005`. De preview toont een tabel met blijvers. Een blijver die niet in de lijst staat, blijft actief in zijn klas. Een blijver die niet in de state staat, wordt gemeld.
- **Rollback:** vlak voor de uitvoering schrijft het script de huidige state weg als `out/rollback-<tijdstip>.csv` (`-RollbackPath`). Terugdraaien is een gewone run met dat bestand en `-Full` (zonder blijven nieuw aangemaakte accounts actief):
  ```bash
  docker compose run --rm pwsh -File ./scripts/Sync-Students.ps1 -InputPath ./out/rollback-20270831-090000.csv -Full -WhatIf
  ```
  Klassen gaan terug en uitgeschreven leerlingen worden geheractiveerd (met een nieuw startwachtwoord). Accounts die tijdens de jaarovergang nieuw aangemaakt zijn, worden uitgeschakeld. Het bestand bevat persoonsgegevens: bewaar het veilig en verwijder het na de schoolstart.
  Bij de klasmapping daarna ook de doorschuifregistratie terugzetten (het script toont de regel): `Undo-Promotion -Database ./data/state.sqlite -RunId <run>`.

### Webinterface
Dezelfde import en jaarovergang in de browser: lijst opladen, plan met waarschuwingen nakijken, goedkeuren, rapport. Toont ook de runs (ook die van het script) en wie nog op een klaskeuze wacht.

**Aanmelden:** er is geen standaardwachtwoord. Zolang er geen gebruikers zijn, opent de interface de pagina **Eerste beheerder** (`/setup`): wie die als eerste invult, wordt beheerder (wachtwoord minstens 12 tekens). Dat kan tot 30 minuten na het starten; daarna herstart je de server of gebruik je het script. Zodra er een gebruiker is, bestaat `/setup` niet meer. Open de interface dus meteen na de eerste start. Zonder browser, of later voor een vergeten wachtwoord:
```bash
./scripts/New-WebUser.ps1                                        # Windows, in PowerShell 7
docker compose run --rm pwsh -File ./scripts/New-WebUser.ps1     # Linux (Docker)
```
Hetzelfde script geeft een geblokkeerde of vergeten beheerder een nieuw wachtwoord. Andere gebruikers maak je op de pagina **Gebruikers** (in het menu onder je naam): ze krijgen een tijdelijk wachtwoord dat ze bij de eerste login wijzigen. Daar wijzig je ook naam en rol (de gebruikersnaam blijft vast). Verwijderen kan enkel bij een gebruiker die niet actief is en nooit een run startte; wie runs startte, blijft gedeactiveerd staan zodat te zien blijft wie wat deed.

| Rol | Mag |
|---|---|
| Beheerder | alles: import, jaarovergang, klaskeuzes, extensies, gebruikers |
| Medewerker | overzicht, leerlingen en runs bekijken; één leerling toevoegen, van klas wijzigen of uitschrijven, en enkel die eigen plannen goedkeuren |

Na 5 foute pogingen is een account 15 minuten geblokkeerd (een beheerder kan ontgrendelen). Na 30 minuten zonder activiteit, of als de server herstart, meld je opnieuw aan. Bij elke run staat wie hem startte.

**Extensies** (in het menu onder je naam, enkel Beheerder): de platformen waar leerlingen naartoe gaan. Voeg een extensie toe (bv. een CSV-export voor de refter), wijzig ze, zet ze aan of uit, test ze (leest enkel) en download het bestand. Een nieuwe extensie begint uitgeschakeld. AD, Smartschool en Graph stel je in `school.psd1` in; de accesscode van Smartschool kun je ook hier invullen. Wat hier staat, gaat voor op `school.psd1` en geldt ook voor het script.
- Geheimen staan versleuteld in de database en worden nooit getoond. De sleutel staat in `config/school.key`: **neem dat bestand mee in je back-up, apart van de database**, en geef enkel het serveraccount toegang. Is het weg, vul dan de geheimen opnieuw in.
- Invullen kan enkel op de server zelf (`127.0.0.1`) of via een reverse proxy met HTTPS die `X-Forwarded-Proto: https` meestuurt.
- Twee soorten: **CSV-export** (een bestand dat je zelf in het programma oplaadt) en **REST API** (rechtstreekse koppeling, zie hieronder).
- Een nieuwe *soort* extensie plaats je op de server in `providers/`; opladen via de website kan bewust niet. Zelf maken: [`docs/functions.md`](docs/functions.md), "Extra providers".

**Een programma koppelen via zijn API:** kies **REST API** bij *Extensie toevoegen* en vul in wat in de API-documentatie van het programma staat: adres, manier van aanmelden, paden en veldnamen. Vul daarna het token in, kies **Testen** en dan **Aanzetten**; de volgende import maakt de accounts. Het programma moet het internnummer kunnen bewaren. Betekenis van elk veld: [`docs/functions.md`](docs/functions.md), "New-RestApiProvider".

Proberen kan met de test-API (een verzonnen ledenprogramma):
```bash
docker compose up -d rest-mock
```
| Veld | Waarde |
|---|---|
| Adres van de API | `http://127.0.0.1:8081` |
| Pad (GET), Aanmaken: pad | `/members` |
| Veld met de lijst · volgende pagina | `data` · `next` |
| Wijzigen: pad | `/members/{id}` |
| Token (Bearer) | `mock-sleutel` |

De rest blijft zoals ingevuld. Op http://127.0.0.1:8081 zie je de leden en de aanvragen. Alles wissen: `curl -X POST http://127.0.0.1:8081/_mock/reset`. Het script bereikt de test-API enkel met host-netwerk: `docker compose run --rm --entrypoint pwsh web -File ./scripts/Sync-Students.ps1 ...`.

**Leerlingen:** zoeken op naam, nummer of gebruikersnaam, filteren op klas en status. Per leerling: toestand per platform, of die afwijkt van de gewenste toestand, de laatste fout en de geschiedenis. Van daaruit kan je:
- de klas wijzigen, uitschrijven of een leerling toevoegen (een uitgeschreven leerling wordt geheractiveerd);
- bij de **Jaarovergang** per klas beslissen en daaronder uitzonderingen per leerling aanduiden (gaat door, blijft zitten, nog niet beslist, verlaat de school);
- beslissen voor wie wacht, per leerling of in bulk bij **Jaarovergang**: een klas, **Blijft zitten**, of **Nog niet beslist** (blijft wachten, komt niet in het plan).

Elke wijziging gaat via een plan dat je goedkeurt en raakt enkel die leerling(en). **Pas ook de lijst in WISA aan:** de volgende import draait een manuele wijziging anders terug. Het overzicht telt apart hoeveel leerlingen op een platform afwijken, bijvoorbeeld na een mislukte actie. Om die opnieuw te proberen: kies op de detailpagina de huidige klas.

**Windows Server:** dubbelklik op de snelkoppeling **Leerlingenbeheer** (zie Installatie), of in de map van het project, in PowerShell 7:
```powershell
./web/server.ps1 -Browse
```
Staat Smartschool aan, vul dan de accesscode in op de pagina **Extensies**, of zet ze eerst in datzelfde venster: `$env:SMARTSCHOOL_ACCESSCODE = Read-Host 'Accesscode' -MaskInput`.
**Linux (Docker):**
```bash
docker compose run --rm web
```
Open http://127.0.0.1:8090. Stoppen met Ctrl+C, niet tijdens een uitvoering.

- Opties: `-Browse` (opent de browser), `-Port`, `-Address`, `-HostName`, `-ConfigPath`, `-DatabasePath`, `-OutputPath`. Standaard dezelfde config, database en `out/`-map als het script.
- Het script en de interface gebruiken de rechten van wie ze start. Start de server dus met een account dat de wijzigingen in AD mag doen.
- Een goedgekeurd plan wordt één keer uitgevoerd, precies zoals getoond. Was er intussen een andere run, of is de config gewijzigd, dan weigert de server en maak je een nieuw plan. Een plan vervalt na een uur.
- Startwachtwoorden en rollback-bestand komen in `out/`. De interface toont enkel het pad.
- De server luistert standaard enkel op `127.0.0.1`, zonder HTTPS. Vanaf een andere computer: `-Address 0.0.0.0 -HostName leerlingen.school.local` (de naam in de adresbalk; andere namen worden geweigerd tegen DNS-rebinding). Wachtwoorden gaan dan onversleuteld over het netwerk: zet er een HTTPS-reverse proxy voor (IIS, nginx) en laat de server zelf op `127.0.0.1`. Acties in AD gebeuren met de rechten van wie de server startte, niet met die van de aangemelde gebruiker. Wie op die computer bij `data/state.sqlite` kan, kan ook gebruikers wijzigen: bescherm die map en stop de server na gebruik.

### Vanuit PowerShell
```powershell
Import-Module ./src/Leerlingenbeheer
$config = Import-SchoolConfig ./config/school.psd1
$db = Initialize-StateDatabase -Path ./data/state.sqlite
$providers = Initialize-AccountProvider -Config $config
$invoer = (Import-SyncInput -Config $config -Database $db -InputPath ./examples/leerlingen.csv).PlanArguments   # herkent leerlingen en geeft nummers
$plan = New-SyncPlan -Database $db -Provider $providers -Config $config @invoer
$plan | Invoke-SyncPlan -Database $db -Provider $providers -WhatIf
$plan | Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath ./out/pw.csv
Get-SyncReport -Database $db
# één leerling, zonder de rest te raken
New-StudentPlan -Database $db -Provider $providers -Config $config -InternalNumber L00001 -ClassCode 1AB | Invoke-SyncPlan -Database $db -Provider $providers -WhatIf
Get-StudentOverview -Database $db -Provider Smartschool | Where-Object Deviates
# jaarovergang via klasmapping
$keuzes = Import-ClassChoiceList ./examples/keuzes.csv
Invoke-JaarOvergang -Database $db -Provider $providers -Config $config -EffectiveDate 2027-09-01 -Choice $keuzes -WhatIf
```

## Tests
Unit-tests gebruiken fake providers en hebben geen netwerk nodig. Het testscript draait ook PSScriptAnalyzer:
```bash
docker compose run --rm pwsh -NonInteractive -File ./scripts/test.ps1
```

Integratietests draaien tegen de lokale Smartschool-mock. De mock moet met een accesscode starten, anders falen alle tests:
```bash
SMARTSCHOOL_ACCESSCODE=mock-accesscode docker compose up -d --force-recreate --wait smartschool-mock
```
```bash
docker compose run --rm -e SMARTSCHOOL_ACCESSCODE=mock-accesscode -e SMARTSCHOOL_URL=http://smartschool-mock:8080/Webservices/V3 pwsh -NonInteractive -File ./scripts/test.ps1 -Path ./tests/Integration
```

CI (`.github/workflows/ci.yml`) draait beide bij elke push en pull request op `main`, met dezelfde container.

De AD-integratietest wordt overgeslagen zonder AD. Op de lab-VM zet je `LB_AD_STUDENTSOU`, `LB_AD_DISABLEDOU` en `LB_AD_UPNSUFFIX`, maak je de OU's `1AA` en `2AA` aan en draai je `Invoke-Pester ./tests/Integration/ADProvider.Tests.ps1`.

De Graph-integratietest wordt overgeslagen zonder `LB_GRAPH_TENANTID`. Gebruik een test-tenant (bv. M365 developer tenant) en zet `LB_GRAPH_TENANTID`, `LB_GRAPH_CLIENTID`, `LB_GRAPH_UPNSUFFIX`, `LB_GRAPH_CERTPATH` en `LB_GRAPH_CERTPASSWORD`.

### Smartschool-testapp
`mock/smartschool/` bootst de Smartschool-webservice na, met een eigen SQLite-database. Ze test onze code en de keten, niet of de aannames over de echte Smartschool kloppen (lijst in `docs/smartschool-api.md`).
```bash
SMARTSCHOOL_ACCESSCODE=mock-accesscode docker compose up -d --build --wait smartschool-mock
```
- **Webpagina:** http://127.0.0.1:8080 toont klassen, leerlingen en de laatste oproepen. Enkel lezen, ververst elke 5 seconden.
- **Gegevens** blijven bewaard na een herstart (volume `smartschool-data`). `POST /_mock/reset` wist alles. **De integratietests doen dat ook.**
- **Storing nabootsen:** `mode` is `Error` (serverfout), `ErrorCode` (met `errorCode`), `Slow` (met `delaySeconds`, max. 60) of `None`. Optioneel `method` voor één methode.
  ```bash
  curl -X POST -H 'Content-Type: application/json' -d '{"mode":"Error"}' http://127.0.0.1:8080/_mock/fault
  ```

**Vanaf de lab-VM.** De testapp luistert standaard enkel op je eigen machine. Geef het adres van de VM-brug mee (libvirt: meestal `192.168.122.1`). De pagina staat dan ook op je laptop op dat adres:
```bash
SMARTSCHOOL_MOCK_BIND=192.168.122.1 SMARTSCHOOL_ACCESSCODE=mock-accesscode docker compose up -d --build --wait smartschool-mock
```
Op de VM, in PowerShell 7, naast de `LB_AD_...`-variabelen van de AD-test:
```powershell
$env:SMARTSCHOOL_URL = 'http://192.168.122.1:8080/Webservices/V3'
$env:SMARTSCHOOL_ACCESSCODE = 'mock-accesscode'
Invoke-Pester ./tests/Integration/ChainADSmartschool.Tests.ps1 -Output Detailed
```
De ketentest stuurt één lijst naar AD én de testapp, met een storing, een klaswissel en een uitschrijving. Voor het volledige script zet je in `config/school.psd1` bij `Smartschool` dezelfde `Url` en `Enabled = $true`.

## Structuur
```
src/Leerlingenbeheer/   module: Public/ (geëxporteerd), Private/, Providers/<Naam>/
providers/              extra providers, elk een eigen module: <Type>/<Type>.psd1
scripts/                Install-Leerlingenbeheer.ps1, Sync-Students.ps1 (entry), test.ps1
.github/workflows/      ci.yml (unit + integratie tegen mock)
config/                 *.example.psd1 (template)
mock/smartschool/       testapp: Smartschool-webservice nagebootst, met database en webpagina
mock/rest/              test-API: verzonnen ledenprogramma voor de extensie REST API
web/                    webinterface: server.ps1 (Pode), WebLogic.psm1, WebPage.psm1
tests/Unit, tests/Integration
docs/                   functions.md, decisions.md, smartschool-api.md
```

## Documentatie
- In PowerShell: `Get-Help about_Leerlingenbeheer` (overzicht en flow) en `Get-Help <functie> -Examples`
- [`docs/functions.md`](docs/functions.md): functiereferentie, objecten en het providercontract
- [`docs/decisions.md`](docs/decisions.md): designkeuzes en alternatieven die afvielen
- [`docs/smartschool-api.md`](docs/smartschool-api.md): gebruikte Smartschool-methodes en mapping

## Gebruik van AI
Voor dit project gebruikte ik Claude Code (Anthropic) als adviseur en om code, tests en documentatie te schrijven en na te kijken. Voor elke codeertaak kreeg ik eerst een voorstel; pas na mijn akkoord werd er code geschreven. De resultaten zijn gecontroleerd met Pester, PSScriptAnalyzer en CI. De labtest op AD voerde ik zelf uit op mijn VM. Ik lees de code na en zorg dat ik weet wat ze doet. Commits met hulp van AI zijn gemarkeerd met `Co-Authored-By: Claude`.

## Bronnen

### PowerShell en modules
- PowerShell: https://learn.microsoft.com/powershell/
- Pester (tests): https://pester.dev
- PSScriptAnalyzer: https://github.com/PowerShell/PSScriptAnalyzer
- PSResourceGet: https://learn.microsoft.com/powershell/module/microsoft.powershell.psresourceget/
- Pode (webinterface en mocks): https://badgerati.github.io/Pode
- PSSQLite: https://github.com/RamblingCookieMonster/PSSQLite
- ImportExcel (Doug Finke): https://github.com/dfinke/ImportExcel

### Platformen en technieken
- ActiveDirectory-module: https://learn.microsoft.com/powershell/module/activedirectory/
- Microsoft Graph, gebruikers: https://learn.microsoft.com/graph/api/resources/user
- Aanmelden met certificaat: https://learn.microsoft.com/entra/identity-platform/certificate-credentials
- PBKDF2 (wachtwoorden webgebruikers): https://learn.microsoft.com/dotnet/api/system.security.cryptography.rfc2898derivebytes
- SQLite: https://www.sqlite.org/docs.html
- Docker Compose: https://docs.docker.com/compose/
- GitHub Actions: https://docs.github.com/actions
- Smartschool-webservice: documentatie ontvangen van de ICT-coördinator (enkel met Smartschool-login beschikbaar), geraadpleegd voor `docs/smartschool-api.md` en de mock

## Beperkingen
- Webinterface: enkel bruikbaar op de computer waar ze draait. Eigen gebruikers, geen koppeling met AD en geen tweestapsverificatie. AD, Smartschool, Graph en de klasmapping aanpassen, terugdraaien met één knop en een jaarovergang via een volledige lijst zitten er niet in (dat laatste kan met het script).
- Afwijkingen per platform komen uit de eigen registratie (laatste geslaagde actie), niet live. Wie rechtstreeks in AD of Smartschool iets wijzigt, ziet dat enkel met `-CompareLive`.
- De audit bewaart geen klassen: de geschiedenis toont oude en nieuwe klas enkel bij een jaarovergang via de mapping.
- Naam- of geboortedatumwijzigingen worden in de state bijgewerkt, maar niet naar de providers gestuurd. De gebruikersnaam blijft bewust gelijk.
- Bij doorschuiven via de klasmapping wordt de groep (`GroupCode`) leeg; een volgende import vult ze aan.
- CSV-export: 'geslaagd' betekent dat het bestand klopt, niet dat het platform bijgewerkt is. Het bestand wordt per leerling herschreven (ongeveer 20 s voor 1000 nieuwe leerlingen). Is het verwijderd, dan mislukken klaswissels en uitschrijvingen tot je een kopie terugzet.
- Accounts die al bestonden vóór Leerlingenbeheer kan je nog niet koppelen. Is de gebruikersnaam bezet, dan mislukt die leerling met een melding; er wordt niets overschreven.
- REST API: geen OAuth-aanmelding, geen API's met meerdere stappen per leerling, geen wachtwoorden. Nog niet tegen een echt programma getest.
- Lege klas-OU's van vorig jaar worden niet opgeruimd. Een rollback verwijdert ook geen klassen die de jaarovergang aangemaakt heeft.
- Smartschool-klassen worden niet aangemaakt: die komen uit WISA.
- Graph: geen licentietoewijzing, geen Teams per klas; `department` van uitgeschreven accounts blijft de laatste klas.
- De AD-provider is getest op een lab-domein; het volledige script en de webinterface nog niet met AD aan. Nog niet getest tegen de echte Smartschool-API of een M365-tenant. Aannames staan in `docs/smartschool-api.md`.
