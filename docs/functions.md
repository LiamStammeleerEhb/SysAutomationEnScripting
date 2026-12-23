# Functiereferentie

Per functie: doel, parameters, output, voorbeeld. Bijwerken bij elke nieuwe/gewijzigde functie.

In PowerShell: `Get-Help about_Leerlingenbeheer` (flow, `src/Leerlingenbeheer/en-US/`) en comment-based help per functie (Synopsis, elke parameter, minstens één `.EXAMPLE`; afgedwongen door `tests/Unit/Help.Tests.ps1`).

## Objecten

**`Leerlingenbeheer.Student`**: `InternalNumber` (sleutel; door ons gemaakt, `L00001`), `FirstName`, `LastName`, `ClassCode` (uppercase, geen spaties), `GroupCode`, `BirthDate` (datum of `$null`). Uit de state ook `ListNumber` (nummer uit de lijst).

**`Leerlingenbeheer.Provider`**: `Name`, `Context` (hashtable), `GetState`, `NewAccount`, `DisableAccount`, `MoveClass`, `EnsureClass` (scriptblocks; `EnsureClass` kan `$null` zijn), `NoEffectiveDate` (platform voert alles meteen uit: AD, Graph).

**`Leerlingenbeheer.Account`**: `Provider`, `InternalNumber`, `ExternalId` (ID op dat platform), `Username`, `ClassCode`, `Enabled`, `UpdatedAt`.

**`Leerlingenbeheer.Run`**: `RunId`, `Kind`, `Preview`, `Status` (`Running`/`Succeeded`/`PartiallyFailed`/`Failed`), `StartedAt`, `FinishedAt`, `Succeeded`/`Failed`/`Skipped` (tellingen), `Audit`.

**`Leerlingenbeheer.SyncPlan`**: `CreatedAt`, `Kind` (`Import`/`JaarOvergang`/`Manual`), `EffectiveDate` (of `$null`), `Providers` (namen), `Students` (lijst, eerste bij dubbel internnummer), `Leavers` (uit te schrijven, uit state), `Full` (volledige lijst), `NotListed` (aantal actieve leerlingen dat niet in de lijst staat en blijft zoals het is), `Items` (PlanItems), `StateChanges` (aantal leerlingen dat nieuw is of van klas/status wijzigt, plus nieuwe blijvers en nieuwe `Pending`; ook zonder actie op een platform), `Scoped` (plan met `-InternalNumber`), `Repeaters`, `Promotions` (uit `-Promotion`), `Warnings` (drift, dubbels, toekomstige ingangsdatum, massale uitschrijving, verdwenen klas, onbekende klas, blijvers, openstaande klaskeuzes).

**`Leerlingenbeheer.Repeater`**: `InternalNumber`, `CurrentClass` (state, of `$null`), `ListedClass` (lijst, of `$null`), `Status` (`Kept`/`KeptNotListed`/`NotInState`).

**`Leerlingenbeheer.ClassChoice`**: `InternalNumber`, `ClassCode` (gekozen klas volgend schooljaar).

**`Leerlingenbeheer.Promotion`**: `InternalNumber`, `SchoolYear`, `FromClass`, `ToClass` (`$null` bij `Pending`/`Graduated`), `Status` (`Promoted`/`Pending`/`Repeated`/`Graduated`/`AlreadyDone`), `Student` (leerling met klas volgend jaar; `$null` bij `Graduated`).

**`Leerlingenbeheer.StatePromotion`**: rij uit tabel `promotions`: `InternalNumber`, `SchoolYear`, `FromClass`, `ToClass`, `Status`, `RunId`, `UpdatedAt`.

**`Leerlingenbeheer.PendingPromotion`**: `InternalNumber`, `FirstName`, `LastName`, `ClassCode`, `SchoolYear`, `Targets` (geldige klassen).

**`Leerlingenbeheer.StudentOverview`**: velden van `Student` + `Status`, `UpdatedAt`, `Username`, `Deviates`, `Accounts`: per platform `Provider`, `Enforced` (ingeschakeld), `Status` (`Active`/`Disabled`/`None`), `Username`, `ClassCode`, `UpdatedAt`, `Deviation` (`$null`/`NoAccount`/`Disabled`/`OtherClass`/`StillActive`).

**`Leerlingenbeheer.StudentHistory`**: `Timestamp` (UTC), `Provider`, `Operation`, `Status`, `Message`, `RunId`, `Kind`, `FromClass`/`ToClass` (enkel bij een jaarovergang via de mapping).

**`Leerlingenbeheer.PlanItem`**: `Provider`, `Operation` (`EnsureClass`/`Create`/`MoveClass`/`Disable`/`NoChange`), `InternalNumber` (`$null` bij `EnsureClass`), `Username`, `ClassCode` (doelklas), `Reason`, `Student`.

**`Leerlingenbeheer.SyncReport`**: `RunId`, `Preview`, `Provider`, `Succeeded`, `Failed`, `Skipped`, `Errors` (`"<operatie> <internnummer>: <melding>"`).

**`Leerlingenbeheer.OperationResult`**: `Provider`, `Operation`, `Target`, `Status` (`Succeeded`/`Failed`/`Skipped`), `Output`, `Error`, `Timestamp` (UTC).

**`Leerlingenbeheer.SyncInput`**: `Students`, `Promotions` (leeg bij een lijst), `PlanArguments` (hashtable om te splatten op `New-SyncPlan`).

## Public

### Import-SchoolConfig
Leest `config/<school>.psd1`, controleert `SchoolName`, `Providers` en per provider een booleaanse `Enabled`. Vult `Username` en `ColumnMap` aan met standaardwaarden. Optioneel `ClassProgression` (klas → doel, lijst van doelen of `$null` = laatste jaar): geen lege klas/doel, geen klas naar zichzelf, geen dubbel doel.
Met `-Database` komen de extensies en geheimen van de pagina Extensies erbij (zie Extensies); het script en de website doen dat altijd. Een geheim komt als `SecureString`, enkel voor ingeschakelde platformen (of `-SecretFor <naam>`).
```powershell
$config = Import-SchoolConfig -Path ./config/school.psd1 -Database ./data/state.sqlite
```

### New-Student
Maakt één leerlingobject. Trimt, reduceert spaties, klas- en groepcode naar uppercase. Gooit een fout bij lege voor- of achternaam of bij een internnummer met spaties. Zonder nummer: `Resolve-StudentIdentity` geeft er een. Accepteert pipeline-input op eigenschapsnaam.
```powershell
New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1aa'
```

### Import-StudentList
Leest `.csv` (scheidingsteken `;` of `,` automatisch, of `-Delimiter`; codering: zie `Read-CsvFile`) of `.xlsx`. Herkent Nederlandse en Engelse kolomnamen; `-ColumnMap` voegt extra namen toe. Geboortedatum: `dd/MM/yyyy`, `d/M/yyyy`, `yyyy-MM-dd`, `dd-MM-yyyy`.
- Verplichte kolommen: voornaam, naam, klas. Optioneel: internnummer, gebruikersnaam, geboortedatum, groep. Elk object krijgt `RowNumber` en `Username` erbij. Ontbreekt er een: exception. Meldingen gebruiken Nederlandse veldnamen.
- Ongeldige rij: non-terminating error met rijnummer, import gaat verder.
- Dubbel internnummer: waarschuwing, eerste blijft.
```powershell
Import-StudentList -Path ./in/lijst.csv -ColumnMap @{ ClassCode = 'Klas 2026' } -ErrorVariable fouten
```

### Resolve-StudentIdentity
`-Student[] -Database [-Answer @{}] [-AlwaysAsk]`. Zoekt bij elke rij de leerling die al bestaat, en geeft anders een nieuw nummer (hoogste `L`-nummer + 1). Wijzigt niets. `Import-SyncInput` roept dit aan.
- Volgorde: antwoord, eigen nummer, nummer uit een vorige lijst, gebruikersnaam, exacte naam (hoofdletters en spaties tellen niet).
- Meerdere leerlingen met dezelfde naam: de geboortedatum beslist, dan de klas, dan of er maar één overblijft.
- Vraag (`Questions`: `Key`, `Student`, `Candidates`) bij: zelfde naam maar andere geboortedatum of ander lijstnummer, een uitgeschreven naamgenoot, accenten, tikfouten, voornaam en naam omgewisseld, of meerdere mogelijke leerlingen. Wie zelf al in de lijst herkend is, telt niet mee.
- `-Answer`: rijnummer → internnummer of `NIEUW`. `-AlwaysAsk`: een gelijke naam is altijd een vraag (formulier voor één leerling).
- Teruggave: `Students`, `Matches` (herkend zonder nummer: `Name`, `KnownName`, `How`, …), `Questions`, `Errors`, `Warnings`. Dezelfde rij twee keer: met geboortedatum overgeslagen met waarschuwing, zonder een fout.
```powershell
$r = Resolve-StudentIdentity -Student (Import-StudentList ./examples/leerlingen2.csv) -Database $db
$r.Questions | ForEach-Object { "$($_.Key): $($_.Student.LastName)" }
```

