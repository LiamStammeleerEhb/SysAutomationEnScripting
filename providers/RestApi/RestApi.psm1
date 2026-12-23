Set-StrictMode -Version Latest

$script:DefaultFields = @{
    Id = 'id'; InternalNumber = 'external_id'; Username = 'username'; FirstName = 'first_name'; LastName = 'last_name'; ClassCode = 'class'; Status = 'active'
}
$script:MaxPages = 1000

function Send-RestRequest {
    # Enige plek met netwerkverkeer (unit-tests vervangen deze functie). Geen redirects: de sleutel mag niet naar een andere server.
    param([hashtable]$Request)

    $ProgressPreference = 'SilentlyContinue'
    $response = Invoke-WebRequest @Request -MaximumRedirection 0 -SkipHttpErrorCheck -TimeoutSec 30 -ErrorAction SilentlyContinue -ErrorVariable failure
    if (-not $response) { throw $(if ($failure) { $failure[0].Exception.Message } else { 'geen antwoord' }) }
    @{
        StatusCode = [int]$response.StatusCode
        Text       = [Text.Encoding]::UTF8.GetString($response.RawContentStream.ToArray())
        Link       = "$($response.Headers['Link'])"
        RetryAfter = "$($response.Headers['Retry-After'])"
    }
}

function Get-RestField {
    # Waarde op een pad met punten; $null als een deel ontbreekt.
    param([AllowNull()] $Record, [string]$Path)

    $value = $Record
    foreach ($part in $Path.Split('.')) {
        if ($value -isnot [Collections.IDictionary] -or -not $value.Contains($part)) { return $null }
        $value = $value[$part]
    }
    , $value
}

function Edit-RestField {
    param([Collections.IDictionary]$Record, [string]$Path, $Value)

    $parts = $Path.Split('.')
    $target = $Record
    foreach ($part in $parts | Select-Object -SkipLast 1) {
        if (-not $target.Contains($part) -or $target[$part] -isnot [Collections.IDictionary]) { $target[$part] = [ordered]@{} }
        $target = $target[$part]
    }
    $target[$parts[-1]] = $Value
}

function Invoke-RestCall {
    # Eén aanroep; geeft @{ Data; Link } terug. Een foutstatus wordt een exception, nooit met het geheim erin.
    param([hashtable]$Context, [string]$Method, [uri]$Uri, [AllowNull()] $Body)

    $secret = [Net.NetworkCredential]::new('', $Context.Secret).Password
    $headers = @{ Accept = 'application/json' }
    switch ($Context.Auth) {
        'Bearer' { $headers.Authorization = "Bearer $secret" }
        'Header' { $headers[$Context.AuthName] = $secret }
        'Basic' { $headers.Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($Context.AuthName):$secret")) }
    }
    $request = @{ Method = $Method; Uri = $Uri; Headers = $headers }
    if ($null -ne $Body) {
        $request.Body = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $Body -Depth 20 -Compress))
        $request.ContentType = 'application/json; charset=utf-8'
    }
    $what = "$Method $($Uri.AbsolutePath)"
    $clean = { param($Text) if ($secret) { "$Text".Replace($secret, '***') } else { "$Text" } }

    foreach ($try in 1..4) {
        try { $response = Send-RestRequest $request }
        catch { throw "${what}: verbinding mislukt ($(& $clean $_.Exception.Message))." }
        # 429 = te veel aanvragen: niet uitgevoerd, dus veilig om te herhalen.
        if ($response.StatusCode -ne 429 -or $try -eq 4) { break }
        $wait = 0
        if (-not [int]::TryParse($response.RetryAfter, [ref]$wait)) { $wait = 2 * $try }
        Start-Sleep -Seconds ([math]::Clamp($wait, 1, 30))
    }

    $data = $null
    $isJson = $true
    if ($response.Text.Trim()) {
        try { $data = ConvertFrom-Json $response.Text -AsHashtable -NoEnumerate -Depth 50 } catch { $isJson = $false }
    }
    $code = $response.StatusCode
    if ($code -ge 300) {
        $reason = foreach ($field in 'message', 'error.message', 'error', 'detail', 'title') {
            $value = Get-RestField $data $field
            if ($value -is [string] -and $value.Trim()) { $value; break }
        }
        $hint = switch ($code) {
            { $_ -in 401, 403 } { ' Klopt de manier van aanmelden, en het geheim?' }
            404 { ' Klopt het pad?' }
            { $_ -lt 400 } { ' De API verwijst door; vul het eindadres in.' }
        }
        $text = if ($reason) { $reason = (& $clean $reason) -replace '\s+', ' '; ": $($reason.Substring(0, [math]::Min(200, $reason.Length)))" }
        throw "${what}: fout $code$text.$hint"
    }
    if (-not $isJson) { throw "${what}: het antwoord is geen JSON. Klopt het adres?" }
    @{ Data = $data; Link = $response.Link }
}

