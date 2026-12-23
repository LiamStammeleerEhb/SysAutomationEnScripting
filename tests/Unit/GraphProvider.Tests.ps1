BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeGraph.ps1"

    $script:settings = @{
        Enabled = $true; TenantId = 'tenant-1'; ClientId = 'client-1'; UpnSuffix = 'school.be'
        CertificatePath = '/nergens/app.pfx'; ClassGroupFormat = 'LL-{0}'
    }
    $script:student = New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1AA'
    $script:pw = ConvertTo-SecureString 'Start1234!' -AsPlainText -Force

    # Zelfondertekend testcertificaat, enkel in geheugen/TestDrive.
    function New-TestCertificate {
        $rsa = [Security.Cryptography.RSA]::Create(2048)
        $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=Leerlingenbeheer-test', $rsa,
            [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-5), [DateTimeOffset]::UtcNow.AddDays(1))
    }
    function ConvertFrom-Base64Url([string]$Text) {
        $s = $Text.Replace('-', '+').Replace('_', '/')
        [Convert]::FromBase64String($s.PadRight($s.Length + (4 - $s.Length % 4) % 4, '='))
    }
    function New-HttpError([int]$Status, [int]$RetryAfter, [string]$Json) {
        $response = [Net.Http.HttpResponseMessage]::new($Status)
        if ($RetryAfter) { $response.Headers.RetryAfter = [Net.Http.Headers.RetryConditionHeaderValue]::new([timespan]::FromSeconds($RetryAfter)) }
        $record = [Management.Automation.ErrorRecord]::new(
            [Microsoft.PowerShell.Commands.HttpResponseException]::new("HTTP $Status", $response), 'Http', 'InvalidOperation', $null)
        if ($Json) { $record.ErrorDetails = [Management.Automation.ErrorDetails]::new($Json) }
        $record
    }
}

