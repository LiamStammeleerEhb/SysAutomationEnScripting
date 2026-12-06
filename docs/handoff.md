# Handoff — volgende feature: jaarovergang

Lees eerst `CLAUDE.md`. Daarna enkel wat hieronder nodig is (`docs/functions.md` voor signaturen).

## Status (2026-12-06)
Klaar en getest: config, leerlingimport + normalisatie, gebruikersnamen, providercontract + fake provider, SQLite-state, Smartschool SOAP-laag + mock + provider, plan/apply-kern, entry-script `scripts/Sync-Students.ps1` (plan tonen → bevestigen/`-Force` → apply → rapport, transcript in `logs/`, exitcodes 0/1/2), **AD-provider** `Providers/AD/` (koppeling `employeeID`, klas = OU, optionele klasgroep, idempotente `NewAccount`; zie functions.md).
Tests: 102 unit, 9 integratie (mock) + 1 lab-test AD (overgeslagen zonder AD), lint clean.

Demo: `docker compose run --rm pwsh -File ./scripts/Sync-Students.ps1 -InputPath ./in/lijst.csv -WhatIf`

Flow in de module (wat het script doet):
```powershell
$config = Import-SchoolConfig ./config/school.psd1
$db = Initialize-StateDatabase -Path ./data/state.sqlite
$providers = Initialize-AccountProvider -Config $config
$plan = New-SyncPlan -Student (Import-StudentList ./in/lijst.csv) -Database $db -Provider $providers -Config $config
$plan | Invoke-SyncPlan -Database $db -Provider $providers -WhatIf
$plan | Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath ./out/pw.csv
Get-SyncReport -Database $db
```

## Volgende taak
**Jaarovergang** (`-Kind JaarOvergang -EffectiveDate 1/9`): nieuwe klaslijst voor het volgende schooljaar → MoveClass voor iedereen, ingangsdatum doorgeven (Smartschool `officialDate`; AD negeert die). AD: ontbrekende klas-OU's faalt nu bewust (decisions "AD klas-OU") — hier beslissen of de jaarovergang ze vooraf aanmaakt.

## Valkuilen
- Scriptblocks van providers nooit met `GetNewClosure()` (verliest module-scope).
- SOAP-parameters: `[ordered]@{}` meegeven; type in signatures is `[IDictionary]` (Pester).
- Tests altijd met `-NonInteractive`.
- `.env` is geblokkeerd voor Claude. Mock moet met accesscode starten, anders falen álle integratietests met "AccessCode ... empty string":
  `SMARTSCHOOL_ACCESSCODE=mock-accesscode docker compose up -d --force-recreate --wait smartschool-mock`
  en testcontainer met `-e SMARTSCHOOL_ACCESSCODE=mock-accesscode -e SMARTSCHOOL_URL=http://smartschool-mock:8080/Webservices/V3`.
- Strict mode: hashtable-sleutels die mogelijk ontbreken lezen met `$h['key']`.
- `[Nullable[datetime]]` heeft in PS geen `.Value` (wordt automatisch uitgepakt).
- Functies met pipeline-input hebben een `process {}`-blok nodig (lint).
- Mocks die een script (`& ./scripts/...`) aanroept: in de mockbody geen `$script:`-variabelen (wijst dan naar de scriptscope van het aangeroepen script).
- `Start-/Stop-Transcript` respecteren `-WhatIf`: in scripts `-WhatIf:$false` meegeven.
- AD-cmdlets bestaan niet in de container: unit-tests definiëren globale stubs (zie `tests/Unit/ADProvider.Tests.ps1`), anders kan Pester niet mocken.
- Providerscriptblocks: parameters die je niet gebruikt (bv. `EffectiveDate` in AD) weglaten, anders lint-warning; extra argumenten vallen in `$args`.

## Open punten
- Bij ICT-coördinator: internnummer = WISA-nummer? Smartschool-aannames in `docs/smartschool-api.md`.
- Wijziging van naam/geboortedatum wordt in state bijgewerkt maar niet naar providers gepusht (geen contractoperatie). Gebruikersnaam blijft bewust gelijk.
- AD-provider nog niet tegen echte AD gedraaid: op lab-VM `LB_AD_STUDENTSOU`/`LB_AD_DISABLEDOU`/`LB_AD_UPNSUFFIX` zetten, OU's `1AA`/`2AA` aanmaken, `Invoke-Pester ./tests/Integration/ADProvider.Tests.ps1`.

## Daarna
Documentatie/README-afronding, eventueel Graph-provider.