### New-AccountProvider
Maakt een provider die het contract implementeert. De vier kernoperaties zijn verplicht; `EnsureClass` is optioneel. Elke scriptblock krijgt `Context` als eerste argument.

| Operatie | Argumenten | Teruggave |
|---|---|---|
| `GetState` | `$Context` | alle accounts die het platform toont: `ExternalId`, `InternalNumber` (leeg als het er niet staat), `Username`, `ClassCode`, `Enabled` |
| `NewAccount` | `$Context, $Student, $Username, $Password, $EffectiveDate, $AccountId` | `Leerlingenbeheer.AccountResult` (`ExternalId`, `Username`, `PasswordSet`), of niets |
| `DisableAccount` | `$Context, $AccountId, $EffectiveDate` | vrij |
| `MoveClass` | `$Context, $AccountId, $ClassCode, $EffectiveDate` | vrij |
| `EnsureClass` (optioneel) | `$Context, $ClassCode` | vrij; idempotent, enkel bij jaarovergang |

**`AccountId`** = het ID van het account op dat platform (`ExternalId`), bewaard per leerling en platform. Leeg bij `NewAccount` = wij kennen er nog geen account. Is de gebruikersnaam dan bezet, dan mag de provider dat account enkel overnemen als ons nummer erop staat (door ons gemaakt, bv. een run die uitviel). Anders: fout, niets wijzigen. Een platform zonder eigen ID geeft geen `ExternalId`; dan telt ons nummer.

**`NewAccount` op een account dat al bestaat** (gevonden op `AccountId`):
- Actief: gebruikersnaam en wachtwoord blijven, enkel klas en klasgroep worden rechtgezet. `PasswordSet = $false`. In de audit staat dan "Bestond al en was actief".
- Uitgeschakeld (heractivatie): gebruikersnaam blijft, nieuw startwachtwoord. `PasswordSet = $true`.
- Mislukt een stap nadat het wachtwoord gezet is: het resultaat in `Exception.Data['Account']` zetten. De kern zet het wachtwoord dan toch op de lijst; een volgende run laat het account ongemoeid.
- `AccountResult` in een eigen provider: `[pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.AccountResult'; ExternalId = ...; Username = ...; PasswordSet = ... }`. Zonder: de geplande naam telt, en het wachtwoord geldt als gezet bij succes.

Kenmerken: `-NoEffectiveDate` (voert alles meteen uit) en `-NoPassword` (krijgt geen wachtwoord en telt niet mee voor het wachtwoordbestand).

Na de contractargumenten volgt `$EffectiveDate` als die in het plan staat (niet bij `GetState`/`EnsureClass`).

### Invoke-ProviderOperation
Voert één operatie uit en geeft altijd een `OperationResult` terug: een fout bij één provider stopt de run niet. Operatie die de provider niet implementeert = `Failed`. Ondersteunt `-WhatIf`/`-Confirm`; `GetState` draait ook bij `-WhatIf` (alleen lezen).
```powershell
Invoke-ProviderOperation -Provider $p -Operation MoveClass -ArgumentList '1001', '2AA' -Target '1001' -WhatIf
```

### Initialize-AccountProvider
`-Config [-ProviderPath]`. Per blok in `Config.Providers` met `Enabled = $true`: `New-<Type>Provider -Settings <blok>`. `Type` is optioneel; standaard de naam van het blok. Eerst ingebouwd, anders de module `<ProviderPath>/<Type>/<Type>.psd1` (standaard `providers/`). De provider krijgt de naam van het blok, zodat hetzelfde type meermaals kan. Uitgeschakeld = overgeslagen en niet geladen (stop-vlag). Ingeschakeld maar niet gevonden = exception.
```powershell
$providers = Initialize-AccountProvider -Config $config
```

### New-SyncPlan
`-Student[] -Database -Provider[] [-Config] [-CompareLive] [-IncludeNoChange] [-Kind Import] [-EffectiveDate] [-Repeater[]] [-Promotion[]] [-InternalNumber[]] [-Full]`. Wijzigt niets. Bron = state-DB. Elke leerling moet een nummer hebben (`Resolve-StudentIdentity`).

| Situatie (per leerling × provider) | Actie |
|---|---|
| in lijst, geen account | `Create` (nieuwe gebruikersnaam) |
| in lijst, account uitgeschakeld | `Create`, reden `Heractivatie` (bestaande gebruikersnaam) |
| in lijst, andere klas | `MoveClass` |
| in lijst, alles gelijk | `NoChange` (enkel met `-IncludeNoChange`) |
| niet in lijst, leerling actief | niets, geteld in `NotListed`; met `-Full` of bij `JaarOvergang`: `Disable` |
| niet in lijst, al uitgeschreven maar account nog actief (eerdere fout) | `Disable` |
| `-Kind JaarOvergang`, per klas in de lijst × provider met `EnsureClass` | `EnsureClass` |

- Eén gebruikersnaam per leerling over alle providers (`Config.Username.Format`/`MaxLength`), uniek t.o.v. state én eerder in hetzelfde plan.
- `Leavers`: wie uitgeschreven wordt, en wie al uitgeschreven is maar nog een actief account heeft.
- `-Kind JaarOvergang` vereist `-EffectiveDate`. Kind en datum staan op het plan; `Invoke-SyncPlan` gebruikt ze, zodat preview en uitvoering gelijk zijn.
- Waarschuwingen:
  - ingangsdatum in de toekomst, enkel als een platform met `NoEffectiveDate` (AD, Graph) meedoet;
  - meer dan 30% van de actieve leerlingen uitgeschreven (vanaf 10 actieve), of meer dan de helft bij minder leerlingen (niet bij doorschuiven via de mapping). Het plan krijgt dan `MassDisable = $true` en `Invoke-SyncPlan` weigert zonder `-AllowMassDisable`;
  - een klas met minstens 2 actieve leerlingen die volledig uitgeschreven wordt, behalve laatstejaars bij `JaarOvergang` (`Graduated`, of `$null` in `ClassProgression`);
  - klassen die niet in `ClassProgression` en niet in de state voorkomen (enkel met een mapping).
- `-Full` (enkel bij `Import`): de lijst bevat alle leerlingen van de school; wie er niet in staat, wordt uitgeschreven. Zonder blijft die zoals hij is.
- `NewNumbers` op het plan: nummers die dit plan uitdeelt. Heeft intussen iemand anders zo'n nummer, dan weigert `Invoke-SyncPlan` (`Refused`).
- `-InternalNumber`: enkel deze leerlingen plannen. Anderen blijven volledig buiten het plan (`Items`, `Students`, `Leavers`, `Promotions`, drift), ook met mislukte of openstaande acties. Wie opgegeven is maar niet in `-Student` staat, wordt uitgeschreven. Niet samen met `-Repeater`; een lege waarde is een exception.
- `-Repeater` (blijvers, enkel bij `JaarOvergang`, anders exception), per internnummer:

  | Blijver | Gevolg | `Status` |
  |---|---|---|
  | in lijst én actief in state | klas en groep uit de state, geen `MoveClass` | `Kept` |
  | niet in lijst, actief in state | toegevoegd aan `Students`: niet uitgeschreven, blijft in huidige klas + waarschuwing | `KeptNotListed` |
  | niet actief in state | gewone verwerking volgens de lijst (of genegeerd als ook niet in lijst) + waarschuwing | `NotInState` |

  `EnsureClass` gebruikt de klassen ná de blijvercorrectie.
- `-Promotion` (enkel bij `JaarOvergang`): resultaat van `Get-PromotedStudent`, komt op het plan als `Promotions`; `-Student` = de `Student` van elke promotie. Waarschuwing met aantal `Pending` per klas.
- `-CompareLive`: `GetState` per provider, verschillen met de state als `Warnings` (+ `Write-Warning`). Fout bij `GetState` = waarschuwing, geen exception.
```powershell
$planArgs = (Import-SyncInput -Config $config -Database $db -InputPath ./in/lijst.csv).PlanArguments   # -Full bij een volledige lijst
$plan = New-SyncPlan -Database $db -Provider $providers -Config $config @planArgs
$plan.Items | Format-Table Provider, Operation, InternalNumber, Username, ClassCode, Reason
```

