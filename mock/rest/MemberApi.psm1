Set-StrictMode -Version Latest
# Test-API: een verzonnen ledenprogramma met een JSON-API. Zonder Pode, dus ook bruikbaar in unit-tests.
# Lid: id, external_id, username, first_name, last_name, class, active. Antwoord van de lijst: { data: [...], next: "/members?page=2" | null }

$script:Writable = 'external_id', 'username', 'first_name', 'last_name', 'class', 'active'

function New-MemberStore {
    <# .SYNOPSIS Lege ledenlijst, of die uit een JSON-bestand. Met -Path wordt elke wijziging bewaard. #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Testhulp, wijzigt niets.')]
    [OutputType([hashtable])]
    param([string]$Path, [int]$PageSize = 50)

    $store = [hashtable]::Synchronized(@{ Path = $Path; PageSize = $PageSize; NextId = 1; Members = [Collections.ArrayList]::new(); Calls = [Collections.ArrayList]::new() })
    if ($Path -and (Test-Path -LiteralPath $Path)) {
        $saved = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable
        $store.NextId = $saved.NextId
        foreach ($m in $saved.Members) { [void]$store.Members.Add($m) }
    }
    $store
}

function Save-MemberStore {
    <# .SYNOPSIS Bewaart de leden als er een bestand is. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Store)
    if ($Store.Path) { @{ NextId = $Store.NextId; Members = @($Store.Members) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Store.Path }
}

function Test-MemberKey {
    <# .SYNOPSIS Juiste sleutel als Bearer-token, in X-Api-Key, of als wachtwoord (Basic, elke gebruikersnaam)? #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([hashtable]$Header, [string]$Key)

    if (-not $Key) { return $false }
    if ("$($Header['X-Api-Key'])" -ceq $Key) { return $true }
    $scheme, $value = "$($Header['Authorization'])".Split(' ', 2)
    if ($scheme -eq 'Bearer') { return $value -ceq $Key }
    if ($scheme -eq 'Basic') { try { return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($value)).Split(':', 2)[-1] -ceq $Key } catch { return $false } }
    $false
}

function Invoke-MemberApi {
    <# .SYNOPSIS Verwerkt één aanvraag en geeft @{ StatusCode; Text } terug. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [hashtable]$Store, [Parameter(Mandatory)] [string]$Method, [Parameter(Mandatory)] [string]$Path,
        [hashtable]$Query = @{}, [hashtable]$Header = @{}, [string]$Body, [string]$Key
    )

    $answer = {
        param($Code, $Data)
        [void]$Store.Calls.Insert(0, @{ Time = Get-Date; Method = $Method; Path = $Path; StatusCode = $Code })
        while ($Store.Calls.Count -gt 50) { $Store.Calls.RemoveAt(50) }
        @{ StatusCode = $Code; Text = ConvertTo-Json $Data -Depth 5 -Compress }
    }
    if (-not (Test-MemberKey -Header $Header -Key $Key)) { return & $answer 401 @{ message = 'Ongeldige sleutel' } }

    if ($Path -eq '/members' -and $Method -eq 'GET') {
        $page = 1
        [void][int]::TryParse("$($Query['page'])", [ref]$page)
        $page = [math]::Max(1, $page)
        $items = @($Store.Members | Select-Object -Skip (($page - 1) * $Store.PageSize) -First $Store.PageSize)
        $next = if ($page * $Store.PageSize -lt $Store.Members.Count) { "/members?page=$($page + 1)" }
        return & $answer 200 ([ordered]@{ data = $items; total = $Store.Members.Count; next = $next })
    }

    $member = $null
    $isNew = $Path -eq '/members' -and $Method -eq 'POST'
    if (-not $isNew) {
        if ($Path -notmatch '\A/members/(\d+)(/deactivate)?\z') { return & $answer 404 @{ message = 'Onbekend pad' } }
        $id, $action = $Matches[1], $Matches[2]
        $member = $Store.Members | Where-Object { "$($_.id)" -eq $id } | Select-Object -First 1
        if (-not $member) { return & $answer 404 @{ message = 'Lid niet gevonden' } }
        if ($action -and $Method -eq 'POST') {
            $member.active = $false
            Save-MemberStore $Store
            return & $answer 200 $member
        }
        if ($action -or $Method -notin 'PATCH', 'PUT') { return & $answer 405 @{ message = 'Methode niet toegelaten' } }
    }

    try { $data = ConvertFrom-Json $Body -AsHashtable } catch { $data = $null }
    if ($data -isnot [Collections.IDictionary]) { return & $answer 400 @{ message = 'Ongeldige JSON' } }
    $unknown = @($data.Keys | Where-Object { $_ -notin $script:Writable -and $_ -ne 'id' })
    if ($unknown) { return & $answer 422 @{ message = "Onbekend veld: $($unknown -join ', ')" } }
    $new = [ordered]@{ id = $(if ($isNew) { $Store.NextId } else { $member.id }) }
    # PUT vervangt alles: wat ontbreekt, wordt leeg.
    foreach ($field in $script:Writable) { $new[$field] = if ($data.Contains($field)) { $data[$field] } elseif (-not $isNew -and $Method -eq 'PATCH') { $member[$field] } }
    foreach ($field in 'username', 'last_name') { if (-not $new[$field]) { return & $answer 422 @{ message = "Veld '$field' is verplicht" } } }
    if ($null -eq $new.active) { $new.active = $true }
    if ($new.active -isnot [bool]) { return & $answer 422 @{ message = "Veld 'active' moet true of false zijn" } }
    if ($Store.Members | Where-Object { $_.username -eq $new.username -and $_.id -ne $new.id }) { return & $answer 409 @{ message = "Gebruikersnaam '$($new.username)' bestaat al" } }

    if ($isNew) { [void]$Store.Members.Add($new); $Store.NextId++ } else { $Store.Members[$Store.Members.IndexOf($member)] = $new }
    Save-MemberStore $Store
    & $answer $(if ($isNew) { 201 } else { 200 }) $new
}

