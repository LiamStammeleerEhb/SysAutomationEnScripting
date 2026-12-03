# Handoff — volgende feature: plan/apply-kern

Lees eerst `CLAUDE.md`. Daarna enkel wat hieronder nodig is (`docs/functions.md` voor signaturen).

## Status (2026-12-03, commit 50fa692, gepusht)
Klaar en getest: config, leerlingimport + normalisatie, gebruikersnamen, providercontract + fake provider, SQLite-state (students/accounts/runs/audit), Smartschool SOAP-laag, Smartschool-mock (Pode), Smartschool-provider.
Tests: 62 unit, 8 integratie (mock), lint clean.

## Volgende taak: plan/apply-kern
Doel: lijst inlezen → vergelijken met state → plan → preview (`-WhatIf`) → uitvoeren met audit + rapport.

Voorstel (eerst voorleggen, wachten op ok):
- `Initialize-AccountProvider -Config`: per provider met `Enabled = $true` → `New-<Naam>Provider -Settings`. Uitgeschakelde providers worden overgeslagen (stop-vlag ICT).
- `New-SyncPlan -Student[] -Database -Provider[]`: acties `Create`, `Disable`, `MoveClass`, `NoChange` per (leerling, provider). Bron = DB-state; optioneel `GetState` van de provider om drift te tonen. Gebruikersnaam via `Get-StudentUsername` (bestaande namen uit `Get-StateAccount`).
- `Invoke-SyncPlan -Plan -Database [-WhatIf]`: `Start-StateRun` → per actie `Invoke-ProviderOperation` → `Add-StateAuditEntry` → bij succes `Set-StateAccount`/`Set-StateStudent` → `Complete-StateRun`. Fout bij één provider stopt de rest niet.
- Wachtwoorden: genereren als `SecureString`, eenmalige export (MVP-punt 9), nooit in DB/log.
- Rapport per run: aangemaakt / mislukt / overgeslagen (`Get-StateRun -IncludeAudit` is de basis).
- Tests: kern met `New-FakeProvider` (incl. `-FailOn`), plus één integratietest met Smartschool-mock.

## Valkuilen
- Scriptblocks van providers nooit met `GetNewClosure()` (verliest module-scope).
- SOAP-parameters: `[ordered]@{}` meegeven; type in signatures is `[IDictionary]` (Pester).
- Tests altijd met `-NonInteractive` (anders hangt Pester op een prompt).
- `.env` is geblokkeerd voor Claude (deny-regel). Mock/integratie: `-e SMARTSCHOOL_ACCESSCODE=mock-accesscode -e SMARTSCHOOL_URL=http://smartschool-mock:8080/Webservices/V3` meegeven, of gebruiker past `.env` aan.
- Strict mode: hashtable-sleutels die mogelijk ontbreken lezen met `$h['key']`, niet `$h.key`.

## Open punten (bij ICT-coördinator)
- Internnummer = WISA-nummer?
- Smartschool-aannames in `docs/smartschool-api.md` (foutcodes, formaten, basisrol, accountstatus).

## Daarna
AD-provider (vereist lab-VM voor echte tests), jaarovergang, documentatie/README-afronding.
