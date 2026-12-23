# Smartschool-webservice (V3, SOAP)

Bron: documentatie van de ICT-coördinator. Alle methodes krijgen eerst `accesscode`. `?` = optioneel.
`userIdentifier` = gebruikersnaam of internnummer. Wij gebruiken de **gebruikersnaam** (bewaard als ID van het platform). Het internnummer krijgt enkel een account dat wij zelf maken; bestaande accounts krijgen nooit een `saveUser`.

## Gebruikt door de provider (scope van de mock)

| Interface | Smartschool-methode | Opmerking |
|---|---|---|
| `Get-State` | `getAllAccountsExtended(code, recursive)` | per klas of root, recursive=1 |
| | `getAllGroupsAndClasses()` | klassen/groepen bestaan? |
| | `getUserDetails(userIdentifier)` | bestaat de leerling al? Vóór elke `New-Account` |
| `New-Account` | `saveUser(internnumber, username, passwd1..3, name, surname, …, basisrol, untis)` | basisrol voor leerling: te verifiëren |
| | `saveUserToClass(userIdentifier, class, officialDate?)` | officiële klas |
| | `savePassword(userIdentifier, password, accountType, changePasswordAtNextLogin)` | `PasswordMode` (extra 8) |
| | `setAccountStatus(userIdentifier, 'active')` | laatste stap, nodig bij heractivatie |
| `Disable-Account` | `unregisterStudent(userIdentifier, officialDate?)` | uitschrijven, niet verwijderen |
| | `setAccountStatus(userIdentifier, accountStatus)` | stopzetten zonder uitschrijving |
| `Move-Class` | `saveUserToClass(userIdentifier, class, officialDate)` | jaarovergang: officialDate = 1 sept |
| Jaarovergang | `saveClass(...)`, `saveSchoolyearDataOfClass(...)` | nieuwe klassen/schooljaar |
| Fouten | `returnJsonErrorCodes()` | `mixed` return = data of foutcode |

Niet gebruiken: `delUser` (definitief verwijderen).

## Mock (`mock/smartschool/`)

Pode-server, SOAP op `POST /Webservices/V3`, poort 8080. Zonder Pode, los getest: `MockHandlers.psm1` (methodes), `MockStore.psm1` (SQLite, logboek, storingen), `MockPage.psm1` (webpagina). `server.ps1` is enkel transport.
Extra endpoints: `GET /` (webpagina), `GET /_mock/health`, `POST /_mock/reset` (terug naar `seed.json`), `GET /_mock/state`, `POST /_mock/fault` (storing: `mode`, `method?`, `errorCode?`, `delaySeconds?`).
Het logboek bewaart enkel methode, doel en resultaat, nooit parameters.
Accesscode = `$env:SMARTSCHOOL_ACCESSCODE`. Onbekende methode → SOAP-fault. Wachtwoorden worden nooit bewaard (enkel `HasPassword`, `MustChangePassword`).

**Aannames, te verifiëren tegen de echte API:**

