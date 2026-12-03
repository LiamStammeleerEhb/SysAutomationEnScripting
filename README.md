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

Integratietests tegen de Smartschool-mock:
```bash
docker compose up -d smartschool-mock
docker compose run --rm pwsh -NonInteractive -File ./scripts/test.ps1 -Path ./tests/Integration/SmartschoolMock.Tests.ps1
```

## Docs
- `docs/functions.md` — functiereferentie
- `docs/decisions.md` — designkeuzes