### Invoke-SyncPlan
`-Plan (pipeline) -Database -Provider[] [-PasswordExportPath] [-ExpectedState] [-Initiator] [-AllowMassDisable] [-WhatIf]`. Run-soort en ingangsdatum komen uit het plan. Geeft de `Run` terug (met audit).
1. `Start-StateRun` (preview bij `-WhatIf`).
2. Leerlingen uit het plan opslaan (`Active`).
3. Items in volgorde `EnsureClass` → `Create` → `MoveClass` → `Disable`; `EnsureClass` krijgt de klascode als target en schrijft geen state; per item `Invoke-ProviderOperation` + auditregel. Bij succes: `Set-StateAccount`, met het ID van het platform. Kennen we dat ID niet (database van vóór versie 5), dan zoekt `Resolve-AccountId` het één keer op via de gebruikersnaam. Fout = waarschuwing, volgende item gaat door. Provider niet meegegeven = `Failed` in audit.
4. `Leavers` → status `Left`; `Promotions` → tabel `promotions` (`Set-StatePromotion`, `AlreadyDone` overgeslagen).
5. `Complete-StateRun` (status uit audit; exception = `Failed`).

- `-WhatIf`: enkel run + `Skipped`-audit, geen provider- of state-wijzigingen.
- `-PasswordExportPath`: één startwachtwoord per leerling (alle providers), als CSV met `Klas;Naam;Voornaam;Internnummer;Gebruikersnaam;Startwachtwoord;Platform`, gesorteerd per klas en naam, voor elk account waarvan het wachtwoord echt gezet is, met de gebruikersnaam op het platform. Eén regel per aanmelding: `Platform` somt de platformen op (`AD, Smartschool`); verschilt de naam per platform, dan staan er twee regels. Tijdens de run wordt het bestand per account bijgewerkt (`Write-PasswordJournal`): vóór de oproep een regel met `(onzeker)`, erna bevestigd of weggehaald. Op het einde gesorteerd en samengevoegd; lukt dat niet, dan blijft de lijst van tijdens de run staan. Kan het bestand niet gemaakt of afgeschermd worden, dan stopt de run vóór het eerste account. Bestaand bestand = exception vóór de run. Zonder pad: geen wachtwoord meegegeven.
- Uitvoeringen nemen een exclusief slot (`<database>.lock`): een tweede, ook uit een ander proces, stopt met een exception vóór er een run geregistreerd is. Previews hebben geen slot nodig.
- `-ExpectedState`: vingerafdruk (`Get-StateFingerprint`) van vóór het plan; verschilt de state, dan exception en geen run. 
- `-AllowMassDisable`: nodig bij `Plan.MassDisable`, niet voor een preview. Zonder: exception en geen run. Deze drie weigeringen hebben `Exception.Data['Refused']`.
- `-Initiator`: wie de run start; komt in `runs.initiator` (`Run.Initiator`). De webinterface geeft de gebruikersnaam mee, het script de gebruiker van het besturingssysteem. Zonder: leeg, de Runs-pagina's tonen "Onbekend".
- `Plan.EffectiveDate`: doorgegeven als laatste argument aan `NewAccount`/`MoveClass`/`DisableAccount` (jaarovergang: 1 september).
```powershell
$plan | Invoke-SyncPlan -Database $db -Provider $providers -WhatIf          # preview
$plan | Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath ./out/wachtwoorden-2026-12-03.csv
```

### New-StudentPlan
`-Database -Provider[] [-Config]` met `-InternalNumber -ClassCode`, `-InternalNumber -Leave` of `-Student`. Plan (`Kind = Manual`) voor precies één leerling via `New-SyncPlan -InternalNumber`.
- `-ClassCode`: klas wijzigen; de groep wordt leeg als de klas wijzigt. De huidige klas opgeven plant enkel wat op de platformen nog openstaat.
- `-Leave`: uitschrijven. Werkt ook voor wie al `Left` is maar nog een actief account heeft.
- `-Student`: toevoegen. Actief nummer = exception. Uitgeschreven leerling = heractivatie met waarschuwing, en een extra waarschuwing als de naam verschilt.
- Wijzigt de state, dan waarschuwt het plan dat de volgende import dat terugdraait zonder aanpassing in WISA.
```powershell
New-StudentPlan -Database $db -Provider $providers -Config $config -InternalNumber 1001 -ClassCode 1AB | Invoke-SyncPlan -Database $db -Provider $providers
```

### New-ClassChoicePlan
`-Database -Provider[] -Config [-Choice[]] [-Repeater[]]` (minstens één van beide). Plan (`Kind = JaarOvergang`) dat enkel de opgegeven beslissingen verwerkt: een klas, of blijven zitten (`-Repeater`). Wie ontbreekt, blijft wachten. Schooljaar en ingangsdatum komen van de wachtende registratie. Een keuze voor wie niet wacht of een ongeldig doel = exception voor het geheel.
```powershell
New-ClassChoicePlan -Database $db -Provider $providers -Config $config -Choice (Import-ClassChoiceList ./in/keuzes.csv)
```

### Get-PendingPromotion
`-Database [-Config]`. Actieve leerlingen die in het laatst geregistreerde schooljaar nog `Pending` zijn, met hun geldige doelen. Wie intussen al in een doelklas zit (import, manuele wijziging), wacht niet meer.

### Import-SyncInput
`-Config -Database [-Kind Import|JaarOvergang] [-InputPath] [-EffectiveDate] [-Repeater[]] [-RepeaterPath] [-ChoicePath] [-Full]`. Leest en controleert alle invoer van een run; gedeeld door `Sync-Students.ps1` en de webinterface. Geeft een `SyncInput`. Maakt of migreert de state-database indien nodig.
- Met `-InputPath`: leerlingenlijst. Zonder (enkel `JaarOvergang`): doorschuiven via `ClassProgression`.
- Ongeldige rijen = exception, met de rijen in `Exception.Data['RowErrors']` (anders zouden die leerlingen stil ontbreken, of met `-Full` uitgeschreven worden). Ook exception bij een lege lijst of een ongeldige combinatie van parameters.
```powershell
$planArgs = (Import-SyncInput -Config $config -Database $db -InputPath ./in/lijst.csv).PlanArguments
$plan = New-SyncPlan -Database $db -Provider $providers -Config $config @planArgs
```

### Get-NextEffectiveDate
`[-Date] [-Database] [-Config]`. Standaard ingangsdatum van een jaarovergang: de eerstvolgende 1 september (vandaag telt mee). Met `-Database`: wachten er nog leerlingen op een klaskeuze, dan 1 september van hun schooljaar.

### Import-RepeaterList
`-Path [-ColumnMap]`. Leest een blijverslijst (CSV, `;` of `,`) en geeft unieke internnummers (strings). Kolom = `ColumnMap.InternalNumber` of de standaardaliassen (`Internnummer`, `Stamboeknummer`, …); andere kolommen worden genegeerd. Geen internnummerkolom = exception.
```powershell
$blijvers = Import-RepeaterList ./in/blijvers.csv -ColumnMap $config.ColumnMap
```

### Export-StateSnapshot
`-Database -Path [-ColumnMap] [-WhatIf]`. Schrijft de actieve leerlingen uit de state als leerlingenlijst (`;`, UTF-8, kolomkoppen = eerste naam per veld uit `ColumnMap` of de standaard). Geeft het `FileInfo` terug. Bestaand bestand = exception.
- Rollback van een jaarovergang = dit bestand als gewone import met `-Full` draaien: klassen terug, uitgeschreven leerlingen geheractiveerd (nieuw startwachtwoord), nieuw aangemaakte accounts uitgeschakeld. Klassen van `EnsureClass` blijven bestaan.
```powershell
Export-StateSnapshot -Database $db -Path ./out/rollback.csv -ColumnMap $config.ColumnMap
```

### Import-ClassChoiceList
`-Path [-ColumnMap]`. Leest een keuzelijst (CSV, `;` of `,`) met internnummer en klas (standaardaliassen of `ColumnMap`), voor klassen met meerdere doelen. In de kolom klas mag ook `BLIJVER`, `ONZEKER` of `UITSCHRIJVEN` (laatstejaars) staan. Klascode genormaliseerd zoals `New-Student`. Lege regels genegeerd; regel met enkel internnummer of enkel klas, ontbrekende kolom of internnummer met twee verschillende klassen = exception.
```powershell
$keuzes = Import-ClassChoiceList ./in/keuzes.csv -ColumnMap $config.ColumnMap
```

