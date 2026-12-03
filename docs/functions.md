# Functiereferentie

Per functie: doel, parameters, output, voorbeeld. Bijwerken bij elke nieuwe/gewijzigde functie.

## Objecten

**`Leerlingenbeheer.Student`**: `InternalNumber` (sleutel), `FirstName`, `LastName`, `ClassCode` (uppercase, geen spaties), `GroupCode`, `BirthDate` (datum of `$null`).

**`Leerlingenbeheer.Provider`**: `Name`, `Context` (hashtable), `GetState`, `NewAccount`, `DisableAccount`, `MoveClass` (scriptblocks).

**`Leerlingenbeheer.Account`**: `Provider`, `InternalNumber`, `Username`, `ClassCode`, `Enabled`, `UpdatedAt`.

**`Leerlingenbeheer.Run`**: `RunId`, `Kind`, `Preview`, `Status` (`Running`/`Succeeded`/`PartiallyFailed`/`Failed`), `StartedAt`, `FinishedAt`, `Succeeded`/`Failed`/`Skipped` (tellingen), `Audit`.

**`Leerlingenbeheer.OperationResult`**: `Provider`, `Operation`, `Target`, `Status` (`Succeeded`/`Failed`/`Skipped`), `Output`, `Error`, `Timestamp` (UTC).

## Public

### Import-SchoolConfig
Leest `config/<school>.psd1`, controleert `SchoolName`, `Providers` en per provider een booleaanse `Enabled`. Vult `Username` en `ColumnMap` aan met standaardwaarden.
```powershell
$config = Import-SchoolConfig -Path ./config/school.psd1
```

### New-Student
Maakt één leerlingobject. Trimt, reduceert spaties, klas- en groepcode naar uppercase. Gooit een fout bij lege voor- of achternaam of bij een internnummer met spaties. Accepteert pipeline-input op eigenschapsnaam.
```powershell
New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1aa'
```

### Import-StudentList
Leest `.csv` (scheidingsteken `;` of `,` automatisch, UTF-8) of `.xlsx`. Herkent Nederlandse en Engelse kolomnamen; `-ColumnMap` voegt extra namen toe. Geboortedatum: `dd/MM/yyyy`, `d/M/yyyy`, `yyyy-MM-dd`, `dd-MM-yyyy`.
- Ontbrekende verplichte kolom: exception.
- Ongeldige rij: non-terminating error met rijnummer, import gaat verder.
- Dubbel internnummer: waarschuwing, eerste blijft.
```powershell
Import-StudentList -Path ./in/lijst.csv -ColumnMap @{ ClassCode = 'Klas 2026' } -ErrorVariable fouten
```

### New-AccountProvider
Maakt een provider die het contract implementeert. Alle vier de operaties zijn verplicht. Elke scriptblock krijgt `Context` als eerste argument.

| Operatie | Argumenten | Teruggave |
|---|---|---|
| `GetState` | `$Context` | objecten met `InternalNumber`, `Username`, `ClassCode`, `Enabled` |
| `NewAccount` | `$Context, $Student, $Username, $Password` | vrij |
| `DisableAccount` | `$Context, $InternalNumber` | vrij |
| `MoveClass` | `$Context, $InternalNumber, $ClassCode` | vrij |

### Invoke-ProviderOperation
Voert één operatie uit en geeft altijd een `OperationResult` terug: een fout bij één provider stopt de run niet. Ondersteunt `-WhatIf`/`-Confirm`; `GetState` draait ook bij `-WhatIf` (alleen lezen).
```powershell
Invoke-ProviderOperation -Provider $p -Operation MoveClass -ArgumentList '1001', '2AA' -Target '1001' -WhatIf
```

## State (SQLite)

Schema: `src/Leerlingenbeheer/State/Sql/NNN-*.sql`. Versie in `PRAGMA user_version`. Wijziging = nieuw bestand, nooit een bestaand aanpassen. Tabellen: `students`, `accounts` (PK internnummer+provider, unieke gebruikersnaam per provider), `runs`, `audit` (geen wachtwoorden, enkel internnummer).

