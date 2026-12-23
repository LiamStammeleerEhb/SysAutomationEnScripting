function New-GraphProvider {
    <#
    .SYNOPSIS
        Microsoft 365-provider (Microsoft Graph, REST) volgens het providercontract. Zie docs/functions.md.
    .EXAMPLE
        $m365 = New-GraphProvider -Settings $config.Providers.Graph
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een providerobject; wijzigingen lopen via Invoke-ProviderOperation.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '',
        Justification = 'Certificaatwachtwoord komt uit een omgevingsvariabele; meteen in SecureString bewaard.')]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        # Providerblok uit de schoolconfig. Zie docs/functions.md voor sleutels en standaardwaarden.
        [Parameter(Mandatory)]
        [hashtable]$Settings
    )

    # Waarde uit config, anders omgevingsvariabele, anders standaard.
    $pick = {
        param($Key, $EnvName, $Default)
        $fromEnv = if ($EnvName) { [Environment]::GetEnvironmentVariable($EnvName) }
        if ($Settings[$Key]) { $Settings[$Key] } elseif ($fromEnv) { $fromEnv } else { $Default }
    }
    $graphUrl = & $pick 'GraphUrl' $null 'https://graph.microsoft.com/v1.0'

    $context = @{
        TenantId              = & $pick 'TenantId' 'LB_GRAPH_TENANTID'
        ClientId              = & $pick 'ClientId' 'LB_GRAPH_CLIENTID'
        CertificatePath       = & $pick 'CertificatePath' 'LB_GRAPH_CERTPATH'
        CertificateThumbprint = & $pick 'CertificateThumbprint' 'LB_GRAPH_CERTTHUMBPRINT'
        CertificatePassword   = if ($env:LB_GRAPH_CERTPASSWORD) { ConvertTo-SecureString $env:LB_GRAPH_CERTPASSWORD -AsPlainText -Force } else { $null }
        UpnSuffix             = & $pick 'UpnSuffix' 'LB_GRAPH_UPNSUFFIX'
        UsageLocation         = & $pick 'UsageLocation' $null 'BE'
        EmployeeType          = & $pick 'EmployeeType' $null 'Leerling'
        ClassGroupFormat      = $Settings['ClassGroupFormat']
        ForcePasswordChange   = if ($Settings.ContainsKey('ForcePasswordChange')) { [bool]$Settings['ForcePasswordChange'] } else { $true }
        RevokeSessions        = if ($Settings.ContainsKey('RevokeSessions')) { [bool]$Settings['RevokeSessions'] } else { $true }
        MaxRetries            = if ($Settings.ContainsKey('MaxRetries')) { [int]$Settings['MaxRetries'] } else { 3 }
        GraphUrl              = $graphUrl
        GraphScope            = "$(([uri]$graphUrl).GetLeftPart('Authority'))/.default"
        AuthorityUrl          = & $pick 'AuthorityUrl' $null 'https://login.microsoftonline.com'
        UserSelect            = 'id,userPrincipalName,employeeId,employeeType,department,accountEnabled'
        Token                 = $null   # cache, gevuld door Get-GraphAccessToken
    }
    foreach ($key in 'TenantId', 'ClientId', 'UpnSuffix') {
        if (-not $context[$key]) { throw "Graph: '$key' ontbreekt in de config." }
    }
    if (-not $context.CertificatePath -and -not $context.CertificateThumbprint) {
        throw "Graph: 'CertificatePath' of 'CertificateThumbprint' ontbreekt (geen client secret)."
    }

    # Geen GetNewClosure(): dat koppelt de scriptblocks los van de module (private functies onzichtbaar).
    New-AccountProvider -Name 'Graph' -Context $context -NoEffectiveDate `
        -GetState {
            param($Context)
            $filter = [uri]::EscapeDataString("employeeType eq '$($Context.EmployeeType -replace "'", "''")'")
            Invoke-GraphRequest -Context $Context -All -Headers @{ ConsistencyLevel = 'eventual' } `
                -Path "/users?`$filter=$filter&`$count=true&`$top=999&`$select=$($Context.UserSelect)" | ForEach-Object {
                [pscustomobject]@{
                    ExternalId     = "$($_.id)"
                    InternalNumber = "$($_.employeeId)"   # enkel een label op accounts die wij maakten
                    Username       = ($_.userPrincipalName -split '@')[0]
                    ClassCode      = $_.department
                    Enabled        = [bool]$_.accountEnabled
                }
            }
        } `
        -NewAccount {
            param($Context, $Student, $Username, [securestring]$Password, $EffectiveDate, $AccountId)
            $null = $EffectiveDate   # geen betekenis in M365
            $upn = "$Username@$($Context.UpnSuffix)"
            $user = if ($AccountId) { Find-GraphStudentUser -Context $Context -AccountId $AccountId }
            if (-not $user) {
                # Is de naam al bezet, dan enkel overnemen als wij dat account zelf maakten (bv. een run die uitviel).
                $user = Find-GraphStudentUser -Context $Context -UserPrincipalName $upn
                if ($user -and "$($user.employeeId)" -ne $Student.InternalNumber) { throw "Graph: UPN '$upn' bestaat al en is niet gekoppeld aan deze leerling. Er is niets gewijzigd." }
            }

            if (-not $user) {
                # Graph vereist altijd een wachtwoord; zonder startwachtwoord: onbekend wachtwoord en account uit (zoals AD).
                $secret = if ($Password) { $Password } else { New-StudentPassword -Length 24 }
                $body = [ordered]@{
                    accountEnabled    = [bool]$Password
                    displayName       = "$($Student.FirstName) $($Student.LastName)"
                    givenName         = $Student.FirstName
                    surname           = $Student.LastName
                    mailNickname      = $Username
                    userPrincipalName = $upn
                    employeeId        = "$($Student.InternalNumber)"
                    employeeType      = $Context.EmployeeType
                    department        = $Student.ClassCode
                    usageLocation     = $Context.UsageLocation
                    passwordProfile   = @{
                        password                      = ConvertFrom-SecureString $secret -AsPlainText   # enkel op het moment van verzenden
                        forceChangePasswordNextSignIn = $Context.ForcePasswordChange
                    }
                }
                $created = Invoke-GraphRequest -Context $Context -Method Post -Path '/users' -Body $body
                $account = New-AccountResult -ExternalId "$($created.id)" -Username $Username -PasswordSet ([bool]$Password)
                try { Set-GraphStudentClassGroup -Context $Context -UserId $created.id -NewClassCode $Student.ClassCode }
                catch { $_.Exception.Data['Account'] = $account; throw }   # account bestaat al met dit wachtwoord: niet verliezen
                return $account
            }

            # Bestaand account hergebruiken: de gebruikersnaam blijft die van M365. Was het al actief, dan is het in gebruik: wachtwoord niet aanraken.
            # Na uitschrijving is het account uit de klasgroep gehaald: dan geen oude groep.
            $oldClass = if ($user.accountEnabled) { $user.department } else { $null }
            $setPassword = $Password -and -not $user.accountEnabled
            $patch = [ordered]@{}
            if (-not $user.accountEnabled) { $patch.accountEnabled = $true }
            if ($user.department -ne $Student.ClassCode) { $patch.department = $Student.ClassCode }
            if ($setPassword) {
                $patch.passwordProfile = @{
                    password                      = ConvertFrom-SecureString $Password -AsPlainText
                    forceChangePasswordNextSignIn = $Context.ForcePasswordChange
                }
            }
            # Groep vóór department: mislukt de groep, dan herhaalt een volgende run alles.
            Set-GraphStudentClassGroup -Context $Context -UserId $user.id -OldClassCode $oldClass -NewClassCode $Student.ClassCode
            if ($patch.Count) { Invoke-GraphRequest -Context $Context -Method Patch -Path "/users/$($user.id)" -Body $patch | Out-Null }
            New-AccountResult -ExternalId "$($user.id)" -Username ($user.userPrincipalName -split '@')[0] -PasswordSet ([bool]$setPassword)
        } `
        -DisableAccount {
            param($Context, $AccountId)
            $user = Find-GraphStudentUser -Context $Context -AccountId $AccountId -Required
            if ($user.accountEnabled) {
                Invoke-GraphRequest -Context $Context -Method Patch -Path "/users/$($user.id)" -Body @{ accountEnabled = $false } | Out-Null
                if ($Context.RevokeSessions) {
                    Invoke-GraphRequest -Context $Context -Method Post -Path "/users/$($user.id)/revokeSignInSessions" | Out-Null
                }
            }
            # department blijft staan (laatste klas); enkel de klasgroep wordt verlaten.
            Set-GraphStudentClassGroup -Context $Context -UserId $user.id -OldClassCode $user.department
        } `
        -MoveClass {
            param($Context, $AccountId, $ClassCode)
            $user = Find-GraphStudentUser -Context $Context -AccountId $AccountId -Required
            $oldClass = $user.department
            Set-GraphStudentClassGroup -Context $Context -UserId $user.id -OldClassCode $oldClass -NewClassCode $ClassCode   # vóór department, zie NewAccount
            if ($oldClass -ne $ClassCode) {
                Invoke-GraphRequest -Context $Context -Method Patch -Path "/users/$($user.id)" -Body @{ department = $ClassCode } | Out-Null
            }
        } `
        -EnsureClass {
            param($Context, $ClassCode)
            if (-not $Context.ClassGroupFormat) { return }   # klas = department, niets aan te maken
            $name = $Context.ClassGroupFormat -f $ClassCode
            $id = Get-GraphGroupId -Context $Context -Name $name
            if (-not $id) {
                $id = (Invoke-GraphRequest -Context $Context -Method Post -Path '/groups' -Body ([ordered]@{
                            displayName     = $name
                            description     = "Leerlingen klas $ClassCode"
                            mailEnabled     = $false
                            mailNickname    = ($name -replace '[^A-Za-z0-9]', '')
                            securityEnabled = $true
                        })).id
            }
            $id
        }
}