### Get-SchoolYear
`-Date` → `yyyy-yyyy`; het schooljaar start op 1 september (`2027-09-01` → `2027-2028`, `2027-08-31` → `2026-2027`).

### Get-PromotedStudent
`-Database -Config -SchoolYear [-Choice[]] [-Repeater[]] [-InternalNumber[]]`. Schuift elke actieve leerling uit de state door volgens `Config.ClassProgression`. Wijzigt niets. Eén `Promotion` per leerling:

| Situatie | `Status` | `Student.ClassCode` |
|---|---|---|
| al verwerkt voor dit schooljaar (niet `Pending`) | `AlreadyDone` | huidige klas |
| blijver (`-Repeater` of keuze `BLIJVER`) | `Repeated` | huidige klas (groep blijft) |
| keuze `ONZEKER`; of zonder keuze: wachtte al, of kwam erbij na de jaarovergang voor dit schooljaar (met waarschuwing) | `Pending` | huidige klas (blijft actief; schuift nooit vanzelf door) |
| één doel | `Promoted` | doel |
| meerdere doelen + geldige keuze (ook bij één doel mag de keuze dat doel zijn) | `Promoted` | keuze |
| meerdere doelen, geen keuze | `Pending` | huidige klas (blijft actief) |
| `$null` (laatste jaar; keuze `UITSCHRIJVEN` mag) | `Graduated` | — (`Student = $null` → uitgeschreven) |

- Schooljaar vóór het laatst geregistreerde = exception. Een later schooljaar vóór 1 juni van het eindjaar van het laatst geregistreerde = waarschuwing met aantallen (opnieuw doorgeschoven, uitgeschreven, nog wachtend).
- Wijzigde de klas van een wachtende intussen: in een doelklas = `AlreadyDone`, in een andere klas = blijft `Pending` tot er een expliciete keuze is.
- Fouten (samen in één exception): klas niet in de mapping (met aantallen), keuze die geen doel is, klas als keuze voor een laatste jaar, `UITSCHRIJVEN` buiten een laatste jaar. Geen `ClassProgression` = exception.
- Waarschuwing en genegeerd: keuze of blijver zonder actieve leerling, keuze voor een blijver of al verwerkte leerling.
- Groep wordt leeg na doorschuiven (mapping is per klas; geen provider gebruikt de groep).

### Invoke-JaarOvergang
`-Database -Provider[] -Config -EffectiveDate [-Choice[]] [-Repeater[]] [-RollbackPath] [-PasswordExportPath] [-WhatIf]`. `Get-PromotedStudent` (schooljaar uit `EffectiveDate`) → `New-SyncPlan -Kind JaarOvergang -Promotion` → `Export-StateSnapshot` → `Invoke-SyncPlan`. Geeft de `Run` terug. `-WhatIf` = preview-run, geen snapshot. Buiten `-WhatIf` is `-RollbackPath` verplicht. Toont het plan niet: daarvoor het script.
```powershell
Invoke-JaarOvergang -Database $db -Provider $providers -Config $config -EffectiveDate 2027-09-01 -Choice $keuzes -WhatIf
Invoke-JaarOvergang -Database $db -Provider $providers -Config $config -EffectiveDate 2027-09-01 -Choice $keuzes -RollbackPath ./out/rollback.csv -PasswordExportPath ./out/pw.csv
```

### Undo-Promotion
`-Database -RunId [-WhatIf] [-Confirm]` (`ConfirmImpact High`). Verwijdert de rijen in `promotions` van die run, zodat die leerlingen bij een volgende jaarovergang opnieuw doorgeschoven worden. Geeft het aantal verwijderde rijen. Zet geen klassen of accounts terug: eerst het rollback-bestand importeren. Onbekende run = waarschuwing, 0.
```powershell
Undo-Promotion -Database $db -RunId 3f2c...
```

### Get-SyncReport
`-Database [-RunId]` (leeg = laatste run, ook via pipeline van een `Run`). Eén `SyncReport` per provider.
```powershell
Get-SyncReport -Database $db | Format-Table Provider, Succeeded, Failed, Skipped
```

## Scripts

