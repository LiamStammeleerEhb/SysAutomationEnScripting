Set-StrictMode -Version Latest
# Opslag (SQLite), logboek en storingen van de testapp. Geen Pode: los testbaar.
# Het geheugen is de werkkopie; elke geslaagde wijziging wordt meteen naar de database geschreven.
Import-Module PSSQLite
Import-Module (Join-Path $PSScriptRoot 'MockHandlers.psm1')

$script:Schema = @'
CREATE TABLE IF NOT EXISTS classes (
    code TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL, type TEXT NOT NULL, parent TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS users (
    internal_number TEXT PRIMARY KEY, username TEXT NOT NULL, first_name TEXT NOT NULL, last_name TEXT NOT NULL,
    base_role TEXT NOT NULL, status TEXT NOT NULL, class TEXT NOT NULL,
    has_password INTEGER NOT NULL, must_change_password INTEGER NOT NULL, unregistered_at TEXT);
CREATE TABLE IF NOT EXISTS class_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT, internal_number TEXT NOT NULL, class TEXT NOT NULL, official_date TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS calls (
    id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, method TEXT NOT NULL, target TEXT NOT NULL, result TEXT NOT NULL, ok INTEGER NOT NULL);
'@

function Invoke-MockQuery {
    <# .SYNOPSIS Eén query met parameters op de database van de testapp. #>
    [CmdletBinding()]
    param([string]$Database, [string]$Query, [hashtable]$Parameters = @{})

    Invoke-SqliteQuery -DataSource $Database -Query $Query -SqlParameters $Parameters -ErrorAction Stop
}

function Save-MockClass {
    <# .SYNOPSIS Schrijft één klas of groep weg. #>
    [CmdletBinding()]
    param([string]$Database, [hashtable]$Class)

    Invoke-MockQuery $Database 'INSERT OR REPLACE INTO classes VALUES (@code, @name, @desc, @type, @parent)' @{
        code = $Class.code; name = $Class.name; desc = $Class.desc; type = $Class.type; parent = $Class.parent
    }
}

function Save-MockUser {
    <# .SYNOPSIS Schrijft één gebruiker weg, met nieuwe regels klashistoriek. Nooit een wachtwoord. #>
    [CmdletBinding()]
    param([string]$Database, [hashtable]$User)

    Invoke-MockQuery $Database @'
INSERT OR REPLACE INTO users VALUES (@id, @username, @first, @last, @role, @status, @class, @has, @must, @left)
'@ @{
        id = $User.InternalNumber; username = $User.Username; first = $User.FirstName; last = $User.LastName
        role = $User.BaseRole; status = $User.Status; class = $User.Class
        has = [int]$User.HasPassword; must = [int]$User.MustChangePassword; left = $User.UnregisteredAt
    }
    $known = (Invoke-MockQuery $Database 'SELECT COUNT(*) AS n FROM class_history WHERE internal_number = @id' @{ id = $User.InternalNumber }).n
    foreach ($entry in @($User.ClassHistory | Select-Object -Skip $known)) {
        Invoke-MockQuery $Database 'INSERT INTO class_history (internal_number, class, official_date) VALUES (@id, @class, @date)' @{
            id = $User.InternalNumber; class = $entry.class; date = $entry.officialDate
        }
    }
}

function Initialize-MockStore {
    <# .SYNOPSIS Opent de database (maakt ze aan met de seed als ze leeg is) en geeft de state terug. -Reset begint opnieuw. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [string]$Database, [switch]$Reset)

    $folder = Split-Path $Database -Parent
    if ($folder -and -not (Test-Path $folder)) { New-Item -ItemType Directory -Path $folder | Out-Null }
    Invoke-MockQuery $Database $script:Schema
    if ($Reset) { Invoke-MockQuery $Database 'DELETE FROM classes; DELETE FROM users; DELETE FROM class_history; DELETE FROM calls;' }

    $state = New-MockState
    $state.Fault = @{ Mode = 'None'; Method = ''; ErrorCode = ''; DelaySeconds = 0 }
    $classes = @(Invoke-MockQuery $Database 'SELECT * FROM classes')
    if (-not $classes) {
        foreach ($class in $state.Classes.Values) { Save-MockClass $Database $class }
        return $state
    }

    $state.Classes = @{}
    foreach ($c in $classes) {
        $state.Classes[$c.code] = @{ code = $c.code; name = $c.name; desc = $c.description; type = $c.type; parent = $c.parent }
    }
    foreach ($u in @(Invoke-MockQuery $Database 'SELECT * FROM users')) {
        $state.Users[$u.internal_number] = @{
            InternalNumber = $u.internal_number; Username = $u.username; FirstName = $u.first_name; LastName = $u.last_name
            BaseRole = $u.base_role; Status = $u.status; Class = $u.class; ClassHistory = [Collections.Generic.List[object]]::new()
            HasPassword = [bool]$u.has_password; MustChangePassword = [bool]$u.must_change_password
            UnregisteredAt = if ($u.unregistered_at -is [DBNull]) { $null } else { $u.unregistered_at }
        }
    }
    foreach ($h in @(Invoke-MockQuery $Database 'SELECT * FROM class_history ORDER BY id')) {
        $state.Users[$h.internal_number].ClassHistory.Add([ordered]@{ class = $h.class; officialDate = $h.official_date })
    }
    $state
}

