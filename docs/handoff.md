# Handoff — volgende feature: AD-provider

Lees eerst `CLAUDE.md`. Daarna enkel wat hieronder nodig is (`docs/functions.md` voor signaturen).

## Status (2026-12-06)
Klaar en getest: config, leerlingimport + normalisatie, gebruikersnamen, providercontract + fake provider, SQLite-state, Smartschool SOAP-laag + mock + provider, plan/apply-kern, **entry-script** `scripts/Sync-Students.ps1` (plan tonen → bevestigen/`-Force` → apply → rapport, transcript in `logs/`, exitcodes 0/1/2).
Tests: 86 unit, 9 integratie (mock), lint clean (nu ook `scripts/`).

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
**AD-provider** `Providers/AD/New-ADProvider.ps1`: `GetState` (OU-boom → klas), `NewAccount` (idempotent: bestaat al → enable + juiste OU, zie decisions "Heractivatie"), `DisableAccount` (disable + verplaats naar OU Uitgeschreven), `MoveClass` (OU/groep). Unit-tests met gemockte AD-cmdlets; echte tests enkel op lab-VM.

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

## Open punten
- Bij ICT-coördinator: internnummer = WISA-nummer? Smartschool-aannames in `docs/smartschool-api.md`.
- Wijziging van naam/geboortedatum wordt in state bijgewerkt maar niet naar providers gepusht (geen contractoperatie). Gebruikersnaam blijft bewust gelijk.
- Heractivatie hangt af van idempotente `NewAccount` in elke provider (AD!).

## Daarna
Jaarovergang (`-Kind JaarOvergang -EffectiveDate 1/9`), documentatie/README-afronding, eventueel Graph-provider.