| Functie | Export | Doel |
|---|---|---|
| `Initialize-StateDatabase -Path` | ja | Maakt map + database, past ontbrekende migraties toe (elk in een transactie). Idempotent. Geeft het pad terug. |
| `Get-StateStudent -Database [-InternalNumber] [-Status Active\|Left]` | ja | Student-objecten + `Status`, `UpdatedAt`. |
| `Get-StateAccount -Database [-Provider] [-InternalNumber]` | ja | Account-objecten, zelfde vorm als provider-`GetState`. |
| `Get-StateRun -Database [-RunId] [-Last 20] [-IncludeAudit]` | ja | Runs met tellingen, nieuwste eerst. |
| `Set-StateStudent -Database -Student [-Status]` | nee | Upsert op internnummer. `-WhatIf` ondersteund. |
| `Set-StateAccount -Database -Provider -InternalNumber -Username -ClassCode -Enabled` | nee | Upsert per provider. Faalt bij onbekende leerling of dubbele gebruikersnaam. |
| `Start-StateRun -Database -Kind Import\|JaarOvergang\|Manual [-Preview]` | nee | Nieuwe run, geeft run-ID. |
| `Add-StateAuditEntry -Database -RunId -Result` | nee | `OperationResult` (pipeline) naar audit. |
| `Complete-StateRun -Database -RunId [-Status]` | nee | Sluit run af; status afgeleid uit audit als niet opgegeven. Faalt bij onbekende of al afgesloten run. |
| `Invoke-StateQuery -Database -Query [-Parameters]` | nee | Enige SQLite-toegang; foreign keys aan, `DBNull` → `$null`. |

```powershell
$db = Initialize-StateDatabase -Path $env:LB_DB_PATH
Get-StateRun -Database $db -Last 1 -IncludeAudit | Select-Object -ExpandProperty Audit
```

## Private

| Functie | Doel |
|---|---|
| `ConvertTo-NormalizedText` | Trim + spaties reduceren. `-AsciiOnly`: accenten weg, lowercase, enkel `[a-z0-9]`. |
| `Get-DefaultColumnMap` | Standaard kolomnamen per veld. |
| `Get-StudentUsername` | Gebruikersnaam uit `-Format` (`{first}` `{last}` `{f}` `{id}`), `-MaxLength` (standaard 20), uniek t.o.v. `-Existing` via suffix 2, 3, ... |

## Smartschool (Providers/Smartschool)

### New-SmartschoolProvider
`-Settings` = providerblok uit de config. Faalt meteen zonder `Url` of AccessCode.

| Sleutel | Standaard | Betekenis |
|---|---|---|
| `Url` | — (verplicht) | SOAP-endpoint |
| `Namespace` | `Url` | SOAP-namespace |
| `AccessCode` | `$env:SMARTSCHOOL_ACCESSCODE` | string of SecureString |
| `RootGroup` | `Leerlingen` | `GetState` leest deze groep recursief |
| `BaseRole` | `1` | enkel accounts met deze basisrol tellen mee |
| `DisableMethod` | `Unregister` | `Unregister` = `unregisterStudent`, `Inactive` = `setAccountStatus inactive` |
| `ForcePasswordChange` | `$true` | `changePasswordAtNextLogin` bij `savePassword` |

Mapping: `GetState` → `getAllAccountsExtended`; `NewAccount` → `saveUser` + `saveUserToClass` (+ `savePassword` als er een wachtwoord is); `DisableAccount` → zie `DisableMethod`; `MoveClass` → `saveUserToClass`. `NewAccount` is idempotent (`saveUser` = upsert); faalt de klastoewijzing, dan herstelt een nieuwe run dat.
```powershell
$ss = New-SmartschoolProvider -Settings $config.Providers.Smartschool
Invoke-ProviderOperation $ss GetState
```

| Functie | Doel |
|---|---|
| `Invoke-SmartschoolCall` | `-Settings @{Url; Namespace?; AccessCode; TimeoutSec?}` `-Method` `-Parameters [ordered]`. Zet `accesscode` vooraan, POST als SOAP 1.1, geeft `return` als string. SOAP-fault, verbindingsfout of gekende foutcode → exception. `-Raw` slaat foutcode-controle over. Logt nooit parameters. |
| `New-SmartschoolSoapEnvelope` | Bouwt de envelope. Volgorde = volgorde van de hashtable. `int`→`xsd:int`, `bool`→`xsd:boolean`, rest `xsd:string` (XML-escaped). |
| `ConvertTo-SmartschoolDate` | Datum → `yyyy-MM-dd`, leeg = vandaag. |
| `Get-SmartschoolErrorCode` | Haalt `returnJsonErrorCodes` op, cachet per URL. `-Force` vernieuwt. |

```powershell
# AccessCode als SecureString wordt ook aanvaard
Invoke-SmartschoolCall -Settings $config.Providers.Smartschool -Method saveUserToClass `
    -Parameters ([ordered]@{ userIdentifier = '1001'; class = '2AA'; officialDate = '2027-09-01' })
```

## Testhulp

`tests/Unit/Fakes/New-FakeProvider.ps1`: in-memory provider. `-FailOn NewAccount,...` laat operaties falen. Aanroepen staan in `$p.Context.Calls`.