function ConvertTo-MemberPage {
    <# .SYNOPSIS Webpagina met de leden en de laatste aanvragen (enkel lezen). #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Store)

    $e = { param($Text) [Net.WebUtility]::HtmlEncode("$Text") }
    $members = foreach ($m in $Store.Members | Sort-Object { $_.class }, { $_.last_name }) {
        "<tr><td>$(& $e $m.id)</td><td>$(& $e $m.external_id)</td><td>$(& $e "$($m.first_name) $($m.last_name)")</td><td>$(& $e $m.username)</td><td>$(& $e $m.class)</td><td>$(if ($m.active) { 'Actief' } else { 'Inactief' })</td></tr>"
    }
    $calls = foreach ($c in $Store.Calls | Select-Object -First 15) { "<tr><td>$($c.Time.ToString('HH:mm:ss'))</td><td>$(& $e "$($c.Method) $($c.Path)")</td><td>$($c.StatusCode)</td></tr>" }
    @(
        '<!DOCTYPE html><html lang="nl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="refresh" content="5"><title>Testprogramma leden</title>'
        '<style>:root{color-scheme:light dark}body{font:16px/1.5 system-ui,sans-serif;max-width:1000px;margin:auto;padding:24px}table{width:100%;border-collapse:collapse}th,td{text-align:left;padding:6px 8px 6px 0;border-top:1px solid #8886}</style></head><body>'
        "<h1>Testprogramma leden</h1><p>Verzonnen programma met een JSON-API, om de extensie REST API te proberen. $($Store.Members.Count) lid/leden.</p>"
        "<table><thead><tr><th>Id</th><th>Internnummer</th><th>Naam</th><th>Gebruikersnaam</th><th>Klas</th><th>Status</th></tr></thead><tbody>$(-join $members)</tbody></table>"
        "<h2>Laatste aanvragen</h2><table><thead><tr><th>Tijd</th><th>Aanvraag</th><th>Antwoord</th></tr></thead><tbody>$(-join $calls)</tbody></table></body></html>"
    ) -join "`n"
}

Export-ModuleMember -Function New-MemberStore, Save-MemberStore, Invoke-MemberApi, ConvertTo-MemberPage
