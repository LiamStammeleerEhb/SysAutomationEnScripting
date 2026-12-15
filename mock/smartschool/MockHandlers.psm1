Set-StrictMode -Version Latest
# Smartschool-mock: pure functies zonder Pode, zodat ze los testbaar zijn.
# Antwoordformaten en foutcodes zijn AANNAMES tot ze tegen de echte API geverifieerd zijn (docs/smartschool-api.md).

$script:StatusMap = @{
    active = 'active'; actief = 'active'
    inactive = 'inactive'; inactief = 'inactive'
    administrative = 'administrative'; administratief = 'administrative'
}

function New-MockState {
    <# .SYNOPSIS Nieuwe in-memory state uit seed- en foutcodebestand. #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een object in het geheugen.')]
    [OutputType([hashtable])]
    param(
        [string]$SeedPath = (Join-Path $PSScriptRoot 'seed.json'),
        [string]$ErrorCodePath = (Join-Path $PSScriptRoot 'errorcodes.json')
    )

    $state = @{
        Classes    = @{}
        Users      = @{}
        ErrorCodes = Get-Content $ErrorCodePath -Raw | ConvertFrom-Json -AsHashtable
    }
    foreach ($class in (Get-Content $SeedPath -Raw | ConvertFrom-Json -AsHashtable).classes) {
        $state.Classes[$class.code] = $class
    }
    $state
}

function Resolve-MockUser {
    <# .SYNOPSIS Zoekt gebruiker op internnummer, anders op gebruikersnaam (case-insensitive). #>
    [CmdletBinding()]
    param([hashtable]$State, [string]$Identifier)

    if ($State.Users.ContainsKey($Identifier)) { return $State.Users[$Identifier] }
    $State.Users.Values | Where-Object { $_.Username -eq $Identifier } | Select-Object -First 1
}

function ConvertTo-MockPublicUser {
    <# .SYNOPSIS Publieke weergave van een gebruiker (nooit wachtwoordinfo). #>
    [CmdletBinding()]
    param([hashtable]$User)

    [ordered]@{
        internnummer   = $User.InternalNumber
        gebruikersnaam = $User.Username
        voornaam       = $User.FirstName
        naam           = $User.LastName
        basisrol       = $User.BaseRole
        status         = $User.Status
        klas           = $User.Class
    }
}

function Get-MockDescendantCode {
    <# .SYNOPSIS Code + alle onderliggende klas-/groepcodes. #>
    [CmdletBinding()]
    param([hashtable]$State, [string]$Code)

    $result = [Collections.Generic.List[string]]::new()
    $queue = [Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($Code)
    while ($queue.Count) {
        $current = $queue.Dequeue()
        $result.Add($current)
        $State.Classes.Values | Where-Object { $_.parent -eq $current } | ForEach-Object { $queue.Enqueue($_.code) }
    }
    $result
}

function Invoke-MockMethod {
    <#
    .SYNOPSIS
        Voert één Smartschool-methode uit op de state. Geeft de returnwaarde als string ('0' = ok, ander getal = foutcode).
        Onbekende methode -> exception (wordt SOAP-fault).
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Parameters',
        Justification = 'Gebruikt via de $p-scriptblock (dynamic scope).')]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$State,
        [Parameter(Mandatory)] [string]$AccessCode,
        [Parameter(Mandatory)] [string]$Method,
        [hashtable]$Parameters = @{}
    )

    $p = { param($name) if ($Parameters.ContainsKey($name)) { [string]$Parameters[$name] } else { '' } }
    $toJson = { param($value) ConvertTo-Json -InputObject $value -Compress -Depth 5 }

    if ($Method -eq 'returnJsonErrorCodes') { return (& $toJson $State.ErrorCodes) }
    if ((& $p 'accesscode') -ne $AccessCode -or -not $AccessCode) { return '3' }

    switch ($Method) {
        'getAllGroupsAndClasses' {
            return (& $toJson @($State.Classes.Values | Sort-Object { $_.code } | ForEach-Object {
                        [ordered]@{ code = $_.code; name = $_.name; desc = $_.desc; type = $_.type; parent = $_.parent }
                    }))
        }

        'getAllAccountsExtended' {
            $code = & $p 'code'
            if (-not $State.Classes.ContainsKey($code)) { return '7' }
            $codes = if ((& $p 'recursive') -eq '1') { Get-MockDescendantCode -State $State -Code $code } else { @($code) }
            return (& $toJson @($State.Users.Values | Where-Object { $_.Class -in $codes } |
                        Sort-Object { $_.InternalNumber } | ForEach-Object { ConvertTo-MockPublicUser $_ }))
        }

        'getUserDetails' {
            $user = Resolve-MockUser -State $State -Identifier (& $p 'userIdentifier')
            if (-not $user) { return '6' }
            return (& $toJson (ConvertTo-MockPublicUser $user))
        }

        'saveUser' {
            $id = & $p 'internnumber'
            $username = & $p 'username'
            foreach ($required in 'internnumber', 'username', 'name', 'surname', 'basisrol') {
                if (-not (& $p $required)) { return '10' }
            }
            $clash = $State.Users.Values | Where-Object { $_.Username -eq $username -and $_.InternalNumber -ne $id }
            if ($clash) { return '9' }
            $password = & $p 'passwd1'
            if ($password -and $password.Length -lt 8) { return '11' }

            $user = if ($State.Users.ContainsKey($id)) { $State.Users[$id] } else {
                @{ InternalNumber = $id; Status = 'active'; Class = ''; ClassHistory = [Collections.Generic.List[object]]::new()
                    HasPassword = $false; MustChangePassword = $false; UnregisteredAt = $null }
            }
            $user.Username = $username
            $user.FirstName = & $p 'name'
            $user.LastName = & $p 'surname'
            $user.BaseRole = & $p 'basisrol'
            if ($password) { $user.HasPassword = $true }   # wachtwoord zelf wordt nooit bewaard
            $State.Users[$id] = $user
            return '0'
        }

        'saveUserToClass' {
            $user = Resolve-MockUser -State $State -Identifier (& $p 'userIdentifier')
            if (-not $user) { return '6' }
            $class = & $p 'class'
            if (-not $State.Classes.ContainsKey($class) -or $State.Classes[$class].type -ne 'K') { return '7' }
            $user.Class = $class
            $user.ClassHistory.Add([ordered]@{ class = $class; officialDate = & $p 'officialDate' })
            return '0'
        }

        'savePassword' {
            $user = Resolve-MockUser -State $State -Identifier (& $p 'userIdentifier')
            if (-not $user) { return '6' }
            if ((& $p 'password').Length -lt 8) { return '11' }
            $user.HasPassword = $true
            $user.MustChangePassword = (& $p 'changePasswordAtNextLogin') -eq '1'
            return '0'
        }

        'unregisterStudent' {
            $user = Resolve-MockUser -State $State -Identifier (& $p 'userIdentifier')
            if (-not $user) { return '6' }
            $user.Status = 'unregistered'
            $date = & $p 'officialDate'
            $user.UnregisteredAt = if ($date) { $date } else { (Get-Date -Format 'yyyy-MM-dd') }
            return '0'
        }

        'setAccountStatus' {
            $user = Resolve-MockUser -State $State -Identifier (& $p 'userIdentifier')
            if (-not $user) { return '6' }
            $status = (& $p 'accountStatus').ToLowerInvariant()
            if (-not $script:StatusMap.ContainsKey($status)) { return '12' }
            $user.Status = $script:StatusMap[$status]
            if ($user.Status -eq 'active') { $user.UnregisteredAt = $null }
            return '0'
        }

        'saveClass' {
            $code = & $p 'code'
            if (-not $code -or -not (& $p 'name')) { return '10' }
            $parent = & $p 'parent'
            if ($parent -and -not $State.Classes.ContainsKey($parent)) { return '7' }
            $State.Classes[$code] = @{ code = $code; name = & $p 'name'; desc = & $p 'desc'; type = 'K'; parent = $parent }
            return '0'
        }

        default { throw "Methode '$Method' is niet geïmplementeerd in de mock." }
    }
}