function Get-RestUri {
    param([hashtable]$Context, [string]$Path, [string]$Id, [string]$InternalNumber)

    if ($Path.Contains('{id}') -and -not $Id) { throw "Het veld '$($Context.Fields.Id)' (nummer in het programma) ontbreekt bij leerling '$InternalNumber'." }
    [uri]($Context.Url + $Path.Replace('{id}', [uri]::EscapeDataString($Id)).Replace('{internnummer}', [uri]::EscapeDataString($InternalNumber)))
}

function Read-RestRecord {
    # Alle records, over alle pagina's. Onvolledig lezen = dubbele accounts, dus bij twijfel een fout.
    param([hashtable]$Context)

    $records = [Collections.Generic.List[object]]::new()
    $first = Get-RestUri $Context $Context.ListPath
    $separator = if ($first.Query) { '&' } else { '?' }
    $uri = if ($Context.PageParameter) { [uri]"$first$separator$($Context.PageParameter)=1" } else { $first }
    $seen = [Collections.Generic.HashSet[string]]::new()
    $previous = $null
    $total = $null
    for ($page = 1; $uri; $page++) {
        if ($page -gt $script:MaxPages -or -not $seen.Add("$uri")) { throw "GET $($first.AbsolutePath): de pagina's blijven zich herhalen. Controleer de instellingen voor pagina's." }
        $answer = Invoke-RestCall $Context 'GET' $uri
        $list = if ($Context.ListField) { Get-RestField $answer.Data $Context.ListField } else { , $answer.Data }
        if ($list -isnot [Collections.IList]) {
            $names = if ($answer.Data -is [Collections.IDictionary]) { " Velden in het antwoord: $(@($answer.Data.Keys | Select-Object -First 10) -join ', ')." }
            throw "GET $($first.AbsolutePath): geen lijst gevonden$(if ($Context.ListField) { " in '$($Context.ListField)'" }). Controleer 'Veld met de lijst'.$names"
        }
        foreach ($record in $list) { $records.Add($record) }
        foreach ($name in 'total', 'total_count', 'meta.total') {
            $value = Get-RestField $answer.Data $name
            if ($value -is [long] -or $value -is [int]) { $total = $value; break }
        }

        $next = if ($Context.NextField) { Get-RestField $answer.Data $Context.NextField }
        elseif ($answer.Link -match '<([^>]+)>\s*;[^,]*\brel="?next\b') { $Matches[1] }
        if ($Context.PageParameter) {
            $text = ConvertTo-Json $list -Depth 20 -Compress
            if ($list.Count -and $text -eq $previous) { throw "GET $($first.AbsolutePath): de API negeert '$($Context.PageParameter)'. Controleer 'Parameter voor het paginanummer'." }
            $previous = $text
            $uri = if ($list.Count) { [uri]"$first$separator$($Context.PageParameter)=$($page + 1)" }
        }
        elseif ($next) {
            $uri = [uri]::new($uri, "$next")
            if ($uri.GetLeftPart('Authority') -ne $first.GetLeftPart('Authority')) { throw "GET $($first.AbsolutePath): de volgende pagina staat op een andere server; niet gevolgd." }
        }
        else { $uri = $null }
    }
    if ($null -ne $total -and $total -gt $records.Count) {
        throw "GET $($first.AbsolutePath): $($records.Count) van $total records gelezen. Vul in hoe de API haar pagina's aangeeft."
    }

    $field = $Context.Fields.InternalNumber
    if ($field -eq '-') { return , $records }
    $leaf = $field.Split('.')[-1]
    $parent = $field.Substring(0, [math]::Max(0, $field.Length - $leaf.Length - 1))
    $hasField = $records | Where-Object {
        $owner = if ($parent) { Get-RestField $_ $parent } else { $_ }
        $owner -is [Collections.IDictionary] -and $owner.Contains($leaf)
    } | Select-Object -First 1
    # Meestal een tikfout in de veldnaam: ons nummer zou dan stil verloren gaan.
    if ($records.Count -and -not $hasField) { throw "Geen enkel record heeft het veld '$field'. Controleer de veldnaam voor het internnummer, of zet een - als het programma dat nummer niet kan bewaren." }
    , $records
}