function Set-MockFault {
    <#
    .SYNOPSIS
        Bootst een storing na: Error (SOAP-fault, HTTP 500), ErrorCode (foutcode als antwoord), Slow (vertraging) of None.
        Zonder Method geldt de storing voor elke oproep.
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Wijzigt enkel de testapp in het geheugen.')]
    param(
        [Parameter(Mandatory)] [hashtable]$State,
        [ValidateSet('None', 'Error', 'ErrorCode', 'Slow')] [string]$Mode = 'None',
        [string]$Method = '',
        [string]$ErrorCode = '7',
        [ValidateRange(0, 60)] [int]$DelaySeconds = 5
    )

    if ($Mode -eq 'ErrorCode' -and -not $State.ErrorCodes.ContainsKey($ErrorCode)) { throw "Onbekende foutcode '$ErrorCode'." }
    $State.Fault = @{ Mode = $Mode; Method = $Method; ErrorCode = $ErrorCode; DelaySeconds = $DelaySeconds }
}

function Invoke-MockRequest {
    <# .SYNOPSIS Verwerkt één SOAP-request: storing, methode, opslag en logboek. Geeft StatusCode en Body terug. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [hashtable]$State,
        [Parameter(Mandatory)] [string]$Database,
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$AccessCode,
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Body
    )

    $method = '?'
    $target = ''
    try {
        $request = ConvertFrom-MockSoapRequest -Body $Body
        $method = $request.Method
        $p = $request.Parameters
        $target = 'userIdentifier', 'internnumber', 'code' | Where-Object { $p.ContainsKey($_) } | ForEach-Object { $p[$_] } | Select-Object -First 1

        $fault = $State.Fault
        # De foutcodelijst blijft bereikbaar: de client heeft ze nodig om een code te vertalen.
        $active = $fault.Mode -ne 'None' -and $method -ne 'returnJsonErrorCodes' -and (-not $fault.Method -or $fault.Method -eq $method)
        if ($active -and $fault.Mode -eq 'Slow') { Start-Sleep -Seconds $fault.DelaySeconds }
        if ($active -and $fault.Mode -eq 'Error') { throw 'Nagebootste storing.' }

        if ($active -and $fault.Mode -eq 'ErrorCode') { $value = $fault.ErrorCode }
        else {
            $value = Invoke-MockMethod -State $State -AccessCode $AccessCode -Method $method -Parameters $p
            if ($value -eq '0') {
                if ($method -eq 'saveClass') { Save-MockClass $Database $State.Classes[$target] }
                else { Save-MockUser $Database (Resolve-MockUser -State $State -Identifier $target) }
            }
        }
        $ok = -not $State.ErrorCodes.ContainsKey($value)
        $result = if ($ok) { 'OK' } else { "Fout ${value}: $($State.ErrorCodes[$value])" }
        $response = @{ StatusCode = 200; Body = ConvertTo-MockSoapResponse -Method $method -Value $value }
    }
    catch {
        $ok = $false
        $result = "SOAP-fout: $($_.Exception.Message)"
        $response = @{ StatusCode = 500; Body = ConvertTo-MockSoapFault -Message $_.Exception.Message }
    }

    # Enkel methode en doel loggen, nooit parameters (accesscode, wachtwoorden).
    Invoke-MockQuery $Database 'INSERT INTO calls (at, method, target, result, ok) VALUES (@at, @method, @target, @result, @ok)' @{
        at = [datetime]::UtcNow.ToString('o'); method = $method; target = "$target"; result = $result; ok = [int]$ok
    }
    $response
}

function Get-MockCall {
    <# .SYNOPSIS Laatste oproepen uit het logboek, nieuwste eerst. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string]$Database, [int]$First = 30)

    Invoke-MockQuery $Database 'SELECT * FROM calls ORDER BY id DESC LIMIT @first' @{ first = $First }
}

Export-ModuleMember -Function Initialize-MockStore, Set-MockFault, Invoke-MockRequest, Get-MockCall