Describe 'New-GraphProvider' {
    Context 'Configuratie' {
        It 'vereist <_>' -ForEach 'TenantId', 'ClientId', 'UpnSuffix' {
            $s = $settings.Clone(); $s.Remove($_)
            { New-GraphProvider -Settings $s } | Should -Throw "*$_*"
        }

        It 'vereist een certificaat (geen client secret)' {
            $s = $settings.Clone(); $s.Remove('CertificatePath')
            { New-GraphProvider -Settings $s } | Should -Throw '*Certificate*'
        }

        It 'heeft standaardwaarden' {
            $c = (New-GraphProvider -Settings $settings).Context
            $c.UsageLocation | Should -Be 'BE'
            $c.EmployeeType | Should -Be 'Leerling'
            $c.ForcePasswordChange | Should -BeTrue
            $c.RevokeSessions | Should -BeTrue
            $c.GraphScope | Should -Be 'https://graph.microsoft.com/.default'
        }

        It 'leest tenant, client en certificaatwachtwoord uit omgevingsvariabelen' {
            $env:LB_GRAPH_TENANTID = 'env-tenant'; $env:LB_GRAPH_CERTPASSWORD = 'geheim'
            try {
                $s = $settings.Clone(); $s.Remove('TenantId')
                $c = (New-GraphProvider -Settings $s).Context
                $c.TenantId | Should -Be 'env-tenant'
                $c.CertificatePassword | Should -BeOfType [securestring]
            }
            finally { Remove-Item env:LB_GRAPH_TENANTID, env:LB_GRAPH_CERTPASSWORD }
        }

        It 'wordt opgepikt door Initialize-AccountProvider' {
            $providers = @(Initialize-AccountProvider -Config @{ Providers = @{ Graph = $settings } })
            $providers.Name | Should -Be 'Graph'
        }
    }

    Context 'Operaties' {
        BeforeEach {
            $script:g = New-FakeGraph
            Mock -ModuleName Leerlingenbeheer Invoke-GraphRequest { Invoke-FakeGraph $g $Method $Path $Body }
            Mock -ModuleName Leerlingenbeheer Start-Sleep { }
            $script:p = New-GraphProvider -Settings $settings
            $script:g1 = Add-FakeGraphGroup $g 'LL-1AA'
            $script:g2 = Add-FakeGraphGroup $g 'LL-2AA'
        }

        It 'GetState mapt employeeId, UPN, department en accountEnabled' {
            Add-FakeGraphUser $g -Upn 'a.b@school.be' -EmployeeId '1001' -Department '1AA' | Out-Null
            Add-FakeGraphUser $g -Upn 'c.d@school.be' -EmployeeId '1002' -Department '2AA' -Enabled $false | Out-Null
            Add-FakeGraphUser $g -Upn 'leerkracht@school.be' -EmployeeId '9' -EmployeeType 'Personeel' | Out-Null

            $state = (Invoke-ProviderOperation $p GetState).Output
            $state.InternalNumber | Should -Be @('1001', '1002')
            $state[0].Username | Should -Be 'a.b'
            $state[0].ClassCode | Should -Be '1AA'
            $state[1].Enabled | Should -BeFalse
            $g.Calls[0].Path | Should -Match 'employeeType%20eq%20%27Leerling%27'
        }

        It 'GetState negeert leerlingen zonder employeeId met een waarschuwing' {
            Add-FakeGraphUser $g -Upn 'x@school.be' -EmployeeId '' | Out-Null
            (Invoke-ProviderOperation $p GetState -WarningVariable warn -WarningAction SilentlyContinue).Output | Should -BeNullOrEmpty
            $warn | Should -Match 'x@school.be'
        }

        It 'NewAccount maakt het account aan en zet het in de klasgroep' {
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $pw
            $r.Status | Should -Be 'Succeeded'
            $r.Output.Username | Should -Be 'emile.dubois'

            $post = $g.Calls | Where-Object { $_.Method -eq 'Post' -and $_.Path -eq '/users' }
            $post.Body.userPrincipalName | Should -Be 'emile.dubois@school.be'
            $post.Body.employeeId | Should -Be '1001'
            $post.Body.department | Should -Be '1AA'
            $post.Body.accountEnabled | Should -BeTrue
            $post.Body.usageLocation | Should -Be 'BE'
            $post.Body.passwordProfile.password | Should -Be 'Start1234!'
            $post.Body.passwordProfile.forceChangePasswordNextSignIn | Should -BeTrue
            $g1.Members | Should -Contain $g.Users[0].id
        }

        It 'NewAccount zonder startwachtwoord maakt een uitgeschakeld account' {
            (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $null).Status | Should -Be 'Succeeded'
            $g.Users[0].accountEnabled | Should -BeFalse
        }

        It 'NewAccount weigert een bestaande UPN van een andere leerling' {
            Add-FakeGraphUser $g -Upn 'emile.dubois@school.be' -EmployeeId '2002' | Out-Null
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $pw
            $r.Status | Should -Be 'Failed'
            $r.Error | Should -Match '2002'
        }

        It 'NewAccount heractiveert een bestaand account (idempotent)' {
            $u = Add-FakeGraphUser $g -Upn 'emile.d@school.be' -EmployeeId '1001' -Department '2AA' -Enabled $false
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $pw
            $r.Output.Username | Should -Be 'emile.d'
            $u.accountEnabled | Should -BeTrue
            $u.department | Should -Be '1AA'
            $g1.Members | Should -Contain $u.id
            ($g.Calls | Where-Object { $_.Method -eq 'Post' -and $_.Path -eq '/users' }) | Should -BeNullOrEmpty

            # Tweede keer: niets meer te wijzigen, geen fout.
            (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $null).Status | Should -Be 'Succeeded'
        }

        It 'DisableAccount schakelt uit, trekt sessies in en verlaat de klasgroep' {
            $u = Add-FakeGraphUser $g -Upn 'a@school.be' -EmployeeId '1001' -Department '1AA'
            $g1.Members.Add($u.id)
            (Invoke-ProviderOperation $p DisableAccount -ArgumentList '1001').Status | Should -Be 'Succeeded'
            $u.accountEnabled | Should -BeFalse
            $u.department | Should -Be '1AA'
            $g1.Members | Should -Not -Contain $u.id
            $g.Calls.Path | Should -Contain "/users/$($u.id)/revokeSignInSessions"
        }

        It 'DisableAccount faalt voor een onbekend internnummer' {
            (Invoke-ProviderOperation $p DisableAccount -ArgumentList '404').Error | Should -Match 'geen account'
        }

        It 'MoveClass past department en klasgroepen aan' {
            $u = Add-FakeGraphUser $g -Upn 'a@school.be' -EmployeeId '1001' -Department '1AA'
            $g1.Members.Add($u.id)
            (Invoke-ProviderOperation $p MoveClass -ArgumentList '1001', '2AA').Status | Should -Be 'Succeeded'
            $u.department | Should -Be '2AA'
            $g1.Members | Should -Not -Contain $u.id
            $g2.Members | Should -Contain $u.id
        }

        It 'MoveClass faalt als de klasgroep niet bestaat' {
            Add-FakeGraphUser $g -Upn 'a@school.be' -EmployeeId '1001' -Department '1AA' | Out-Null
            (Invoke-ProviderOperation $p MoveClass -ArgumentList '1001', '3ZZ').Error | Should -Match 'LL-3ZZ'
        }

        It 'MoveClass zonder ClassGroupFormat wijzigt enkel department' {
            $s = $settings.Clone(); $s.Remove('ClassGroupFormat')
            $p2 = New-GraphProvider -Settings $s
            $u = Add-FakeGraphUser $g -Upn 'a@school.be' -EmployeeId '1001' -Department '1AA'
            (Invoke-ProviderOperation $p2 MoveClass -ArgumentList '1001', '3ZZ').Status | Should -Be 'Succeeded'
            $u.department | Should -Be '3ZZ'
            ($g.Calls | Where-Object Path -Like '/groups*') | Should -BeNullOrEmpty
        }

        It 'EnsureClass maakt de klasgroep één keer aan' {
            (Invoke-ProviderOperation $p EnsureClass -ArgumentList '3AA').Status | Should -Be 'Succeeded'
            (Invoke-ProviderOperation $p EnsureClass -ArgumentList '3AA').Status | Should -Be 'Succeeded'
            @($g.Groups | Where-Object displayName -EQ 'LL-3AA').Count | Should -Be 1
            ($g.Calls | Where-Object { $_.Method -eq 'Post' -and $_.Path -eq '/groups' }).Body.securityEnabled | Should -BeTrue
        }

        It 'wijzigt niets met -WhatIf' {
            Add-FakeGraphUser $g -Upn 'a@school.be' -EmployeeId '1001' -Department '1AA' | Out-Null
            Invoke-ProviderOperation $p MoveClass -ArgumentList '1001', '2AA' -WhatIf | Out-Null
            $g.Calls.Count | Should -Be 0
        }
    }
}

