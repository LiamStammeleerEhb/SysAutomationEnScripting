# Leerlingenbeheer

Automatisering van leerlingaccounts (AD, Smartschool, later M365) via plan/apply. Zie `docs/voorstel.md`.

## Start
```bash
cp .env.example .env
docker compose build pwsh
docker compose run --rm pwsh
```

## Tests
```bash
docker compose run --rm pwsh -NonInteractive -File ./scripts/test.ps1
```

## Docs
- `docs/functions.md` — functiereferentie
- `docs/decisions.md` — designkeuzes