function Get-RestNumber {
    # Ons nummer in een record, als het programma er een veld voor heeft.
    param([hashtable]$Context, $Record)
    if ($Context.Fields.InternalNumber -ne '-') { "$(Get-RestField $Record $Context.Fields.InternalNumber)".Trim() } else { '' }
}

function Get-RestKey {
    # ID van een record: het nummer in het programma zelf. Heeft het programma er geen, dan ons nummer.
    param([hashtable]$Context, $Record)
    $id = "$(Get-RestField $Record $Context.Fields.Id)".Trim()
    if ($id) { $id } else { Get-RestNumber $Context $Record }
}

function Get-RestIndex {
    # ID -> record. Eén keer gelezen per provider, daarna bijgehouden; na een fout opnieuw.
    param([hashtable]$Context, [switch]$Refresh)

    if ($Refresh -or $null -eq $Context.Index) {
        $Context.Index = $null
        $index = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
        $records = Read-RestRecord $Context
        foreach ($record in $records) {
            $key = Get-RestKey $Context $record
            if (-not $key) { continue }   # zonder ID niet aan te spreken
            if (-not $index.TryAdd($key, $record)) { throw "Nummer '$key' komt meer dan één keer voor in het programma. Los dat daar eerst op." }
        }
        if ($records.Count -and -not $index.Count) { throw "Geen enkel record heeft het veld '$($Context.Fields.Id)'. Controleer de veldnaam voor het nummer in het programma." }
        $Context.Index = $index
    }
    , $Context.Index
}

function Find-RestOwnRecord {
    # Zoekt een account dat we zelf maakten maar nog niet kennen (bv. een run die uitviel). Een bezette naam of nummer = fout, nooit overnemen.
    param([hashtable]$Context, $Student, [string]$Username)

    $field = $Context.Fields
    foreach ($entry in (Get-RestIndex $Context).GetEnumerator()) {
        $record = $entry.Value
        $sameNumber = (Get-RestNumber $Context $record) -eq "$($Student.InternalNumber)"
        if ($field.Username -ne '-') { $sameName = "$(Get-RestField $record $field.Username)" -eq $Username }
        else {
            if (-not $sameNumber) { continue }
            $sameName = $true
            foreach ($part in 'FirstName', 'LastName') { if ($field[$part] -ne '-' -and "$(Get-RestField $record $field[$part])" -ne $Student.$part) { $sameName = $false } }
        }
        if ($sameNumber -and $sameName) { return $entry.Key }
        if ($sameName) { throw "Gebruikersnaam '$Username' bestaat al in het programma en is niet gekoppeld aan deze leerling. Er is niets gewijzigd." }
        if ($sameNumber) { throw "Internnummer '$($Student.InternalNumber)' staat in het programma al bij iemand anders. Er is niets gewijzigd." }
    }
}

function ConvertTo-RestStatus {
    param([string]$Text)
    if ($Text -in 'true', 'false') { $Text -eq 'true' } else { $Text }
}