function ConvertFrom-MockSoapRequest {
    <# .SYNOPSIS Haalt methode en parameters uit een SOAP-envelope. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [string]$Body)

    try { [xml]$xml = $Body } catch { throw 'Ongeldige XML in request.' }
    $call = $xml.SelectSingleNode("//*[local-name()='Body']/*[1]")
    if (-not $call) { throw 'Geen SOAP-body gevonden.' }

    $parameters = @{}
    foreach ($node in $call.ChildNodes) {
        if ($node.NodeType -eq 'Element') { $parameters[$node.LocalName] = $node.InnerText }
    }
    @{ Method = $call.LocalName; Parameters = $parameters }
}

function ConvertTo-MockSoapResponse {
    <# .SYNOPSIS SOAP-antwoord met één string-returnwaarde. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string]$Method, [AllowEmptyString()] [string]$Value)

    $escaped = [Security.SecurityElement]::Escape($Value)
    '<?xml version="1.0" encoding="UTF-8"?>' +
    '<SOAP-ENV:Envelope xmlns:SOAP-ENV="http://schemas.xmlsoap.org/soap/envelope/" xmlns:ns1="urn:smartschool-mock" ' +
    'xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">' +
    "<SOAP-ENV:Body><ns1:${Method}Response><return xsi:type=`"xsd:string`">$escaped</return></ns1:${Method}Response>" +
    '</SOAP-ENV:Body></SOAP-ENV:Envelope>'
}

function ConvertTo-MockSoapFault {
    <# .SYNOPSIS SOAP 1.1 fault. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string]$Message)

    '<?xml version="1.0" encoding="UTF-8"?>' +
    '<SOAP-ENV:Envelope xmlns:SOAP-ENV="http://schemas.xmlsoap.org/soap/envelope/"><SOAP-ENV:Body><SOAP-ENV:Fault>' +
    "<faultcode>SOAP-ENV:Server</faultcode><faultstring>$([Security.SecurityElement]::Escape($Message))</faultstring>" +
    '</SOAP-ENV:Fault></SOAP-ENV:Body></SOAP-ENV:Envelope>'
}

Export-ModuleMember -Function New-MockState, Resolve-MockUser, Invoke-MockMethod, ConvertFrom-MockSoapRequest, ConvertTo-MockSoapResponse, ConvertTo-MockSoapFault
