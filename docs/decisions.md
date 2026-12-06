# Designbeslissingen

Formaat: datum · onderdeel · keuze · alternatieven · reden · status (getest/afgevallen).

| Datum | Onderdeel | Keuze | Alternatieven | Reden | Status |
|---|---|---|---|---|---|
| 2026-12-03 | Dev-omgeving | pwsh in Docker | lokale pwsh | reproduceerbaar, zelfde modules als CI | actief |
| 2026-12-03 | Provider-contract | object met 4 scriptblocks (`New-AccountProvider`) | PS-klassen, aparte module per provider | klassen herladen slecht in modules (`using module`, geen `-Force`); scriptblocks maken een fake provider triviaal | getest (unit) |
| 2026-12-03 | Foutisolatie | `Invoke-ProviderOperation` geeft altijd een resultaatobject | exceptions laten doorlopen | fout bij één platform mag de rest niet stoppen; resultaat voedt rapport | getest (unit) |
| 2026-12-03 | Sleutel | internnummer | gebruikersnaam | gebruikersnaam kan wijzigen (`changeUsername`); te checken: komt overeen met WISA? | open punt |
| 2026-12-03 | Smartschool-transport | eigen SOAP-envelope + `Invoke-WebRequest` | `New-WebServiceProxy` | bestaat niet meer in PS7; één functie is ook makkelijk te mocken | getest (unit, nog niet tegen echte API) |
| 2026-12-03 | Smartschool-fouten | numerieke return ≠ 0 in `returnJsonErrorCodes` → exception | elke numerieke return als fout | sommige methodes geven mogelijk een getal als data terug | aannames verifiëren |
| 2026-12-03 | Importfouten | ongeldige rij = non-terminating error, import gaat door | hele import stoppen | één foute rij mag 100 inschrijvingen niet blokkeren; `-ErrorAction Stop` kan nog | getest (unit) |
| 2026-12-03 | Lint | `PSUseBOMForUnicodeEncodedFile` uitgesloten | BOM toevoegen | enkel relevant voor Windows PowerShell 5.1; module is PS7-only | actief |
| 2026-12-03 | State-opslag | SQLite via PSSQLite | SimplySql, JSON-bestand | PSSQLite is klein, parameterized queries, werkt op Linux-container (SQLite 3.30); JSON mist queries/constraints | getest (unit) |
| 2026-12-03 | Schemabeheer | genummerde `.sql`-migraties + `PRAGMA user_version` | schema in code, tool zoals Flyway | geen extra afhankelijkheid, idempotent, schema leesbaar als SQL | getest (unit) |
| 2026-12-03 | Integriteit | constraints in DB (FK, uniek per provider, CHECK) | enkel in PowerShell valideren | dubbele accounts/gebruikersnamen worden hard geweigerd, ook bij bugs in de kern | getest (unit) |
| 2026-12-03 | Exports | enkel lezen (`Get-State*`) exporteren | alles exporteren | schrijven loopt via plan/apply, zodat er altijd audit is | actief |
| 2026-12-03 | Smartschool-mock | Pode (PowerShell) | Python/Flask, Node, WireMock | één taal in het project; Pode staat ook als UI-extra gepland | getest (unit + integratie) |
| 2026-12-03 | Mock-opbouw | logica in `MockHandlers.psm1`, Pode enkel transport | alles in Pode-routes | handlers testbaar zonder server; snelle unit-tests | getest |
| 2026-12-03 | Mock-concurrency | 1 thread, in-memory state | locking, SQLite in mock | mock is voor tests; eenvoud boven schaal | actief |
| 2026-12-03 | Wachtwoord in contract | `SecureString`, pas omgezet bij verzenden | string | minder kans op lekken in logs/geheugen; PSScriptAnalyzer-regel | getest |
| 2026-12-03 | Datum in contract | optionele `$EffectiveDate` | datum in Context | jaarovergang moet `officialDate` = 1 sept kunnen zetten zonder gedeelde state te wijzigen | getest |
| 2026-12-03 | Smartschool-uitschrijving | standaard `unregisterStudent`, configureerbaar `Inactive` | `delUser` | nooit definitief verwijderen; school kiest | getest (mock) |
| 2026-12-03 | Parameters SOAP-laag | `[IDictionary]` + `[ordered]` meegeven | `[OrderedDictionary]` | Pester kan functies met `[ordered]`-type niet mocken | actief |
| 2026-12-03 | Bron plan | state-DB; live `GetState` enkel met `-CompareLive` (drift als waarschuwing) | altijd live vergelijken | snel en werkt zonder netwerk; AD vereist lab-VM; drift zichtbaar maken i.p.v. stil overschrijven | getest (unit + mock) |
| 2026-12-03 | Heractivatie | `Create` met bestaande gebruikersnaam | extra contractoperatie `EnableAccount` | contract blijft 4 operaties; Smartschool `saveUser` is upsert. AD-provider moet `NewAccount` dus idempotent maken (bestaand account → enable + klas) | getest (unit) |
| 2026-12-03 | Gebruikersnaam | één naam per leerling over alle providers | per provider apart | leerling onthoudt één naam; botsingen gecontroleerd over alle providers heen | getest (unit) |
| 2026-12-03 | Startwachtwoord | één per leerling, enkel `SecureString` in geheugen, eenmalige CSV-export na de run | per provider, opslaan in DB (versleuteld) | geen geheimen in state/audit; export ook bij crash, zodat aangemaakte accounts bruikbaar blijven | getest (unit + mock) |
| 2026-12-03 | Volgorde apply | leerlingen opslaan → Create → MoveClass → Disable | volgorde van de lijst | FK accounts→students; voorspelbare audit | getest (unit) |
| 2026-12-03 | Uitschrijving | `Left` + Disable; ook `Left` met nog actief account opnieuw plannen | enkel `Active` bekijken | mislukte Disable wordt bij volgende run hersteld | getest (unit) |
| 2026-12-03 | Preview | `-WhatIf` registreert een run (`Preview`) met `Skipped`-audit | preview niet loggen | aantoonbaar wie wanneer welke preview bekeek | getest (unit) |
| 2026-12-06 | Entry-script | `scripts/Sync-Students.ps1`, geen public functie | `Sync-Student` exporteren | enkel orkestratie (I/O, bevestiging, exitcode); logica blijft testbaar in de module | getest (unit) |
| 2026-12-06 | Bevestiging | plan tonen + `Read-Host`, `-Force` voor geplande taak | `ShouldContinue`, `-Confirm` | eenvoudig; `ShouldContinue` werkt niet onder `-NonInteractive` | getest (unit) |
| 2026-12-06 | Ongeldige rijen | run stopt (exit 2) | rij overslaan en verdergaan | een overgeslagen leerling zou als uitschrijving gepland worden | getest (unit) |
| 2026-12-06 | Logging | `Start-Transcript` per run in `logs/` | eigen logfunctie | alles wat de operator zag staat in het log; wachtwoorden enkel in CSV | getest (unit) |
| 2026-12-06 | AD-koppeling | `employeeID` = internnummer | gebruikersnaam, `extensionAttribute` | stabiel bij naamswijziging; standaardattribuut, zelfde rol als `internnummer` in Smartschool | getest (unit) |
| 2026-12-06 | AD klas-OU | ontbrekende OU = fout, nooit aanmaken | automatisch aanmaken | tikfout in de lijst maakt geen OU's aan; jaarovergang kan OU's later bewust aanmaken | getest (unit) |
| 2026-12-06 | AD heractivatie | `NewAccount` op bestaand account: wachtwoord reset + enable + verplaatsen | enkel enable | leerling staat opnieuw in de wachtwoordexport, dus moet dat wachtwoord ook werken | getest (unit) |
| 2026-12-06 | AD klasgroep | optioneel via `ClassGroupFormat` | altijd groep, of nooit | niet elke school gebruikt klasgroepen; OU volstaat voor GPO's | getest (unit) |
| 2026-12-06 | Jaarovergang klassen | optionele contractoperatie `EnsureClass`, enkel gepland bij `-Kind JaarOvergang` | AD-specifieke stap in het script; altijd aanmaken | zichtbaar in plan/`-WhatIf`, kern blijft provider-agnostisch; gewone import houdt 'ontbrekende OU = fout' | getest (unit) |
| 2026-12-06 | Kind/datum op het plan | `New-SyncPlan -Kind -EffectiveDate`, `Invoke-SyncPlan` leest ze | parameters op `Invoke-SyncPlan` | preview en uitvoering kunnen niet met andere waarden draaien | getest (unit + mock) |
| 2026-12-06 | Smartschool-klassen | niet aanmaken (`saveClass` niet gebruikt) | `EnsureClass` via `saveClass` | klassen komen in de praktijk uit WISA; mock ondersteunt het niet | — |
| 2026-12-06 | Massale uitschrijving | waarschuwing bij > 30% (vanaf 10 actieve) | harde stop | de operator bevestigt het plan toch; jaarovergang heeft legitiem ~1/6 vertrekkers | getest (unit) |
| 2026-12-06 | CI | GitHub Actions, zelfde Docker-image + `docker compose` als lokaal; unit- en integratiejob (mock) | pwsh van de runner + modules installeren; enkel unit-tests | zelfde versies als lokaal, geen 'werkt bij mij'; mock-integratie vangt fouten in SOAP-laag die fakes missen. Nadeel: image-build per run | actief |
| 2026-12-06 | Graph-transport | REST via `Invoke-RestMethod` + eigen `Invoke-GraphRequest` | Microsoft.Graph-SDK (`Connect-MgGraph`) | SDK = tientallen submodules, traag laden in container, moeilijk te mocken; we gebruiken maar 10 endpoints. Paging/retry zelf geschreven (klein). Voorstel noemde SDK als eerste keuze, REST als die te zwaar bleek: dat bleek zo | getest (unit) |
| 2026-12-06 | Graph-authenticatie | client credentials met certificaat (zelf gebouwde JWT-assertion) | client secret, delegated login | geen secret in config/repo; certificaat is de aanbevolen manier voor onbeheerde apps; draait als geplande taak zonder gebruiker | getest (unit, nog niet tegen tenant) |
| 2026-12-06 | Graph-afbakening | `employeeType = 'Leerling'` + koppeling `employeeId` | filter op `employeeId ne null`, aparte administrative unit | personeel heeft ook `employeeId`; `employeeType` is filterbaar en expliciet. AU vergt extra licentie/rechten | getest (unit) |
| 2026-12-06 | Graph-klas | `department` + optionele beveiligingsgroep | enkel groepen, M365-groep/Teams per klas | `department` is altijd zichtbaar en goedkoop; groepen optioneel zoals AD. Teams per klas = Teams/SDS, buiten scope | getest (unit) |
| 2026-12-06 | Graph-uitschrijving | `accountEnabled = false` + sessies intrekken | account verwijderen | nooit definitief verwijderen (zelfde als AD/Smartschool); heractivatie hergebruikt het account | getest (unit) |
| 2026-12-06 | Graph zonder wachtwoord | random onbekend wachtwoord, account uit | `NewAccount` laten falen | Graph vereist altijd `passwordProfile`; gedrag gelijk aan AD (account uit zonder startwachtwoord) | getest (unit) |
| 2026-12-06 | Graph-licenties | niet in de provider | `assignLicense` per account | groepsgebaseerde licenties in Entra zijn eenvoudiger en schoolbreed instelbaar | actief |
| 2026-12-06 | Graph-tests | fake Graph in geheugen achter mock van `Invoke-GraphRequest`; labtest tegen tenant | mockserver zoals Smartschool | API-gedrag (filters, eventual consistency) is moeilijk na te bootsen; geen tenant beschikbaar, labtest volgt | getest (unit) |
| 2026-12-06 | Blijvers | `-Repeater` op `New-SyncPlan`: klas uit de state gaat voor op de lijst; blijver niet in lijst = blijft actief | blijvers zelf in de CSV corrigeren; blijver niet in lijst uitschrijven | de lijst komt uit WISA en wordt niet manueel aangepast; een vergeten rij mag geen account uitschakelen. Zichtbaar in het plan (`Repeaters`) en de preview | getest (unit) |
| 2026-12-06 | Rollback jaarovergang | momentopname van de state als leerlingenlijst (`Export-StateSnapshot`), terugdraaien = gewone import | JSON met omgekeerde operaties + `Invoke-Rollback`; momentopname enkel in SQLite | hergebruikt plan/apply: preview, bevestiging, audit en idempotentie gratis; bestand werkt ook als de DB stuk is. Nadeel: heractivatie geeft een nieuw startwachtwoord, aangemaakte klassen blijven | getest (unit) |