function Edit-RestAccount {
    param([hashtable]$Context, [string]$AccountId, [hashtable]$Change, [switch]$Disable)

    $record = $null
    if (-not (Get-RestIndex $Context).TryGetValue($AccountId, [ref]$record)) { throw "Het account met nummer '$AccountId' bestaat niet in het programma." }
    $apart = $Disable -and $Context.DisablePath
    $path = if ($apart) { $Context.DisablePath } else { $Context.UpdatePath }
    $method = if ($apart) { 'POST' } else { $Context.UpdateMethod }
    $uri = Get-RestUri $Context $path "$(Get-RestField $record $Context.Fields.Id)" (Get-RestNumber $Context $record)

    $updated = ConvertFrom-Json (ConvertTo-Json $record -Depth 20) -AsHashtable -Depth 50
    $body = [ordered]@{}
    foreach ($field in $Change.Keys) {
        if ($Context.Fields[$field] -eq '-') { continue }
        Edit-RestField $body $Context.Fields[$field] $Change[$field]
        Edit-RestField $updated $Context.Fields[$field] $Change[$field]
    }
    # PUT vervangt het hele record: alles meesturen, ook wat wij niet beheren.
    if ($method -eq 'PUT') { $body = $updated }
    try { Invoke-RestCall $Context $method $uri $(if (-not $apart) { $body }) | Out-Null }
    catch { $Context.Index = $null; throw }
    $Context.Index[$AccountId] = $updated
}

function Add-RestAccount {
    # Geeft het ID van het nieuwe record terug.
    param([hashtable]$Context, [string]$InternalNumber, [hashtable]$Value)

    $body = [ordered]@{}
    if ($Context.Fields.InternalNumber -ne '-') { Edit-RestField $body $Context.Fields.InternalNumber $InternalNumber }
    foreach ($field in $Value.Keys) { if ($Context.Fields[$field] -ne '-') { Edit-RestField $body $Context.Fields[$field] $Value[$field] } }
    try { $answer = (Invoke-RestCall $Context $Context.CreateMethod (Get-RestUri $Context $Context.CreatePath '' $InternalNumber) $body).Data }
    catch { $Context.Index = $null; throw }

    $isOurs = {
        param($Record)
        if ($Context.Fields.InternalNumber -ne '-') { (Get-RestNumber $Context $Record) -eq $InternalNumber }
        else { "$(Get-RestField $Record $Context.Fields.Username)" -eq $Value.Username }
    }
    # Staat het nieuwe record in het antwoord (soms in 'data')? Anders opnieuw lezen: zo blijkt meteen of het echt bewaard is.
    foreach ($candidate in @(, $answer; if ($answer -is [Collections.IDictionary]) { $answer.Values })) {
        if ($candidate -is [Collections.IDictionary] -and (& $isOurs $candidate) -and "$(Get-RestField $candidate $Context.Fields.Id)") {
            $key = Get-RestKey $Context $candidate
            $Context.Index[$key] = $candidate
            return $key
        }
    }
    foreach ($entry in (Get-RestIndex $Context -Refresh).GetEnumerator()) { if (& $isOurs $entry.Value) { return $entry.Key } }
    throw "Leerling '$InternalNumber' is verstuurd, maar staat daarna niet in de lijst. Controleer het account in het programma."
}