### scripts/Install-Leerlingenbeheer.ps1
`[-ConfigPath] [-ShortcutPath] [-Force] [-ExampleClasses] [-WhatIf]`. Gaat na wat ontbreekt (modules, config, OU's, klassen via `EnsureClass`, snelkoppeling), toont dat, vraagt bevestiging en voert uit. Idempotent. Exitcodes: 0 ok of afgebroken, 1 stap mislukt, 2 voorwaarde ontbreekt (PowerShell-versie, AD-module, AD onbereikbaar). Moet ASCII en 5.1-compatibel blijven: start ook in Windows PowerShell om uit te leggen dat PowerShell 7 nodig is (test bewaakt dat).

### scripts/Sync-Students.ps1
`[-InputPath] [-ConfigPath] [-DatabasePath] [-PasswordExportPath] [-LogPath] [-CompareLive] [-Force] [-Full] [-AllowMassDisable] [-JaarOvergang] [-EffectiveDate] [-Repeater[]] [-RepeaterPath] [-ChoicePath] [-RollbackPath] [-WhatIf]`. Volledige flow: config → lijst → providers → plan → (bevestigen) → apply → rapport.
- Standaardpaden: `config/school.psd1`, `data/state.sqlite`, `out/wachtwoorden-<tijd>.csv`, `logs/import-<tijd>.log` of `logs/jaarovergang-<tijd>.log` (transcript).
- `-InputPath` verplicht, behalve bij `-JaarOvergang`: zonder lijst schuift het script door via `ClassProgression` (`Get-PromotedStudent`, schooljaar uit `-EffectiveDate`), met optioneel `-ChoicePath` (`Import-ClassChoiceList`; enkel zonder `-InputPath`). Blijvers gaan dan naar `Get-PromotedStudent`. Toont tellingen per status en de blijvers/openstaande leerlingen; na de run de `Undo-Promotion`-regel voor terugdraaien. Klas zonder mapping = exitcode 2.
- `-JaarOvergang -InputPath`: lijst = klasindeling volgend schooljaar (uitzonderingen, bv. herindeling); plan met `-Kind JaarOvergang`, `-EffectiveDate` standaard volgens `Get-NextEffectiveDate` (wachtenden eerst).
- Blijvers: `-Repeater` en/of `-RepeaterPath` (CSV, `Import-RepeaterList`), samengevoegd; enkel met `-JaarOvergang` (anders exitcode 2). Tabel "Blijvers" vóór de items.
- `-JaarOvergang`, na bevestiging en vóór de apply: `Export-StateSnapshot` naar `-RollbackPath` (standaard `out/rollback-<tijd>.csv`). Niet bij `-WhatIf` of afbreken.
- Toont waarschuwingen, aantallen per provider/operatie en de items. Leeg plan = stoppen.
- `-WhatIf`: preview-run (in audit), geen wijzigingen. Zonder `-Force`: `Doorvoeren? (j/n)`.
- Zonder `-Full` schrijft een import niemand uit; het script toont hoeveel actieve leerlingen niet in de lijst staan. Niet samen met `-JaarOvergang` (exitcode 2).
- Massale uitschrijving (`Plan.MassDisable`): stopt met exitcode 2, ook met `-Force`, tenzij met `-AllowMassDisable`.
- Ongeldige rij in de lijst = stoppen (anders zou die leerling stil ontbreken, of met `-Full` uitgeschreven worden).
- Exitcode: `0` ok/afgebroken/niets te doen, `1` run `PartiallyFailed`/`Failed` of onverwachte fout, `2` config-/invoerfout.
```powershell
./scripts/Sync-Students.ps1 -InputPath ./in/lijst.csv -WhatIf
./scripts/Sync-Students.ps1 -InputPath ./in/lijst.csv           # vraagt bevestiging
./scripts/Sync-Students.ps1 -InputPath ./in/lijst.csv -Force    # geplande taak
./scripts/Sync-Students.ps1 -InputPath ./in/lijst.csv -Full     # volledige lijst: schrijft uit wie ontbreekt
./scripts/Sync-Students.ps1 -JaarOvergang -EffectiveDate 2027-09-01 -ChoicePath ./in/keuzes.csv -WhatIf   # via klasmapping
./scripts/Sync-Students.ps1 -InputPath ./in/klassen-2027.csv -JaarOvergang -EffectiveDate 2027-09-01 -WhatIf
./scripts/Sync-Students.ps1 -InputPath ./in/klassen-2027.csv -JaarOvergang -RepeaterPath ./in/blijvers.csv
./scripts/Sync-Students.ps1 -InputPath ./out/rollback-20270831-090000.csv -Full   # jaarovergang terugdraaien
```

## Webinterface (web/)

`web/server.ps1 [-Port 8090] [-Address 127.0.0.1] [-HostName] [-ConfigPath] [-DatabasePath] [-OutputPath]`: Pode-server, standaard op `127.0.0.1`, enkel transport. `-HostName`: extra toegelaten Host-headers (met of zonder poort); een niet-lokaal `-Address` wordt er vanzelf aan toegevoegd. Een ander adres dan 127.0.0.1 geeft een waarschuwing (geen HTTPS). `WebLogic.psm1` (logica) en `WebPage.psm1` (HTML) kennen geen Pode. Geen JavaScript. Pode-limieten staan in `web/server.psd1`.

Elke aanvraag gaat eerst door één middleware: headers, Host-controle, sessie, toegang (`Get-WebAccess`) en bij een POST het token van de sessie. Rol M = Medewerker en Beheerder, B = enkel Beheerder. Een route die niet in de lijst van `WebLogic.psm1` staat, is enkel voor een Beheerder. Een map `web/public` mag niet bestaan: Pode geeft die bestanden vóór de middleware.

| Route | Doel |
|---|---|
| `GET/POST /login`, `GET /style.css` | zonder login bereikbaar; `terug` = pad na het aanmelden (enkel op deze server) |
| `GET/POST /setup` | zonder login; eerste beheerder maken zolang er geen gebruikers zijn (30 minuten na de start), anders 404. `/login` stuurt hierheen zolang het kan |
| `POST /uitloggen`, `GET/POST /wachtwoord` | elke gebruiker, ook met een tijdelijk wachtwoord (dan is de rest dicht) |
| `GET/POST /gebruikers` | B; `actie` = `toevoegen`, `wijzigen` (naam + rol), `rol`, `activeren`, `deactiveren`, `ontgrendelen`, `wachtwoord`, `verwijderen` |
| `GET /extensies`, `GET /extensies/toevoegen?soort=`, `GET /extensies/bewerken?naam=` | B; platformen, soorten en logboek; formulier uit het manifest |
| `POST /extensies` | B; `actie` = `toevoegen`, `bewaren`, `aan`, `uit`, `testen`, `verwijderen`, `geheim`, `geheim-wissen`; velden `veld:<Naam>` en `veld:<Naam>:<Onderdeel>` |
| `GET /extensies/bestand?naam=` | B; bestand van de extensie downloaden |
| `GET /` | actieve leerlingen per klas, afwijkingen per platform, providers, laatste 5 runs |
| `GET /leerlingen?zoek=&klas=&status=&pagina=` | zoeken en filteren; `status` = `actief` (standaard), `uitgeschreven`, `afwijkend`, `alle`; 100 per pagina |
| `GET /leerling?nummer=` | detail: toestand per platform, laatste fout, formulieren, geschiedenis |
| `POST /leerling` | M; `actie` = `klas`, `uitschrijven` of `keuze` (B) → plan voor die leerling |
| `GET/POST /leerlingen/toevoegen` | één leerling toevoegen of opnieuw inschrijven → plan; lijkt de naam op een bestaande leerling, dan vraagt het formulier het (`InternalNumber` = nummer of `NIEUW`) |
| `POST /jaarovergang/keuzes` | B; beslissingen (`keuze:<internnummer>`: klas, `BLIJVER`, `UITSCHRIJVEN`, of leeg = nog niet beslist) van wachtenden → plan |
| `GET/POST /import` | B; lijst opladen (.csv/.xlsx), `volledig` = `ja` schrijft uit wie ontbreekt (standaard niet) → plan, of vragen bij twijfel |
| `POST /import/vragen` | B; antwoorden (`rij:<rijnummer>` = nummer of `NIEUW`) → plan. Enkel voor wie de lijst oplaadde, tot een uur erna |
| `GET/POST /jaarovergang` | B; ingangsdatum, beslissing per klas (`klas:<klascode>`) en per leerling (`keuze:<internnummer>`), keuze- en blijverslijst (.csv) → plan; wie nog niet beslist is. Voorrang: leerling, lijst, klas |
| `GET /plan/<id>` | plan, voortgang of rapport, naargelang de status. M: enkel eigen plannen voor één leerling, anders 404 (ook bij POST) |
| `POST /plan/<id>` | goedkeuren; uitvoering in een Pode-taak op de achtergrond |
| `GET /runs`, `GET /runs/<run-id>` | laatste 100 runs; rapport, fouten en alle acties |

Een plan staat enkel in het geheugen van de server: `Open` → `Running` → `Done`/`Failed`, of `Open`/`Running` → `Refused` (niets uitgevoerd).

| Functie (WebLogic) | Doel |
|---|---|
| `Initialize-WebContext` | gedeelde toestand: paden, sessies, plannen (alles in het geheugen) |
| `Test-WebHost`, `Test-WebToken` | Host-header = `127.0.0.1`/`localhost` met de juiste poort, of een naam uit `-HostName`; token van de sessie op elke POST |
| `Get-WebSetupState`, `Complete-WebSetup` | `Open` (geen gebruikers, < 30 min na start), `Expired` of `Done`; eerste beheerder maken met eigen wachtwoord en meteen aanmelden (nieuwe sessie) |
| `Get-WebSchoolName` | schoolnaam boven de aanmeldkaart; niets bij een ontbrekende of kapotte config |
| `New-WebSession`, `Get-WebSession`, `Remove-WebSession`, `Get-WebCookie` | sessie met willekeurig ID en token, 30 minuten zonder activiteit; leest de gebruiker bij elke aanvraag opnieuw; vervalt bij deactiveren of een nieuw wachtwoord (`SessionVersion`) |
| `Get-WebAccess` | `Allow`, `Login`, `Password` of `Forbidden` voor een methode en pad |
| `Connect-WebSession`, `Set-WebOwnPassword` | aanmelden en eigen wachtwoord wijzigen; geven een nieuwe sessie |
| `Get-WebReturnUrl`, `ConvertTo-WebSecret` | enkel een eigen pad als doel na aanmelden; formulierveld als `SecureString` |
| `Invoke-WebUserAction` | acties van de pagina Gebruikers |
| `Get-WebExtensionPage`, `ConvertFrom-WebExtensionForm`, `Invoke-WebExtensionAction`, `Get-WebExtensionFile` | gegevens, formulier, acties en download van de pagina Extensies |
| `Test-WebSecure` | mag een geheim over deze verbinding: op de server zelf, of via een proxy met `X-Forwarded-Proto: https` |
| `Get-WebPlan` | plan als deze gebruiker het mag zien en goedkeuren |
| `Save-WebUpload` | type (extensie + inhoud) en grootte (5 MB) controleren, wegschrijven onder een eigen tijdelijke naam |
| `Add-WebStudentPlan` | `Move`, `Leave`, `Add` (`New-StudentPlan`) of `Choice` (`New-ClassChoicePlan`); klas moet in `Get-WebClass` staan |
| `Add-WebPlan` | uploads → `Import-SyncInput` → `New-SyncPlan`; verwijdert de uploads altijd; geeft het plan-ID |
| `Add-WebImport` | lijst → `Add-WebPlan`; bij twijfel blijft de lijst op de server tot alles beantwoord is |
| `Get-WebPlanProblem` | waarom een open plan niet meer mag: andere uitvoering bezig, ouder dan een uur, config of state gewijzigd |
| `Approve-WebPlan` | zet `Open` op `Running` onder een slot; `$true` voor precies één oproep. Schrijft een import iemand uit (`ConfirmLeave`), dan is `-AllowMassDisable` (vinkje op het plan) nodig |
| `Invoke-WebPlan` | rollback-bestand (jaarovergang), dan `Invoke-SyncPlan -ExpectedState`; zet run-ID en bestandspaden op het plan |
| `Get-WebStudentList`, `Get-WebStudent` | lijst (zoeken zonder hoofdletters/accenten) en detail, op basis van `Get-StudentOverview`/`Get-StudentHistory` |
| `Get-WebClass`, `Get-WebStudentName`, `Get-WebConfig` | klassen uit config en state; namen bij internnummers; config met ingeschakelde platformen of foutmelding |
| `Get-WebCurrentRun`, `Get-WebOverview` | voortgang; gegevens voor overzicht en jaarovergang |

### Webgebruikers
Object `WebUser`: `Id`, `Username`, `DisplayName`, `Role` (`Beheerder`/`Medewerker`), `Active`, `MustChangePassword`, `Locked`, `LockedUntil`, `FailedAttempts`, `SessionVersion`, `LastLoginAt`, `CreatedAt`, `HasRuns`. Nooit de hash.

| Functie | Export | Doel |
|---|---|---|
| `Get-WebUser -Database [-Id] [-Username]` | ja | gebruikers, op naam gesorteerd |
| `New-WebUser -Database -Username [-DisplayName] -Role [-Password]` | ja | nieuwe gebruiker; zonder `-Password` een tijdelijk wachtwoord in `TemporaryPassword` (`SecureString`), te wijzigen bij de eerste login |
| `Set-WebUser -Database -Id [-DisplayName] [-Role] [-Active]` | ja | naam, rol of status; leeg `-DisplayName` = gebruikersnaam; gebruikersnaam zelf blijft vast. Weigert als er geen actieve Beheerder zou overblijven (één SQL-statement) |
| `Remove-WebUser -Database -Id` | ja (High) | definitief verwijderen, enkel als niet actief en zonder runs (`HasRuns`, `runs.initiator` zonder hoofdlettergevoeligheid); voorwaarden in het DELETE-statement zelf |
| `Set-WebUserPassword -Database -Id [-Password]` | ja | nieuw (tijdelijk) wachtwoord, heft de blokkering op, beëindigt sessies |
| `Unlock-WebUser -Database -Id` | ja | heft de blokkering op |
| `Confirm-WebUserLogin -Database -Username -Password` | ja | gebruiker of niets, zonder reden; 5 fouten = 15 minuten geblokkeerd. Onbekende gebruiker kost evenveel tijd |
| `ConvertTo-PasswordHash`, `Test-PasswordHash`, `Get-PasswordDigest`, `Assert-WebPassword` | nee | PBKDF2-SHA256, 600.000 iteraties, salt van 16 bytes; formaat `pbkdf2-sha256$<iteraties>$<salt>$<hash>`; minstens 12 tekens |

`scripts/New-WebUser.ps1 [-Username] [-DisplayName] [-Role Beheerder] [-DatabasePath]`: eerste beheerder maken, of een bestaande gebruiker een nieuw wachtwoord geven en ontgrendelen. Vraagt het wachtwoord verborgen. Exitcode 0 of 1.

### Extensies
Instellingen uit de database gaan voor op een blok met dezelfde naam in `school.psd1`. AD, Smartschool en Graph blijven in `school.psd1`; enkel het geheim van Smartschool (`AccessCode`) kan in de database.

Object `Extension`: `Name`, `Type`, `TypeLabel`, `Source` (`Builtin`/`Config`/`Database`), `InConfig`, `Enabled`, `Settings` (zonder geheimen), `Secrets` (`Key`, `Label`, `IsSet`, `UpdatedAt`, `UpdatedBy`, `Fallback`), `File`, `Editable`, `HasHistory`, `Error`.

| Functie | Export | Doel |
|---|---|---|
| `Get-ExtensionType [-ProviderPath]` | ja | soorten in `providers/` met hun beschreven instellingen; leest enkel manifesten, voert niets uit. Fout manifest = `Error`, geen exception |
| `Get-Extension -Database -ConfigPath [-Name]` | ja | alle platformen; nooit een waarde van een geheim |
| `Set-Extension -Database -ConfigPath -Name [-Type] [-Settings] [-Enabled] [-Initiator]` | ja | toevoegen (`-Type`, begint uitgeschakeld) of wijzigen. Controleert tegen het manifest en laat de extensie zelf controleren. Neemt een blok uit `school.psd1` over bij de eerste wijziging. Bestaand bestand omzetten via `Convert-<Type>Data`; mislukt dat, dan wordt niets bewaard |
| `Remove-Extension -Database -ConfigPath -Name` | ja (High) | enkel zonder accounts of historiek, en niet als het blok in `school.psd1` staat |
| `Set-ExtensionSecret -Database -ConfigPath -Name -Key [-Value]` | ja | geheim versleuteld bewaren; zonder `-Value` wissen |
| `Test-Extension -Database -ConfigPath -Name` | ja | `GetState`, ook als het platform uit staat; geeft `AccountCount` |
| `Get-ExtensionLog -Database [-Last 20]` | ja | wie wijzigde wat, zonder waarden |
| `Protect-Secret`, `Unprotect-Secret`, `Get-SecretKey` | nee | AES-256-GCM, gebonden aan platform en veld; formaat `v1$<base64>`. Sleutel: 32 bytes in `<config>.key` (bv. `config/school.key`), gemaakt bij het eerste geheim |
| `Resolve-ExtensionSetting`, `Get-ProviderFactory`, `Get-SecretDefinition`, `Get-StateExtension`, `Save-StateExtension` | nee | controle per veld, `New-<Type>Provider` zoeken, gekende geheimen, lezen en bewaren |

Wijzigen gebeurt onder hetzelfde slot als een uitvoering, en verandert de vingerafdruk van de state: open plannen vervallen.

## State (SQLite)

Schema: `src/Leerlingenbeheer/State/Sql/NNN-*.sql`. Versie in `PRAGMA user_version`. Wijziging = nieuw bestand, nooit een bestaand aanpassen. Tabellen: `students`, `accounts` (PK internnummer+provider, unieke gebruikersnaam per provider), `runs`, `audit` (geen wachtwoorden, enkel internnummer), `promotions` (v2; PK internnummer+schooljaar, status `Pending`/`Promoted`/`Repeated`/`Graduated`, laatste run), `web_users` (v3; gebruikers van de webinterface), `extensions`, `secrets` (versleuteld) en `settings_log` (v4), `accounts.external_id` en `student_ids` (v5; ID's uit andere bronnen per leerling: `Lijst`, later WISA). `runs.initiator` (v3) = wie de run startte.

| Functie | Export | Doel |
|---|---|---|
| `Initialize-StateDatabase -Path` | ja | Maakt map + database, past ontbrekende migraties toe (elk in een transactie). Maakt eerst een kopie `<database>.v<n>.bak` van een bestaande database. Versie 5 geeft elke leerling een eigen nummer; het oude blijft bekend als nummer uit de lijst. Idempotent. Geeft het pad terug. |
| `Get-StateStudent -Database [-InternalNumber] [-Status Active\|Left]` | ja | Student-objecten + `Status`, `UpdatedAt`. |
| `Get-StateAccount -Database [-Provider] [-InternalNumber]` | ja | Account-objecten, zelfde vorm als provider-`GetState`. |
| `Get-StateRun -Database [-RunId] [-Last 20] [-IncludeAudit]` | ja | Runs met tellingen en `Initiator`, nieuwste eerst. |
| `Get-StudentOverview -Database [-Provider[]] [-InternalNumber]` | ja | Leerlingen met account en afwijking per platform. `-Provider` = ingeschakelde platformen; enkel die tellen als afwijking. Niet live. |
| `Get-StudentHistory -Database -InternalNumber [-Last 200]` | ja | Uitgevoerde acties van één leerling uit de audit, nieuwste eerst, zonder previews. |
| `Get-LatestSchoolYear -Database` | nee | Laatste schooljaar in `promotions`. |
| `Get-StateFingerprint -Database` | ja | SHA-256 over state, uitgevoerde runs, extensies en geheimen (versleuteld); verandert bij elke wijziging, niet door previews of webgebruikers. Voor `Invoke-SyncPlan -ExpectedState`. |
| `Lock-StateDatabase -Database` | nee | Exclusief slot op `<database>.lock`; `Dispose()` geeft vrij, het besturingssysteem ook bij een crash. |
| `Get-StatePromotion -Database [-SchoolYear] [-Status] [-RunId]` | ja | Doorschuifregistratie; bv. wie nog op een keuze wacht (`-Status Pending`). |
| `Set-StatePromotion -Database -RunId -Promotion` | nee | Upsert per leerling+schooljaar (pipeline); `AlreadyDone` overgeslagen. |
| `Set-StateStudent -Database -Student [-Status]` | nee | Upsert op internnummer. `-WhatIf` ondersteund. |
| `Set-StateAccount -Database -Provider -InternalNumber -Username -ClassCode -Enabled [-ExternalId]` | nee | Upsert per provider. Faalt bij onbekende leerling of dubbele gebruikersnaam. |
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
| `New-StudentPassword` | `-Length` (standaard 12) → `SecureString` via `RandomNumberGenerator`. Minstens één hoofdletter, kleine letter, cijfer, teken; geen `0 O 1 l I`. Begint met een letter of cijfer (Excel leest `+`/`-` als formule). |
| `Read-CsvFile` | `-Path [-Delimiter]` → rijen. Enige CSV-lezer: UTF-8 (met/zonder BOM), anders Windows-1252 met waarschuwing; `;` of `,` automatisch. |
| `Get-Today` | Vandaag; in tests te mocken. |
| `Get-ClassTarget` | Doelklassen van een klas uit `ClassProgression`. |
| `Get-FieldLabel`, `Get-ManualChangeWarning` | Nederlandse veldnamen; vaste waarschuwing over WISA. |
| `Import-ListFile` | `-Path -Field[] [-ColumnMap]` → `@{ Rows; Columns }`: CSV met `;`/`,`, kolom per veld via aliassen. Gedeeld door blijvers- en keuzelijst. |
| `New-ProtectedFile` | `-Path` → open stream van een nieuw, leeg bestand dat enkel de huidige gebruiker kan lezen (Linux: 600, Windows: eigen ACL zonder overerving). Overschrijft nooit |
| `Write-PasswordJournal` | `-Journal -State Pending/Confirmed/Undo [-Entry]`: wachtwoordbestand tijdens de run, telkens tot op de schijf |
| `ConvertTo-PasswordRow` | regels voor het wachtwoordbestand (`;`). Enige plek waar een wachtwoord platte tekst wordt |
| `Export-StudentPassword` | `-Path -Entry`: vervangt het bestand van tijdens de run door de gesorteerde lijst (UTF-8 met BOM voor Excel) |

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

Mapping: `GetState` → `getAllAccountsExtended`; het ID is de gebruikersnaam. `NewAccount` → `getUserDetails` (bestaat het al?), dan voor een nieuw account `saveUser`, voor een bestaand enkel `savePassword` als er een wachtwoord is, + `saveUserToClass` + `setAccountStatus active` als laatste stap. Een nieuw account krijgt zijn wachtwoord al in `saveUser`. Is het account al actief, dan enkel `saveUserToClass` als de klas verschilt; `DisableAccount` → zie `DisableMethod`; `MoveClass` → `saveUserToClass`. Is niet na te gaan of een account bestaat, dan mislukt de actie zonder iets te wijzigen. `NewAccount` is idempotent; faalt de klastoewijzing, dan herstelt een nieuwe run dat.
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

## Extra providers (providers/Type)

Nieuw platform, zonder de kern te wijzigen:
1. Map `providers/<Type>/` met `<Type>.psd1` en `<Type>.psm1` (letters en cijfers). Neem `CsvExport` als voorbeeld.
2. Exporteer `New-<Type>Provider -Settings <hashtable>`: controleer de instellingen en geef het resultaat van `New-AccountProvider` terug.
3. `NewAccount` moet idempotent zijn (ook heractiveren); een onbekende leerling bij `MoveClass`/`DisableAccount` is een exception.
4. Voeg een regel toe in `tests/Unit/ProviderContract.Tests.ps1`.
5. Beschrijf de instellingen in het manifest (hieronder). De extensie staat dan vanzelf op de pagina Extensies. Zonder beschrijving: blok in `school.psd1`, met `Type` als de naam anders is.
6. Optioneel `Convert-<Type>Data -OldSettings -NewSettings`: bestaande gegevens omzetten als de instellingen wijzigen.

```powershell
PrivateData = @{ Leerlingenbeheer = @{
    Label = 'Refterkassa'; Description = 'Stuurt leerlingen naar de kassa.'
    Settings = @(
        @{ Name = 'Url'; Label = 'Adres'; Required = $true; Help = 'Begint met https://' }
        @{ Name = 'ApiKey'; Label = 'API-sleutel'; Kind = 'Secret'; Required = $true }
    )
} }
```

| `Kind` | Veld | Extra |
|---|---|---|
| `Text` (standaard) | tekst | |
| `File` | bestandsnaam; nieuwe bestanden komen in `out/extensies/` | `Extension` (bv. `.csv`) |
| `Choice` | keuzelijst | `Options = @(@{ Value; Label })` |
| `Boolean` | vinkje | |
| `Map` | groep tekstvelden, bewaard als hashtable | `Fields = @(@{ Name; Default })` |
| `Secret` | geheim; komt als `SecureString` in de settings | |

Elk veld kan ook `Label`, `Required`, `Default`, `Help` en `Group` hebben (opeenvolgende velden met dezelfde `Group` staan samen in een kader). `Fields` kent ook `Label`.

Een provider draait met de rechten van wie de sync start: plaats enkel code die je vertrouwt.

### New-CsvExportProvider
Eén CSV met alle leerlingen, UTF-8 met BOM, gesorteerd per klas en naam.

| Sleutel | Standaard | Betekenis |
|---|---|---|
| `Path` | — (verplicht) | bestand; het ID is ons eigen nummer, want het bestand is van ons; relatief = vanaf de projectmap |
| `Delimiter` | `;` | één teken |
| `Columns` | Nederlandse namen | veld → kolomnaam, voor `InternalNumber`, `Username`, `LastName`, `FirstName`, `ClassCode`, `Status` |

`NewAccount` = rij toevoegen of vervangen (`Actief`); `MoveClass` = klas aanpassen; `DisableAccount` = `Inactief`; `GetState` = bestand lezen. Schrijft via `<Path>.tmp` en vervangt dan. Ontbreken er kolommen of is het geen UTF-8, dan mislukt de operatie en blijft het bestand ongewijzigd.

### New-RestApiProvider
Koppelt met een programma dat een JSON-API heeft, volledig via instellingen (`providers/RestApi`). Zonder wachtwoorden en zonder ingangsdatum.

| Sleutel | Standaard | Betekenis |
|---|---|---|
| `Url` | — (verplicht) | adres zonder `?`; enkel HTTPS, behalve localhost |
| `Auth`, `AuthName`, `Secret` | `Bearer` | `Bearer`, `Header` (naam in `AuthName`, standaard `X-Api-Key`) of `Basic` (`AuthName` = gebruikersnaam) |
| `ListPath`, `ListField` | `/users`, leeg | GET van alle leerlingen; veld met de lijst (leeg = het antwoord zelf) |
| `NextField` of `PageParameter` | leeg | adres van de volgende pagina in het antwoord, of paginanummer tot een lege pagina. Een `Link`-header (`rel="next"`) wordt vanzelf gevolgd |
| `CreateMethod`, `CreatePath` | `POST`, `/users` | aanmaken; `{internnummer}` mag in het pad |
| `UpdateMethod`, `UpdatePath` | `PATCH`, `/users/{id}` | klas wijzigen, uitschakelen, heractiveren. `PUT` stuurt het hele record mee, ook velden die wij niet beheren |
| `DisablePath` | leeg | aparte POST om uit te schakelen, bv. `/users/{id}/deactivate` |
| `Fields` | `id`, `external_id`, `username`, `first_name`, `last_name`, `class`, `active` | veldnamen; punt = niveau dieper; `-` = niet gekend (enkel `InternalNumber`, `Username`, `FirstName`, `LastName`; nummer en gebruikersnaam niet allebei) |
| `ActiveValue`, `InactiveValue` | `true`, `false` | statuswaarden; `true`/`false` als boolean, de rest als tekst |

- Koppeling op het ID van het programma (veld `Id`). De lijst wordt één keer per uitvoering gelezen. Ons nummer gaat enkel mee als het programma er een veld voor heeft. Accounts van anderen (bv. leerkrachten) blijven ongemoeid: is een gebruikersnaam bezet, dan is dat een fout.
- Liever stoppen dan dubbel aanmaken: fout bij een onvolledige lijst (`total` groter dan gelezen), pagina's in een lus, een ontbrekend veld voor het ID of een dubbel ID. Een nieuw account wordt nagekeken in het antwoord, of anders in de lijst.
- 429 (te veel aanvragen) wordt tot 3 keer herhaald, met `Retry-After`. Redirects worden niet gevolgd. Het geheim wordt uit foutmeldingen gehaald.
- Niet mogelijk: OAuth-aanmelding, meerdere aanroepen per leerling, een klas als intern nummer van het programma, verwijderen (`DELETE`). Daarvoor: een eigen module.

## AD (Providers/AD)

### New-ADProvider
`-Settings` = providerblok uit de config. Faalt meteen zonder `StudentsOU`, `DisabledOU`, `UpnSuffix` of zonder ActiveDirectory-module (RSAT).

| Sleutel | Standaard | Betekenis |
|---|---|---|
| `StudentsOU` | — (verplicht) | DN; per klas een OU er direct onder (`OU=1AA,<StudentsOU>`) |
| `DisabledOU` | — (verplicht) | DN waar uitgeschreven accounts naartoe gaan |
| `UpnSuffix` | — (verplicht) | UPN = `<gebruikersnaam>@<UpnSuffix>` |
| `Server` | — | DC, doorgegeven aan elke AD-cmdlet |
| `ClassGroupFormat` | — | bv. `LL-{0}`: klasgroep per klas. Leeg = enkel OU |
| `ForcePasswordChange` | `$true` | `ChangePasswordAtLogon` bij aanmaken/heractiveren |

Koppeling via `ObjectGUID`. Wat wij maken, krijgt ook ons nummer in `employeeID`: enkel een label, nodig om een run af te maken die uitviel. Klas-OU moet bestaan; enkel `EnsureClass` (jaarovergang) maakt ze aan. DN's in de config exact zoals in AD.

| Operatie | AD |
|---|---|
| `GetState` | alle gebruikers onder `StudentsOU` en `DisabledOU`; klas = OU direct onder `StudentsOU`, anders leeg |
| `NewAccount` | nieuw → `New-ADUser` (Name = gebruikersnaam, actief enkel met wachtwoord). Bestaat al → klasgroep, verplaatsen, en enkel als het uitgeschakeld was: nieuw wachtwoord en enable |
| `DisableAccount` | disable, uit klasgroep, naar `DisabledOU`. Account bestaat niet meer = fout |
| `MoveClass` | klasgroep wisselen, dan naar klas-OU. In die volgorde: mislukt de groep, dan herhaalt een volgende run alles |
| `EnsureClass` | klas-OU onder `StudentsOU` aanmaken als ze ontbreekt; met `ClassGroupFormat` ook de klasgroep (Global, Security) in die OU. Geeft de OU-DN |

`EffectiveDate` wordt genegeerd (AD kent geen ingangsdatum).

| Functie | Doel |
|---|---|
| `Find-ADStudentUser` | account op `-AccountId` (GUID) of `-Username`; `-Required` = fout als het ontbreekt |
| `Resolve-ADClassOU` | DN van de klas-OU, fout als die niet bestaat |
| `Get-ADStudentClass` | klascode uit DN, of `$null` |
| `Get-ADParentPath` | DN van de container |
| `Set-ADStudentClassGroup` | klasgroep oud → nieuw (enkel met `ClassGroupFormat`) |

Lab-test: `tests/Integration/ADProvider.Tests.ps1`, overgeslagen zonder AD-module of `$env:LB_AD_STUDENTSOU` (+ `LB_AD_DISABLEDOU`, `LB_AD_UPNSUFFIX`; OU's `1AA` en `2AA` moeten bestaan).

## Graph / M365 (Providers/Graph)

### New-GraphProvider
`-Settings` = providerblok uit de config. Gewone REST-aanroepen (`Invoke-RestMethod`), geen Microsoft.Graph-SDK. Aanmelden met client credentials en een **certificaat** (JWT client assertion), geen client secret. Faalt meteen zonder `TenantId`, `ClientId`, `UpnSuffix` of certificaatinstelling; het certificaat zelf wordt pas bij de eerste aanroep geladen.

| Sleutel | Omgevingsvariabele | Standaard | Betekenis |
|---|---|---|---|
| `TenantId` | `LB_GRAPH_TENANTID` | — (verplicht) | Entra-tenant |
| `ClientId` | `LB_GRAPH_CLIENTID` | — (verplicht) | app-registratie |
| `CertificatePath` | `LB_GRAPH_CERTPATH` | — | pfx buiten de repo; wachtwoord enkel via `LB_GRAPH_CERTPASSWORD` |
| `CertificateThumbprint` | `LB_GRAPH_CERTTHUMBPRINT` | — | alternatief: certificaat uit de store (`My`, CurrentUser, dan LocalMachine) |
| `UpnSuffix` | `LB_GRAPH_UPNSUFFIX` | — (verplicht) | UPN = `<gebruikersnaam>@<UpnSuffix>` (geverifieerd domein) |
| `UsageLocation` | — | `BE` | nodig voor licenties |
| `EmployeeType` | — | `Leerling` | afbakening: `GetState` ziet enkel accounts met dit `employeeType` |
| `ClassGroupFormat` | — | — | bv. `LL-{0}`: beveiligingsgroep per klas. Leeg = enkel `department` |
| `ForcePasswordChange` | — | `$true` | `forceChangePasswordNextSignIn` |
| `RevokeSessions` | — | `$true` | `revokeSignInSessions` bij uitschrijven |
| `MaxRetries` | — | `3` | nieuwe pogingen bij 429/503/504 |
| `GraphUrl`, `AuthorityUrl` | — | publieke cloud | andere cloud of testserver |

App-rechten (application, admin consent): `User.ReadWrite.All`; `User-PasswordProfile.ReadWrite.All` om bij heractivatie een wachtwoord te zetten; `Group.ReadWrite.All` met `ClassGroupFormat`.

| Operatie | Graph |
|---|---|
| `GetState` | `GET /users?$filter=employeeType eq '<EmployeeType>'` (paging); klas = `department`, gebruikersnaam = UPN vóór `@`. Koppeling = object-ID |
| `NewAccount` | nieuw → controle UPN vrij, `POST /users` (`employeeId`, `employeeType`, `department`, `usageLocation`, `passwordProfile`), klasgroep. Zonder startwachtwoord: onbekend random wachtwoord en `accountEnabled = false` (zoals AD). Bestaat al (op object-ID) → klasgroep, dan `PATCH` klas, en enkel als het uitgeschakeld was: enable en nieuw wachtwoord. UPN van iemand anders = fout |
| `DisableAccount` | `accountEnabled = false`, sessies intrekken, uit klasgroep. `department` blijft (laatste klas). Account bestaat niet meer = fout |
| `MoveClass` | klasgroep wisselen, dan `PATCH department`. Klasgroep ontbreekt = fout |
| `EnsureClass` | enkel met `ClassGroupFormat`: beveiligingsgroep aanmaken als ze ontbreekt. Geeft groeps-id |

`EffectiveDate` wordt genegeerd. Licenties worden niet toegewezen: gebruik groepsgebaseerde licenties in Entra.

| Functie | Doel |
|---|---|
| `Invoke-GraphRequest` | enige HTTP-laag: `-All` volgt `@odata.nextLink`; 429/503/504 → wacht `Retry-After` (anders 2^n s); 401 → token één keer vernieuwen. Fout = exception met `Data['StatusCode']` en Graph-foutcode; query en body worden nooit gelogd |
| `Get-GraphAccessToken` | token via client assertion; cache in `$Context.Token` tot 5 min voor verloop; `-Refresh` |
| `New-GraphClientAssertion` | JWT (RS256, `x5t`), 10 min geldig |
| `Get-GraphCertificate` | certificaat met private key uit pfx of store |
| `Find-GraphStudentUser` | account op `-AccountId` (object-ID) of `-UserPrincipalName`; `-Required` |
| `Get-GraphGroupId` | groep op `displayName`, of `$null` |
| `Set-GraphStudentClassGroup` | klasgroep oud → nieuw; al lid / geen lid meer = ok; 404 op nieuw account → tot 3 keer opnieuw (replicatie) |

Lab-test: `tests/Integration/GraphProvider.Tests.ps1`, overgeslagen zonder `$env:LB_GRAPH_TENANTID`. Maakt/verwijdert een fictieve leerling `990001` en groepen `LB-Test-1AA`/`2AA`.

## Testhulp

`tests/Unit/Fakes/New-FakeProvider.ps1`: in-memory provider. `-FailOn NewAccount,...` laat operaties falen. Aanroepen staan in `$p.Context.Calls`.

`tests/Unit/Fakes/New-FakeGraph.ps1`: in-memory Graph (users, groepen, `$ref`-lidmaatschap) achter een mock van `Invoke-GraphRequest`. Geeft kopieën terug zoals echte JSON. Aanroepen in `$g.Calls`.

Smartschool-testapp (`mock/smartschool/`): storingen via `POST /_mock/fault`; gebruik in README, endpoints in `smartschool-api.md`.

Webinterface: `tests/Unit/WebInterface.Tests.ps1` (logica en pagina's met fake provider), `tests/Integration/WebInterface.Tests.ps1` (echte server op poort 18091 tegen de testapp).

`tests/Unit/Help.Tests.ps1`: per geëxporteerde functie synopsis, beschrijving per parameter (ook inline `#`-commentaar in `param()` telt) en een voorbeeld; `about_Leerlingenbeheer` vindbaar.

`tests/Unit/ADProvider.Tests.ps1`: stubs voor de AD-cmdlets (globale functies, enkel als de module ontbreekt) zodat Pester ze kan mocken.

`tests/Unit/StudentIdentity.Tests.ps1`: leerlingen herkennen, `-Full`, vragen en het ID per platform (`Resolve-AccountId`).