Describe 'Invoke-GraphRequest' {
    BeforeEach {
        Mock -ModuleName Leerlingenbeheer Get-GraphAccessToken { ConvertTo-SecureString 'tok' -AsPlainText -Force }
        Mock -ModuleName Leerlingenbeheer Start-Sleep { }
        $script:ctx = @{ GraphUrl = 'https://graph.microsoft.com/v1.0'; MaxRetries = 2 }
    }

    It 'volgt @odata.nextLink met -All' {
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod {
            [pscustomobject]@{ value = @(1, 2); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/users?$skiptoken=x' }
        } -ParameterFilter { $Uri -notmatch 'skiptoken' }
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod { [pscustomobject]@{ value = @(3) } } -ParameterFilter { $Uri -match 'skiptoken' }

        InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } {
            Invoke-GraphRequest -Context $ctx -Path '/users' -All
        } | Should -Be @(1, 2, 3)
    }

    It 'stuurt de body als JSON met bearer-token' {
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod { }
        InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } {
            Invoke-GraphRequest -Context $ctx -Method Patch -Path '/users/1' -Body @{ department = '1AA' }
        }
        Should -Invoke -ModuleName Leerlingenbeheer Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'Patch' -and $Uri -eq 'https://graph.microsoft.com/v1.0/users/1' -and $Authentication -eq 'Bearer' -and
            [Text.Encoding]::UTF8.GetString($Body) -eq '{"department":"1AA"}'
        }
    }

    It 'wacht Retry-After af bij 429 en probeert opnieuw' {
        $script:calls = 0
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod {
            $script:calls++
            if ($script:calls -eq 1) { throw (New-HttpError 429 7) }
            [pscustomobject]@{ ok = $true }
        }
        (InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } { Invoke-GraphRequest -Context $ctx -Path '/users/1' }).ok | Should -BeTrue
        Should -Invoke -ModuleName Leerlingenbeheer Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 7 }
    }

    It 'geeft op na MaxRetries' {
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod { throw (New-HttpError 503) }
        { InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } { Invoke-GraphRequest -Context $ctx -Path '/users' } } |
            Should -Throw '*503*'
        Should -Invoke -ModuleName Leerlingenbeheer Invoke-RestMethod -Times 3 -Exactly
    }

    It 'vernieuwt het token één keer bij 401' {
        $script:calls = 0
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod {
            $script:calls++
            if ($script:calls -eq 1) { throw (New-HttpError 401) }
            [pscustomobject]@{ ok = $true }
        }
        (InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } { Invoke-GraphRequest -Context $ctx -Path '/me' }).ok | Should -BeTrue
        Should -Invoke -ModuleName Leerlingenbeheer Get-GraphAccessToken -ParameterFilter { $Refresh } -Times 1 -Exactly
    }

    It 'zet Graph-foutcode en statuscode in de exception' {
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod {
            throw (New-HttpError 400 0 '{"error":{"code":"Request_BadRequest","message":"UPN bestaat al"}}')
        }
        $err = InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } {
            try { Invoke-GraphRequest -Context $ctx -Method Post -Path '/users?x=geheim'; $null } catch { $_.Exception }
        }
        $err.Message | Should -Match 'Request_BadRequest - UPN bestaat al'
        $err.Message | Should -Not -Match 'geheim'
        $err.Data['StatusCode'] | Should -Be 400
    }
}

