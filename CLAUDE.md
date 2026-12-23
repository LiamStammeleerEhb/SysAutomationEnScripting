# Leerlingenbeheer — eindwerk SAS

PowerShell 7 module: leerlingen syncen naar AD/Smartschool/M365 (Graph) via plan/apply.
Voorstel: `docs/voorstel.md` (enkel lezen als scope-vraag; niet standaard laden).

## Werkwijze
- Eén chat per feature (tokens). Start: lees `docs/handoff.md`. Einde feature: commit + push, handoff bijwerken.
- Adviseur/collega, geen assistent. Kort antwoorden.
- Codeertaken: voorstel → wachten op expliciete "ok" → pas dan code schrijven.
- Functiedocumentatie in `docs/functions.md`, niet in lange comments. Comment-based help kort houden (Synopsis + params + één `.EXAMPLE`; getest). Flow-uitleg in `about_Leerlingenbeheer`.
- Beslissingen/afgevallen alternatieven in `docs/decisions.md` (voedt rubric "Design").

## Structuur
- `src/Leerlingenbeheer/` module. `Public/` = geëxporteerd, `Private/` = intern, `Providers/<Naam>/` = één provider.
- Provider-interface: `Get-State`, `New-Account`, `Disable-Account`, `Move-Class`. Kern kent enkel die interface.
- Sleutel = eigen nummer (`L00001`); per platform het ID van het account (`accounts.external_id`). Nooit een ID van een ander programma als sleutel.
- `config/*.example.psd1` = template; echte config niet committen.
- `tests/Unit` (fake providers, draait in CI) · `tests/Integration`: tests tegen de mock-container (`SmartschoolMock`, `SmartschoolProvider`, `SyncSmartschool`), AD- en ketentests (`ChainADSmartschool`) enkel op lab-VM, nooit in CI.
- `web/` webinterface (Pode): `server.ps1` enkel transport, `WebLogic.psm1` logica, `WebPage.psm1` HTML. Geen synchronisatielogica hier.
- `mock/rest/` test-API voor de extensie REST API (`docker compose up -d rest-mock`, poort 8081).
- `mock/smartschool/` lokale testapp (mock) van de Smartschool-webservice, met SQLite en webpagina. API + mapping: `docs/smartschool-api.md` (bovenste tabel volstaat meestal).

## Conventies
- `Verb-Noun` met goedgekeurde werkwoorden; `[CmdletBinding(SupportsShouldProcess)]` voor alles wat wijzigt.
- Geen wachtwoorden/secrets in repo, logs of testdata. Enkel fictieve leerlingen.
- Elke public functie: Pester-test + PSScriptAnalyzer clean.

## Commando's (pwsh draait in container, niet lokaal)
- Shell: `docker compose run --rm pwsh`
- Tests: `docker compose run --rm pwsh -NonInteractive -File ./scripts/test.ps1` (Pester + PSScriptAnalyzer, compacte output)
- Mock: `docker compose up -d smartschool-mock` · integratie: `... -File ./scripts/test.ps1 -Path ./tests/Integration` (mock met accesscode starten, zie handoff)

## Tokens
- Niet lezen: `data/`, `logs/`, `*.sqlite`, `*.xlsx`, `docs/voorstel.md` tenzij nodig.
- Gerichte reads (offset/limit, grep) boven hele bestanden.