| Onderwerp | Mock | Te checken |
|---|---|---|
| Foutcodes | `errorcodes.json`: 3 accesscode, 6 gebruiker, 7 klas, 9 gebruikersnaam bezet, 10 verplicht veld, 11 wachtwoordbeleid, 12 status | echte nummers via `returnJsonErrorCodes` |
| Succes | `'0'` | idem voor alle schrijfmethodes? |
| `getAllAccountsExtended` | JSON-array: `internnummer, gebruikersnaam, voornaam, naam, basisrol, status, klas` | formaat (JSON/base64-XML?) en veldnamen |
| `getAllGroupsAndClasses` | JSON-array: `code, name, desc, type (K/G), parent` | formaat |
| `saveUser` met `passwd1` | zet het wachtwoord van de hoofdaccount | idem? |
| `saveUser` | `name` = voornaam, `surname` = familienaam; verplicht: internnumber, username, name, surname, basisrol | betekenis + waarde basisrol leerling |
| `getUserDetails` | JSON met `internnummer, gebruikersnaam, status, klas`; onbekend = foutcode met omschrijving "niet gevonden" | formaat, veldnamen en omschrijving. Wijkt het af, dan mislukt elke `New-Account` met een melding (bewust: anders worden accounts overschreven) |
| `saveUserToClass` | enkel klassen (type K), niet groepen | gedrag bij groep |
| `setAccountStatus` | `active/inactive/administrative` (+ NL-varianten) | toegelaten waarden |
| `unregisterStudent` | status `unregistered`, klas blijft | effect op klas en account |
| Heractiveren | `saveUser`/`saveUserToClass` laten de status ongemoeid: de provider roept daarom `setAccountStatus active` op, ook na `unregisterStudent` | volstaat dat bij de echte API om een uitgeschreven leerling opnieuw in te schrijven? |
| Bestaand account | geen `saveUser`, enkel klas, status en wachtwoord | volstaat dat voor een leerling die terugkomt? |
| Wachtwoordbeleid | min. 8 tekens | echt beleid |

## Volledige lijst (signatuur zonder accesscode)

**Gebruikers:** saveUser · getUserDetails(id) · getUserDetailsByNumber(number) · getUserDetailsByUsername(username) · getUserDetailsByScannableCode(code) · delUser(id, officialDate?) · unregisterStudent(id, officialDate?) · setAccountStatus(id, status) · changeUsername(internNumber, newUsername) · changeInternNumber(username, newInternNumber) · replaceInum(oldInum, newInum) · saveUserParameter(id, paramName, paramValue) · getStudentCareer(id) · getUserOfficialClass(id, date) · getAccountPhoto(id) · setAccountPhoto(id, photo) · saveSignature(id, accountType, signature) · removeCoAccount(id, accountType)

**Wachtwoorden:** savePassword(id, password, accountType, changeAtNextLogin) · changePasswordAtNextLogin(id, accountType) · forcePasswordReset(id, accountType)

**Klassen/groepen:** getAllGroupsAndClasses() · getAllAccounts(code, recursive) · getAllAccountsExtended(code, recursive) · getClassList() · getClassListJson() · getClassTeachers(getAllOwners) · saveClass(name, desc, code, parent, untis, instituteNumber?, adminNumber?, schoolYearDate?) · saveGroup(name, desc, code, parent, untis) · saveClassList(serializedList) · saveClassListJson(jsonList) · delClass(code) · clearGroup(group, officialDate?) · changeGroupOwners(code, userlist) · saveUserToClass(id, class, officialDate?) · saveUserToClasses(id, csvList) · saveUserToClassesAndGroups(id, csvList, keepOld) · removeUserFromGroup(id, class, officialDate?) · getSchoolyearDataOfClass(classCode) · saveSchoolyearDataOfClass(classCode, date, instituteNumber, adminGroupNumber, residence, domain, principal)

**Vakken:** addCourse(name, desc, visibility?) · addCourseStudents(name, desc, groupIds) · addCourseTeacher(name, desc, internnummer, userlist) · getCourses() · getSkoreClassTeacherCourseRelation() · startSkoreSync()

**Overig:** getAbsents(id, schoolYear) · getAbsentsWithAlias(id, schoolYear) · getAbsentsByDate(date) · getAbsentsWithAliasByDate(date) · getAbsentsWithInternalNumberByDate(date) · getAbsentsWithUsernameByDate(date) · getAbsentsByDateAndGroup(date, code) · addHelpdeskTicket(title, desc, priority, miniDbItem, userId) · getHelpdeskMiniDbItems() · sendMsg(id, title, body, sender, attachments?, coaccount?, copyToLVS?) · getReferenceField() · checkStatus(serviceId) · returnCsvErrorCodes() · returnJsonErrorCodes()
