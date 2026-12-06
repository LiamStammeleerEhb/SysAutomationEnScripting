# Handoff — volgende feature: Graph-provider (M365)

Lees eerst `CLAUDE.md`. Daarna enkel wat hieronder nodig is (`docs/functions.md` voor signaturen).

## Status (2026-12-06)
Klaar en getest: config, leerlingimport + normalisatie, gebruikersnamen, providercontract + fake provider, SQLite-state, Smartschool SOAP-laag + mock + provider, plan/apply-kern, entry-script `scripts/Sync-Students.ps1` (plan tonen → bevestigen/`-Force` → apply → rapport, transcript in `logs/`, exitcodes 0/1/2), AD-provider `Providers/AD/` (koppeling `employeeID`, klas = OU, optionele klasgroep, idempotente `NewAccount`), **jaarovergang** (`New-SyncPlan -Kind JaarOvergang -EffectiveDate`, optionele contractoperatie `EnsureClass` (AD: klas-OU + klasgroep), script `-JaarOvergang`, waarschuwingen toekomstige datum en > 30% uitschrijvingen; zie functions.md).
README afgewerkt (installatie, config, gebruik, jaarovergang, tests, beperkingen); fictieve voorbeeldlijsten in `examples/`.
Tests: 112 unit, 10 integratie (mock) + 1 lab-test AD (overgeslagen zonder AD), lint clean. CI: `.github/workflows/ci.yml` (unit + integratie tegen mock, via `docker compose` met `.env.example`).

Demo: `docker compose run --rm pwsh -File ./scripts/Sync-Students.ps1 -InputPath ./examples/leerlingen.csv -WhatIf`
Jaarovergang: `... -InputPath ./examples/klassen-2027.csv -JaarOvergang -EffectiveDate 2027-09-01 -WhatIf`

Flow in de module (wat het script doet):
```powershell
$config = Import-SchoolConfig ./config/school.psd1
$db = Initialize-StateDatabase -Path ./data/state.sqlite
$providers = Initialize-AccountProvider -Config $config
$plan = New-SyncPlan -Student (Import-StudentList ./examples/leerlingen.csv) -Database $db -Provider $providers -Config $config   # jaarovergang: -Kind JaarOvergang -EffectiveDate 2027-09-01
$plan | Invoke-SyncPlan -Database $db -Provider $providers -WhatIf
$plan | Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath ./out/pw.csv
Get-SyncReport -Database $db
```

## Volgende taak
**Graph-provider** (`Providers/Graph/`, `New-GraphProvider -Settings`): M365-accounts via Microsoft Graph, zelfde contract (`EnsureClass` optioneel, niet nodig). `Initialize-AccountProvider` pikt `New-GraphProvider` automatisch op. Eerst voorstel: auth (app-registratie, certificaat, geen secret in repo), koppeling internnummer (bv. `employeeId`), uitschrijven = `accountEnabled = false`, testen met fake HTTP-laag zoals bij Smartschool.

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
- `Invoke-SyncPlan` heeft geen `-Kind`/`-EffectiveDate` meer: die staan op het plan.
- Providerscriptblocks: parameters die je niet gebruikt (bv. `EffectiveDate` in AD) weglaten, anders lint-warning; extra argumenten vallen in `$args`.

## Open punten
- AD draait niet in de container: lokaal demo'en met `AD.Enabled = $false`.
- Bij ICT-coördinator: internnummer = WISA-nummer? Smartschool-aannames in `docs/smartschool-api.md`.
- Wijziging van naam/geboortedatum wordt in state bijgewerkt maar niet naar providers gepusht (geen contractoperatie). Gebruikersnaam blijft bewust gelijk.
- Jaarovergang in AD verplaatst meteen (geen ingangsdatum): pas eind augustus draaien. Lege klas-OU's van vorig jaar worden niet opgeruimd.
- AD-provider nog niet tegen echte AD gedraaid: op lab-VM `LB_AD_STUDENTSOU`/`LB_AD_DISABLEDOU`/`LB_AD_UPNSUFFIX` zetten, OU's `1AA`/`2AA` aanmaken, `Invoke-Pester ./tests/Integration/ADProvider.Tests.ps1`.
