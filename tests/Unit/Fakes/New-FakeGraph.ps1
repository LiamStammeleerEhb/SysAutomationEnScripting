# In-memory nabootsing van de Graph-endpoints die de Graph-provider gebruikt.
# Gebruik: $g = New-FakeGraph; Mock -ModuleName Leerlingenbeheer Invoke-GraphRequest { Invoke-FakeGraph $g $Method $Path $Body }
function New-FakeGraph {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Testfake.')]
    param()
    [pscustomobject]@{
        Users  = [Collections.Generic.List[object]]::new()
        Groups = [Collections.Generic.List[object]]::new()
        Calls  = [Collections.Generic.List[object]]::new()
        NextId = 0
    }
}

function Add-FakeGraphUser {
    [CmdletBinding()]
    param($Graph, [string]$Upn, [string]$EmployeeId, [string]$Department, [bool]$Enabled = $true, [string]$EmployeeType = 'Leerling')
    $Graph.NextId++
    $user = [pscustomobject]@{
        id = "u$($Graph.NextId)"; userPrincipalName = $Upn; employeeId = $EmployeeId; employeeType = $EmployeeType
        department = $Department; accountEnabled = $Enabled
    }
    $Graph.Users.Add($user)
    $user
}

function Add-FakeGraphGroup {
    [CmdletBinding()]
    param($Graph, [string]$Name, [string[]]$Members = @())
    $Graph.NextId++
    $group = [pscustomobject]@{ id = "g$($Graph.NextId)"; displayName = $Name; Members = [Collections.Generic.List[string]]::new() }
    foreach ($m in $Members) { $group.Members.Add($m) }
    $Graph.Groups.Add($group)
    $group
}

function Invoke-FakeGraph {
    [CmdletBinding()]
    param($Graph, [string]$Method, [string]$Path, $Body)

    if (-not $Method) { $Method = 'Get' }
    $Graph.Calls.Add([pscustomobject]@{ Method = $Method; Path = $Path; Body = $Body })
    $fail = {
        param($Status, $Message)
        $ex = [InvalidOperationException]::new("Graph fake: $Status $Message")
        $ex.Data['StatusCode'] = $Status
        throw $ex
    }
    $decoded = [uri]::UnescapeDataString($Path)
    $eq = { param($Field) if ($decoded -match "$Field eq '((?:[^']|'')*)'") { $Matches[1] -replace "''", "'" } }

    switch -Regex ("$Method $($decoded -replace '\?.*$')") {
        '^Get /users$' {
            foreach ($field in 'employeeId', 'userPrincipalName', 'employeeType') {
                $value = & $eq $field
                if ($null -ne $value) { return @($Graph.Users | Where-Object { $_.$field -eq $value } | ForEach-Object { $_.PSObject.Copy() }) }
            }
            return @($Graph.Users | ForEach-Object { $_.PSObject.Copy() })   # kopie, zoals echte JSON
        }
        '^Get /users/([^/]+)$' {
            $user = $Graph.Users | Where-Object id -EQ $Matches[1]
            if (-not $user) { & $fail 404 'user' }
            return $user.PSObject.Copy()
        }
        '^Post /users$' {
            if ($Graph.Users | Where-Object userPrincipalName -EQ $Body.userPrincipalName) { & $fail 400 'userPrincipalName already exists' }
            $user = Add-FakeGraphUser $Graph -Upn $Body.userPrincipalName -EmployeeId $Body.employeeId `
                -Department $Body.department -Enabled $Body.accountEnabled -EmployeeType $Body.employeeType
            return $user.PSObject.Copy()
        }
        '^Patch /users/([^/]+)$' {
            $user = $Graph.Users | Where-Object id -EQ $Matches[1]
            if (-not $user) { & $fail 404 'user' }
            foreach ($key in $Body.Keys) { if ($key -ne 'passwordProfile') { $user.$key = $Body[$key] } }
            return
        }
        '^Post /users/[^/]+/revokeSignInSessions$' { return [pscustomobject]@{ value = $true } }
        '^Get /groups$' {
            $name = & $eq 'displayName'
            return @($Graph.Groups | Where-Object displayName -EQ $name | Select-Object id)
        }
        '^Post /groups$' { return Add-FakeGraphGroup $Graph -Name $Body.displayName }
        '^Post /groups/([^/]+)/members/\$ref$' {
            $group = $Graph.Groups | Where-Object id -EQ $Matches[1]
            $userId = ($Body['@odata.id'] -split '/')[-1]
            if ($group.Members.Contains($userId)) { & $fail 400 'One or more added object references already exist' }
            $group.Members.Add($userId)
            return
        }
        '^Delete /groups/([^/]+)/members/([^/]+)/\$ref$' {
            $group = $Graph.Groups | Where-Object id -EQ $Matches[1]
            if (-not $group.Members.Remove($Matches[2])) { & $fail 404 'not a member' }
            return
        }
        default { & $fail 400 "fake kent '$Method $decoded' niet" }
    }
}