function New-RestApiProvider {
    <#
    .SYNOPSIS
        Provider voor een programma met een JSON-API: adres, paden en veldnamen komen uit de instellingen. Zie docs/functions.md.
    .PARAMETER Settings
        Instellingen zoals beschreven in RestApi.psd1; Url en Secret zijn verplicht.
    .EXAMPLE
        New-RestApiProvider -Settings @{ Url = 'https://programma.be/api'; Secret = $token; Fields = @{ ClassCode = 'group' } }
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een providerobject; wijzigingen lopen via Invoke-ProviderOperation.')]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Settings
    )

    $get = { param($Name, $Default) if ("$($Settings[$Name])".Trim()) { "$($Settings[$Name])".Trim() } else { $Default } }
    $url = [uri]$null
    if (-not [uri]::TryCreate((& $get 'Url' ''), 'Absolute', [ref]$url) -or $url.Scheme -notin 'https', 'http') { throw "REST API: vul een volledig adres in, bv. https://programma.be/api." }
    if ($url.UserInfo -or $url.Query -or $url.Fragment) { throw 'REST API: het adres mag geen aanmeldgegevens, ? of # bevatten.' }
    # Anders gaat het geheim leesbaar over het netwerk.
    if ($url.Scheme -eq 'http' -and -not $url.IsLoopback) { throw 'REST API: gebruik HTTPS. HTTP kan enkel voor localhost.' }
    if (-not $Settings['Secret']) { throw 'REST API: het token, de API-sleutel of het wachtwoord ontbreekt.' }

    $context = @{
        Url           = $url.AbsoluteUri.TrimEnd('/')
        Secret        = $Settings['Secret']
        Auth          = & $get 'Auth' 'Bearer'
        AuthName      = & $get 'AuthName' ''
        ListPath      = & $get 'ListPath' '/users'
        ListField     = & $get 'ListField' ''
        NextField     = & $get 'NextField' ''
        PageParameter = & $get 'PageParameter' ''
        CreateMethod  = & $get 'CreateMethod' 'POST'
        CreatePath    = & $get 'CreatePath' '/users'
        UpdateMethod  = & $get 'UpdateMethod' 'PATCH'
        UpdatePath    = & $get 'UpdatePath' '/users/{id}'
        DisablePath   = & $get 'DisablePath' ''
        ActiveValue   = & $get 'ActiveValue' 'true'
        InactiveValue = & $get 'InactiveValue' 'false'
        Fields        = $script:DefaultFields.Clone()
        Index         = $null
    }
    if ($context.Secret -is [string]) { $context.Secret = [Net.NetworkCredential]::new('', $context.Secret).SecurePassword }

    if ($context.Auth -notin 'Bearer', 'Header', 'Basic') { throw "REST API: 'Auth' moet Bearer, Header of Basic zijn." }
    if ($context.Auth -eq 'Header') {
        if (-not $context.AuthName) { $context.AuthName = 'X-Api-Key' }
        if ($context.AuthName -notmatch '\A[A-Za-z0-9-]+\z') { throw 'REST API: ongeldige naam voor de header.' }
    }
    if ($context.Auth -eq 'Basic' -and (-not $context.AuthName -or $context.AuthName.Contains(':'))) { throw 'REST API: vul een gebruikersnaam in (zonder dubbelepunt).' }
    if ($context.CreateMethod -notin 'POST', 'PUT' -or $context.UpdateMethod -notin 'PATCH', 'PUT', 'POST') { throw 'REST API: onbekende methode.' }
    if ($context.NextField -and $context.PageParameter) { throw "REST API: vul 'Veld met de volgende pagina' of 'Parameter voor het paginanummer' in, niet allebei." }
    if ($context.PageParameter -and $context.PageParameter -notmatch '\A[A-Za-z0-9_.-]+\z') { throw 'REST API: ongeldige parameter voor het paginanummer.' }
    foreach ($key in 'ListPath', 'CreatePath', 'UpdatePath', 'DisablePath') {
        $path = $context[$key]
        if (-not $path) { continue }
        if ($path -notmatch '\A/[^\s\\#]*\z' -or $path -match '(^|/)\.\.(/|\?|$)') { throw "REST API: pad '$path' moet met / beginnen, zonder spaties." }
        $allowed = switch ($key) { 'ListPath' { @() } 'CreatePath' { '{internnummer}' } default { '{id}', '{internnummer}' } }
        foreach ($match in [regex]::Matches($path, '\{[^}]*\}')) { if ($match.Value -cnotin $allowed) { throw "REST API: '$($match.Value)' kan niet in pad '$path'." } }
        if ($key -in 'UpdatePath', 'DisablePath' -and $path -notmatch '\{') { throw "REST API: pad '$path' moet {id} of {internnummer} bevatten." }
    }

    if ($Settings['Fields']) {
        foreach ($field in $Settings['Fields'].Keys) {
            if (-not $context.Fields.ContainsKey($field)) { throw "REST API: onbekend veld '$field'." }
            $name = "$($Settings['Fields'][$field])".Trim()
            if ($name -eq '-' -and $field -notin 'InternalNumber', 'Username', 'FirstName', 'LastName') { throw "REST API: het veld voor '$field' is nodig en kan niet - zijn." }
            if (-not $name -or $name -match '(^|\.)(\.|$)') { throw "REST API: ongeldige veldnaam '$name'." }
            $context.Fields[$field] = $name
        }
    }
    $names = @($context.Fields.Values | Where-Object { $_ -ne '-' })
    if (@($names | Sort-Object -Unique).Count -ne $names.Count) { throw 'REST API: dezelfde veldnaam staat er twee keer in.' }
    if ($context.Fields.InternalNumber -eq '-') {
        if ($context.Fields.Username -eq '-') { throw 'REST API: vul het veld voor het internnummer of voor de gebruikersnaam in; anders is een nieuw account niet terug te vinden.' }
        foreach ($key in 'CreatePath', 'UpdatePath', 'DisablePath') { if ("$($context[$key])".Contains('{internnummer}')) { throw "REST API: pad '$($context[$key])' gebruikt {internnummer}, maar dat veld staat op -." } }
    }
    if ($context.ActiveValue -eq $context.InactiveValue) { throw 'REST API: de waarden voor actief en inactief zijn gelijk.' }

    New-AccountProvider -Name 'RestApi' -Context $context -NoEffectiveDate -NoPassword `
        -GetState {
            param($Context)
            foreach ($entry in (Get-RestIndex $Context -Refresh).GetEnumerator()) {
                [pscustomobject]@{
                    ExternalId     = $entry.Key
                    InternalNumber = Get-RestNumber $Context $entry.Value
                    Username       = if ($Context.Fields.Username -ne '-') { Get-RestField $entry.Value $Context.Fields.Username }
                    ClassCode      = "$(Get-RestField $entry.Value $Context.Fields.ClassCode)"
                    Enabled        = "$(Get-RestField $entry.Value $Context.Fields.Status)" -eq $Context.ActiveValue
                }
            }
        } `
        -NewAccount {
            param($Context, $Student, $Username, [securestring]$Password, $EffectiveDate, $AccountId)
            $null = $Password, $EffectiveDate   # het programma beheert zijn eigen wachtwoorden
            $value = @{
                Username = $Username; FirstName = $Student.FirstName; LastName = $Student.LastName
                ClassCode = $Student.ClassCode; Status = ConvertTo-RestStatus $Context.ActiveValue
            }
            $record = $null
            if (-not $AccountId -or -not (Get-RestIndex $Context).ContainsKey($AccountId)) { $AccountId = Find-RestOwnRecord $Context $Student $Username }
            if ($AccountId -and (Get-RestIndex $Context).TryGetValue($AccountId, [ref]$record)) {
                # Bestaand account: de gebruikersnaam van het programma behouden.
                $current = if ($Context.Fields.Username -ne '-') { "$(Get-RestField $record $Context.Fields.Username)" }
                if ($current) { $value.Remove('Username'); $Username = $current }
                Edit-RestAccount $Context $AccountId $value
            }
            else { $AccountId = Add-RestAccount $Context "$($Student.InternalNumber)" $value }
            [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.AccountResult'; ExternalId = "$AccountId"; Username = $Username; PasswordSet = $false }
        } `
        -DisableAccount {
            param($Context, $AccountId)
            Edit-RestAccount $Context "$AccountId" @{ Status = ConvertTo-RestStatus $Context.InactiveValue } -Disable
        } `
        -MoveClass {
            param($Context, $AccountId, $ClassCode)
            Edit-RestAccount $Context "$AccountId" @{ ClassCode = "$ClassCode" }
        }
}

Export-ModuleMember -Function New-RestApiProvider