Describe 'Graph-authenticatie' {
    BeforeAll {
        $script:cert = New-TestCertificate
    }

    It 'New-GraphClientAssertion maakt een geldige RS256-JWT' {
        $jwt = InModuleScope Leerlingenbeheer -Parameters @{ cert = $cert } {
            New-GraphClientAssertion -Certificate $cert -ClientId 'client-1' -Audience 'https://login/t/oauth2/v2.0/token'
        }
        $parts = $jwt.Split('.')
        $parts.Count | Should -Be 3
        $header = [Text.Encoding]::UTF8.GetString((ConvertFrom-Base64Url $parts[0])) | ConvertFrom-Json
        $payload = [Text.Encoding]::UTF8.GetString((ConvertFrom-Base64Url $parts[1])) | ConvertFrom-Json
        $header.alg | Should -Be 'RS256'
        ConvertFrom-Base64Url $header.x5t | Should -Be $cert.GetCertHash()
        $payload.aud | Should -Be 'https://login/t/oauth2/v2.0/token'
        $payload.iss | Should -Be 'client-1'
        $payload.sub | Should -Be 'client-1'
        ($payload.exp - $payload.nbf) | Should -Be 600

        [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($cert).VerifyData([Text.Encoding]::ASCII.GetBytes("$($parts[0]).$($parts[1])"), (ConvertFrom-Base64Url $parts[2]),
            [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1) | Should -BeTrue
    }

    It 'Get-GraphCertificate laadt een pfx met wachtwoord' {
        $path = Join-Path $TestDrive 'app.pfx'
        [IO.File]::WriteAllBytes($path, $cert.Export('Pfx', 'pfx-pw'))
        $loaded = InModuleScope Leerlingenbeheer -Parameters @{ path = $path } {
            Get-GraphCertificate -Context @{ CertificatePath = $path; CertificatePassword = (ConvertTo-SecureString 'pfx-pw' -AsPlainText -Force) }
        }
        $loaded.HasPrivateKey | Should -BeTrue
        $loaded.Thumbprint | Should -Be $cert.Thumbprint
    }

    It 'Get-GraphCertificate faalt zonder bestand' {
        { InModuleScope Leerlingenbeheer { Get-GraphCertificate -Context @{ CertificatePath = '/nergens.pfx' } } } | Should -Throw '*niet gevonden*'
    }

    It 'Get-GraphAccessToken vraagt een token aan met client assertion en cachet het' {
        Mock -ModuleName Leerlingenbeheer Get-GraphCertificate { $cert }
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod { [pscustomobject]@{ access_token = 'abc'; expires_in = 3600 } }
        $ctx = @{ TenantId = 't1'; ClientId = 'c1'; AuthorityUrl = 'https://login.microsoftonline.com'; GraphScope = 'https://graph.microsoft.com/.default' }

        $token = InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } {
            Get-GraphAccessToken -Context $ctx
            Get-GraphAccessToken -Context $ctx
        }
        ConvertFrom-SecureString $token[1] -AsPlainText | Should -Be 'abc'
        Should -Invoke -ModuleName Leerlingenbeheer Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
            $Uri -eq 'https://login.microsoftonline.com/t1/oauth2/v2.0/token' -and $Body.grant_type -eq 'client_credentials' -and
            $Body.client_assertion_type -match 'jwt-bearer' -and $Body.client_assertion -and $Body.scope -eq 'https://graph.microsoft.com/.default'
        }

        InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } { Get-GraphAccessToken -Context $ctx -Refresh } | Out-Null
        Should -Invoke -ModuleName Leerlingenbeheer Invoke-RestMethod -Times 2 -Exactly
    }

    It 'Get-GraphAccessToken geeft een duidelijke fout' {
        Mock -ModuleName Leerlingenbeheer Get-GraphCertificate { $cert }
        Mock -ModuleName Leerlingenbeheer Invoke-RestMethod { throw (New-HttpError 401 0 '{"error":"invalid_client","error_description":"AADSTS700027"}') }
        $ctx = @{ TenantId = 't1'; ClientId = 'c1'; AuthorityUrl = 'https://login.microsoftonline.com'; GraphScope = 'x' }
        { InModuleScope Leerlingenbeheer -Parameters @{ ctx = $ctx } { Get-GraphAccessToken -Context $ctx } } | Should -Throw '*AADSTS700027*'
    }
}
