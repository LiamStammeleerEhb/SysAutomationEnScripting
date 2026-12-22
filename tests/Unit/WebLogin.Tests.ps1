# Sessies, rollen en gebruikerspagina van de webinterface, zonder Pode. De server zelf: tests/Integration/WebLogin.Tests.ps1.
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    Import-Module "$PSScriptRoot/../../web/WebLogic.psm1", "$PSScriptRoot/../../web/WebPage.psm1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
    function ConvertFrom-Secret([securestring]$Secret) { [Net.NetworkCredential]::new('', $Secret).Password }
}

Describe 'Webinterface: login en rollen' {
    BeforeEach {
        $dir = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $dir | Out-Null
        $configPath = Join-Path $dir 'school.psd1'
        "@{ SchoolName = 'Test'; Providers = @{ Fake = @{ Enabled = `$true } }; ClassProgression = @{ '1AA' = @('2AA', '2AB'); '1AB' = '2AB' } }" | Set-Content $configPath
        $db = Join-Path $dir 'state.sqlite'
        $web = Initialize-WebContext -ConfigPath $configPath -DatabasePath $db -OutputPath (Join-Path $dir 'out')
        $secret = ConvertTo-WebSecret 'Juist-paard-batterij'
        $admin = New-WebUser -Database $db -Username beheer -DisplayName '<b>Beheer</b>' -Role Beheerder -Password $secret
        $staff = New-WebUser -Database $db -Username medewerker -Role Medewerker -Password $secret
        $script:fake = New-FakeProvider -Name 'Fake'
        Mock Initialize-AccountProvider -ModuleName WebLogic { $script:fake }
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } {
            foreach ($id in '1001', '1002') { Set-StateStudent -Database $db -Student (New-Student -InternalNumber $id -FirstName A -LastName "B$id" -ClassCode 1AA) }
        }
    }

    It 'aanmelden geeft een nieuw sessie-ID en token; het oude ID werkt niet meer' {
        $anonymous = New-WebSession -Context $web
        Connect-WebSession -Context $web -Session $anonymous -Username beheer -Password (ConvertTo-WebSecret 'fout') | Should -BeNullOrEmpty
        (Get-WebSession -Context $web -Id $anonymous.Id).User | Should -BeNullOrEmpty
        $session = Connect-WebSession -Context $web -Session $anonymous -Username beheer -Password $secret
        $session.Id | Should -Not -Be $anonymous.Id
        $session.Token | Should -Not -Be $anonymous.Token
        $session.Id.Length | Should -Be 64
        Get-WebSession -Context $web -Id $anonymous.Id | Should -BeNullOrEmpty
        (Get-WebSession -Context $web -Id $session.Id).User.Username | Should -Be 'beheer'
        foreach ($id in '', $null, 'x') { Get-WebSession -Context $web -Id $id | Should -BeNullOrEmpty }
    }

    It 'cookie: HttpOnly en SameSite=Strict; afmelden wist het' {
        $session = New-WebSession -Context $web -User $admin
        Get-WebCookie -Context $web -Session $session | Should -Be "leerlingenbeheer-8090=$($session.Id); Path=/; HttpOnly; SameSite=Strict"
        Get-WebCookie -Context $web | Should -Match '=; .*Max-Age=0'
        Remove-WebSession -Context $web -Session $session
        Get-WebSession -Context $web -Id $session.Id | Should -BeNullOrEmpty
    }

    It 'sessie vervalt na 30 minuten zonder activiteit; activiteit verlengt' {
        $session = New-WebSession -Context $web -User $admin
        $web.Sessions[$session.Id].LastSeen = [datetime]::UtcNow.AddMinutes(-29)
        Get-WebSession -Context $web -Id $session.Id | Should -Not -BeNullOrEmpty
        $web.Sessions[$session.Id].LastSeen | Should -BeGreaterThan ([datetime]::UtcNow.AddMinutes(-1))
        $web.Sessions[$session.Id].LastSeen = [datetime]::UtcNow.AddMinutes(-31)
        Get-WebSession -Context $web -Id $session.Id | Should -BeNullOrEmpty
        $web.Sessions.Count | Should -Be 0
    }

    It 'ruimt verlopen sessies op en begrenst sessies zonder login' {
        $session = New-WebSession -Context $web -User $admin
        InModuleScope WebLogic { $script:MaxAnonymous = 3 }
        try { foreach ($i in 1..5) { New-WebSession -Context $web | Out-Null } }
        finally { InModuleScope WebLogic { $script:MaxAnonymous = 1000 } }
        $web.Sessions.Count | Should -Be 4
        Get-WebSession -Context $web -Id $session.Id | Should -Not -BeNullOrEmpty
        foreach ($s in $web.Sessions.Values) { $s.LastSeen = [datetime]::UtcNow.AddHours(-1) }
        New-WebSession -Context $web | Out-Null
        $web.Sessions.Count | Should -Be 1
    }

    It 'deactiveren en een nieuw wachtwoord beëindigen de sessie, een andere rol geldt meteen' {
        $session = New-WebSession -Context $web -User $staff
        Set-WebUser -Database $db -Id $staff.Id -Role Beheerder
        (Get-WebSession -Context $web -Id $session.Id).User.Role | Should -Be 'Beheerder'
        Set-WebUser -Database $db -Id $staff.Id -Active $false
        # Ook als er tussen deactiveren en activeren geen aanvraag was.
        Set-WebUser -Database $db -Id $staff.Id -Active $true
        Get-WebSession -Context $web -Id $session.Id | Should -BeNullOrEmpty
        $session = New-WebSession -Context $web -User (Get-WebUser -Database $db -Id $staff.Id)
        Set-WebUserPassword -Database $db -Id $staff.Id | Out-Null
        Get-WebSession -Context $web -Id $session.Id | Should -BeNullOrEmpty
    }

    It 'toegang: anoniem enkel login en stijl, onbekende routes enkel voor een beheerder' {
        $as = { param($User) @{ User = $User } }
        foreach ($path in '/login', '/style.css', '/setup') { Get-WebAccess -Session $null -Method get -Path $path | Should -Be 'Allow' }
        Get-WebAccess -Session $null -Method post -Path '/setup' | Should -Be 'Allow'
        foreach ($path in '/', '/login/x', '/style.css/x', '/xlogin', '/import', '/nieuw', '/setup/x') {
            Get-WebAccess -Session $null -Method get -Path $path | Should -Be 'Login'
            Get-WebAccess -Session (& $as $null) -Method post -Path $path | Should -Be 'Login'
        }
        foreach ($path in '/import', '/jaarovergang', '/jaarovergang/keuzes', '/gebruikers', '/nieuw', '/plan/a/b', '/leerlingen/import') {
            foreach ($method in 'get', 'post') {
                Get-WebAccess -Session (& $as $staff) -Method $method -Path $path | Should -Be 'Forbidden'
                Get-WebAccess -Session (& $as $admin) -Method $method -Path $path | Should -Be 'Allow'
            }
        }
        foreach ($path in '/', '/leerlingen', '/leerling', '/leerlingen/toevoegen', '/plan/abc', '/runs', '/runs/abc', '/wachtwoord') { Get-WebAccess -Session (& $as $staff) -Method get -Path $path | Should -Be 'Allow' }
        Get-WebAccess -Session (& $as ([pscustomobject]@{ Role = 'Iets'; MustChangePassword = $false })) -Method get -Path '/' | Should -Be 'Forbidden'
    }

    It 'een tijdelijk wachtwoord laat enkel wijzigen en afmelden toe, ook voor een beheerder' {
        $session = @{ User = New-WebUser -Database $db -Username nieuw -Role Beheerder }
        foreach ($path in '/', '/import', '/gebruikers', '/runs') { Get-WebAccess -Session $session -Method get -Path $path | Should -Be 'Password' }
        Get-WebAccess -Session $session -Method post -Path '/wachtwoord' | Should -Be 'Allow'
        Get-WebAccess -Session $session -Method post -Path '/uitloggen' | Should -Be 'Allow'
    }

    It 'terug na aanmelden enkel naar een eigen pad (<Url>)' -ForEach @(
        @{ Url = '/leerlingen?zoek=chlo%C3%A9&klas=1AA'; Ok = $true }, @{ Url = '/runs/abc'; Ok = $true }, @{ Url = ''; Ok = $false }, @{ Url = $null; Ok = $false }
        @{ Url = '//evil.test'; Ok = $false }, @{ Url = '/\evil.test'; Ok = $false }, @{ Url = 'https://evil.test'; Ok = $false }, @{ Url = 'evil.test'; Ok = $false }
        @{ Url = "/`t/evil.test"; Ok = $false }, @{ Url = "/x`r`nSet-Cookie: a=b"; Ok = $false }, @{ Url = "/x`n"; Ok = $false }, @{ Url = 'javascript:alert(1)'; Ok = $false }
        @{ Url = '/login'; Ok = $false }, @{ Url = '/uitloggen'; Ok = $false }, @{ Url = '/setup'; Ok = $false }
    ) { Get-WebReturnUrl -Url $Url | Should -Be $(if ($Ok) { $Url } else { '/' }) }

    It 'eigen wachtwoord wijzigen: huidig nodig, andere sessies stoppen, zelfde blokkering' {
        $one = New-WebSession -Context $web -User $staff
        $two = New-WebSession -Context $web -User $staff
        $new = ConvertTo-WebSecret 'Een-heel-nieuw-wachtwoord'
        $wrong = ConvertTo-WebSecret 'Fout-paard-batterij'
        $common = @{ Context = $web; Session = $one }
        { Set-WebOwnPassword @common -Current $wrong -New $new -Repeat $new } | Should -Throw '*huidige wachtwoord klopt niet*'
        { Set-WebOwnPassword @common -Current $secret -New $new -Repeat $wrong } | Should -Throw '*niet gelijk*'
        { Set-WebOwnPassword @common -Current $secret -New $secret -Repeat $secret } | Should -Throw '*ander wachtwoord*'
        $short = ConvertTo-WebSecret 'kort'
        { Set-WebOwnPassword @common -Current $secret -New $short -Repeat $short } | Should -Throw '*12 tekens*'
        $session = Set-WebOwnPassword @common -Current $secret -New $new -Repeat $new
        foreach ($old in $one, $two) { Get-WebSession -Context $web -Id $old.Id | Should -BeNullOrEmpty }
        (Get-WebSession -Context $web -Id $session.Id).User.MustChangePassword | Should -BeFalse
        foreach ($i in 1..5) { try { Set-WebOwnPassword -Context $web -Session $session -Current $wrong -New $secret -Repeat $secret } catch { $null = $_ } }
        (Get-WebUser -Database $db -Id $staff.Id).Locked | Should -BeTrue
    }

    It 'medewerker: enkel eigen plannen voor één leerling, zien en goedkeuren' {
        $own = Add-WebStudentPlan -Context $web -User $staff -Action Move -InternalNumber 1001 -ClassCode 1AB
        $other = Add-WebStudentPlan -Context $web -User $admin -Action Leave -InternalNumber 1002
        $import = Add-WebPlan -Context $web -User $admin -Kind Import -Upload @{ InputPath = @{ FileName = 'l.csv'; Bytes = [Text.Encoding]::UTF8.GetBytes("Internnummer;Voornaam;Naam;Klas`n1001;A;B;1AA") } }
        Get-WebPlan -Context $web -Id $own -User $staff | Should -Not -BeNullOrEmpty
        foreach ($id in $other, $import) {
            Get-WebPlan -Context $web -Id $id -User $staff | Should -BeNullOrEmpty
            Approve-WebPlan -Context $web -Id $id -User $staff | Should -BeFalse
            $web.Plans[$id].Status | Should -Be 'Open'
        }
        # Wie intussen geen beheerder meer is, houdt geen recht op zijn oude importplan.
        $web.Plans[$import].OwnerId = $staff.Id
        Get-WebPlan -Context $web -Id $import -User $staff | Should -BeNullOrEmpty
        Get-WebPlan -Context $web -Id $own -User $admin | Should -Not -BeNullOrEmpty
        Approve-WebPlan -Context $web -Id $own -User $staff | Should -BeTrue
        Invoke-WebPlan -Context $web -Id $own
        (Get-StateRun -Database $db -Last 1).Initiator | Should -Be 'medewerker'
    }

    It 'medewerker: geen import, jaarovergang, klaskeuze of gebruikers, ook niet rechtstreeks' {
        { Add-WebPlan -Context $web -User $staff -Kind Import } | Should -Throw '*Enkel een beheerder*'
        { Add-WebPlan -Context $web -User $staff -Kind JaarOvergang -EffectiveDate '2027-09-01' } | Should -Throw '*Enkel een beheerder*'
        { Add-WebStudentPlan -Context $web -User $staff -Action Choice -Choice @{ '1001' = '2AA' } } | Should -Throw '*Enkel een beheerder*'
        { Invoke-WebUserAction -Context $web -User $staff -Form @{ actie = 'rol'; id = "$($staff.Id)"; rol = 'Beheerder' } } | Should -Throw '*Enkel een beheerder*'
        (Get-WebUser -Database $db -Id $staff.Id).Role | Should -Be 'Medewerker'
    }

    It 'gebruikersacties: toevoegen, rol, wachtwoord, (de)activeren, ontgrendelen' {
        $act = { param($Form) Invoke-WebUserAction -Context $web -User $admin -Form $Form }
        $new = & $act @{ actie = 'toevoegen'; gebruikersnaam = 'nieuw'; naam = ''; rol = 'Medewerker' }
        $new.TemporaryPassword | Should -BeOfType securestring
        $new.MustChangePassword | Should -BeTrue
        $id = "$($new.Id)"
        & $act @{ actie = 'rol'; id = $id; rol = 'Beheerder' } | Should -BeNullOrEmpty
        & $act @{ actie = 'deactiveren'; id = $id } | Should -BeNullOrEmpty
        (Get-WebUser -Database $db -Id $id).Active | Should -BeFalse
        & $act @{ actie = 'activeren'; id = $id } | Should -BeNullOrEmpty
        & $act @{ actie = 'ontgrendelen'; id = $id } | Should -BeNullOrEmpty
        (& $act @{ actie = 'wachtwoord'; id = $id }).TemporaryPassword | Should -BeOfType securestring
        { & $act @{ actie = 'wachtwoord'; id = "$($admin.Id)" } } | Should -Throw '*eigen wachtwoord*'
        { & $act @{ actie = 'rol'; id = $id; rol = 'Baas' } } | Should -Throw '*Kies een rol*'
        { & $act @{ actie = 'onzin'; id = $id } } | Should -Throw '*Onbekende actie*'
        & $act @{ actie = 'wijzigen'; id = $id; rol = 'Medewerker'; naam = 'Nieuwe naam' } | Should -BeNullOrEmpty
        $edited = Get-WebUser -Database $db -Id $id
        $edited.DisplayName | Should -Be 'Nieuwe naam'
        $edited.Role | Should -Be 'Medewerker'
        & $act @{ actie = 'rol'; id = $id; rol = 'Medewerker'; naam = '' }
        (Get-WebUser -Database $db -Id $id).DisplayName | Should -Be 'Nieuwe naam' -Because 'Rol wijzigen raakt de naam niet'
        { & $act @{ actie = 'wijzigen'; id = $id; rol = 'Baas'; naam = 'x' } } | Should -Throw '*Kies een rol*'
        { & $act @{ actie = 'verwijderen'; id = "$($admin.Id)" } } | Should -Throw '*jezelf*'
        { Invoke-WebUserAction -Context $web -User $staff -Form @{ actie = 'verwijderen'; id = $id } } | Should -Throw '*Enkel een beheerder*'
        { & $act @{ actie = 'deactiveren'; id = 'x' } } | Should -Throw '*bestaat niet*'
        & $act @{ actie = 'deactiveren'; id = $id }
        { & $act @{ actie = 'deactiveren'; id = "$($admin.Id)" } } | Should -Throw '*laatste actieve beheerder*'
    }

    It 'pagina''s: menu per rol, gecodeerde namen, tijdelijk wachtwoord enkel op de ene pagina' {
        $adminSession = New-WebSession -Context $web -User $admin
        $staffSession = New-WebSession -Context $web -User $staff
        $overview = Get-WebOverview -Context $web
        $page = ConvertTo-WebOverviewPage -Session $adminSession -Overview $overview
        $page | Should -Match '(?s)class="account-menu">.*href="/gebruikers">Gebruikers</a>.*href="/wachtwoord"'
        [regex]::Match($page, '(?s)<nav.*?</nav>').Value | Should -Not -Match '/gebruikers'
        ConvertTo-WebUserPage -Session $adminSession | Should -Match '(?s)<details class="account current">.*href="/gebruikers" aria-current="page"'
        $temporary = New-WebUser -Database $db -Username tijdelijk -Role Beheerder
        ConvertTo-WebPasswordPage -Session (New-WebSession -Context $web -User $temporary) | Should -Not -Match 'href="/gebruikers"'
        $page | Should -Match '<summary aria-label="Account van &lt;b&gt;Beheer&lt;/b&gt;">&lt;b&gt;Beheer&lt;/b&gt;</summary>'
        $page | Should -Match '<strong>&lt;b&gt;Beheer&lt;/b&gt;</strong><span class="muted">Beheerder</span>'
        $page | Should -Match 'href="/leerlingen" data-label="Leerlingen">'
        $page | Should -Match 'action="/uitloggen"'
        $page | Should -Not -Match "<b>Beheer|$($adminSession.Id)"
        ConvertTo-WebOverviewPage -Session $staffSession -Overview $overview | Should -Not -Match 'href="/(import|jaarovergang|gebruikers|extensies)"'

        $changed = Invoke-WebUserAction -Context $web -User $admin -Form @{ actie = 'wachtwoord'; id = "$($staff.Id)" }
        $encoded = [regex]::Escape([Net.WebUtility]::HtmlEncode((ConvertFrom-Secret $changed.TemporaryPassword)))
        $users = @(Get-WebUser -Database $db)
        ConvertTo-WebUserPage -Session $adminSession -User $users -Changed $changed | Should -Match $encoded
        $gone = New-WebUser -Database $db -Username weg -Role Medewerker
        Set-WebUser -Database $db -Id $gone.Id -Active $false
        $list = ConvertTo-WebUserPage -Session $adminSession -User @(Get-WebUser -Database $db)
        $list | Should -Match 'value="wijzigen"'
        ([regex]::Matches($list, 'value="verwijderen"')).Count | Should -Be 1 -Because 'enkel de inactieve gebruiker zonder runs'
        $list | Should -Match 'Gebruiker <strong>weg</strong> definitief verwijderen'
        $page = ConvertTo-WebUserPage -Session $adminSession -User $users -Form @{ naam = '"><img src=x>' } -Exception ([Exception]::new('<img src=x>'))
        $page | Should -Not -Match "$encoded|pbkdf2|<img|<b>Beheer"

        $login = ConvertTo-WebLoginPage -Session (New-WebSession -Context $web) -Username '"><img src=x>' -Failed
        $login | Should -Match 'name="token"'
        $login | Should -Not -Match '<img|href="/leerlingen"'
        $empty = ConvertTo-WebLoginPage -Session (New-WebSession -Context $web) -NoUsers
        $empty | Should -Match 'New-WebUser\.ps1'
        $empty | Should -Not -Match 'type="password"'
        ConvertTo-WebPasswordPage -Session (New-WebSession -Context $web -User $changed) | Should -Match 'tijdelijk'
    }

    It 'schoolnaam uit de config; niets bij een ontbrekende config' {
        Get-WebSchoolName -Context $web | Should -Be 'Test'
        $missing = Initialize-WebContext -ConfigPath (Join-Path $dir 'bestaat-niet.psd1') -DatabasePath $db -OutputPath (Join-Path $dir 'out')
        Get-WebSchoolName -Context $missing | Should -BeNullOrEmpty
    }

    It 'medewerker ziet geen klaskeuze op de leerlingpagina' {
        $id = Add-WebPlan -Context $web -User $admin -Kind JaarOvergang -EffectiveDate '2027-09-01'
        Approve-WebPlan -Context $web -Id $id -User $admin | Should -BeTrue
        Invoke-WebPlan -Context $web -Id $id
        $detail = Get-WebStudent -Context $web -InternalNumber 1001
        ConvertTo-WebStudentPage -Detail $detail -Session (New-WebSession -Context $web -User $admin) | Should -Match 'value="keuze"'
        $page = ConvertTo-WebStudentPage -Detail $detail -Session (New-WebSession -Context $web -User $staff)
        $page | Should -Not -Match 'value="keuze"'
        $page | Should -Match 'value="uitschrijven"'
    }

    It 'runs tonen wie ze startte, of Onbekend' {
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } {
            foreach ($who in '<i>an</i>', '') { Complete-StateRun -Database $db -RunId (Start-StateRun -Database $db -Kind Import -Initiator $who) | Out-Null }
        }
        $runs = @(Get-StateRun -Database $db)
        $list = ConvertTo-WebRunListPage -Run $runs
        $list | Should -Match '<td>&lt;i&gt;an&lt;/i&gt;</td>'
        $list | Should -Match '<td>Onbekend</td>'
        ($runs | ForEach-Object { ConvertTo-WebRunPage -Run $_ }) -join '' | Should -Match 'Gestart door Onbekend op'
    }
}

Describe 'Webinterface: eerste beheerder via /setup' {
    BeforeEach {
        $dir = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $dir | Out-Null
        $db = Join-Path $dir 'state.sqlite'
        $web = Initialize-WebContext -ConfigPath (Join-Path $dir 'school.psd1') -DatabasePath $db -OutputPath (Join-Path $dir 'out')
        $secret = ConvertTo-WebSecret 'Juist-paard-batterij'
        $setup = @{ Context = $web; Username = 'eerste'; DisplayName = 'Eerste'; Password = $secret; Repeat = $secret }
    }

    It 'open zonder gebruikers; maakt een beheerder met eigen wachtwoord en meldt aan' {
        Get-WebSetupState -Context $web | Should -Be 'Open'
        $anonymous = New-WebSession -Context $web
        $session = Complete-WebSetup @setup -Session $anonymous
        $session.Id | Should -Not -Be $anonymous.Id
        Get-WebSession -Context $web -Id $anonymous.Id | Should -BeNullOrEmpty
        $user = (Get-WebSession -Context $web -Id $session.Id).User
        $user.Role | Should -Be 'Beheerder'
        $user.DisplayName | Should -Be 'Eerste'
        $user.MustChangePassword | Should -BeFalse
        Confirm-WebUserLogin -Database $db -Username eerste -Password $secret | Should -Not -BeNullOrEmpty
        Get-WebSetupState -Context $web | Should -Be 'Done'
    }

    It 'daarna nooit meer, ook niet na een herstart' {
        Complete-WebSetup @setup | Out-Null
        { Complete-WebSetup @setup -Username tweede } | Should -Throw '*al een gebruiker*'
        $restarted = Initialize-WebContext -ConfigPath (Join-Path $dir 'school.psd1') -DatabasePath $db -OutputPath (Join-Path $dir 'out')
        Get-WebSetupState -Context $restarted | Should -Be 'Done'
        { Complete-WebSetup @setup -Context $restarted -Username tweede } | Should -Throw '*al een gebruiker*'
        @(Get-WebUser -Database $db).Count | Should -Be 1
    }

    It 'een niet-actieve gebruiker telt ook: geen tweede setup' {
        $staff = New-WebUser -Database $db -Username oud -Role Medewerker -Password $secret
        Set-WebUser -Database $db -Id $staff.Id -Active $false -Confirm:$false | Out-Null
        (Get-WebUser -Database $db -Id $staff.Id).Active | Should -BeFalse
        Get-WebSetupState -Context $web | Should -Be 'Done'
    }

    It 'venster van 30 minuten na de start' {
        $web.SetupUntil | Should -BeGreaterThan ([datetime]::UtcNow.AddMinutes(29))
        $web.SetupUntil | Should -BeLessOrEqual ([datetime]::UtcNow.AddMinutes(30))
        $web.SetupUntil = [datetime]::UtcNow.AddMinutes(1)
        Get-WebSetupState -Context $web | Should -Be 'Open'
        $web.SetupUntil = [datetime]::UtcNow.AddMinutes(-1)
        Get-WebSetupState -Context $web | Should -Be 'Expired'
        { Complete-WebSetup @setup } | Should -Throw '*30 minuten*'
        Get-WebUser -Database $db | Should -BeNullOrEmpty
    }

    It 'zelfde regels als elders: gelijke wachtwoorden, 12 tekens, geldige naam' {
        { Complete-WebSetup @setup -Repeat (ConvertTo-WebSecret 'Ander-paard-batterij') } | Should -Throw '*niet gelijk*'
        $short = ConvertTo-WebSecret 'kort'
        { Complete-WebSetup @setup -Password $short -Repeat $short } | Should -Throw '*12 tekens*'
        { Complete-WebSetup @setup -Username 'met spatie' } | Should -Throw '*gebruikersnaam*'
        Get-WebSetupState -Context $web | Should -Be 'Open'
    }

    It 'pagina: formulier met token en gecodeerde invoer; na het venster enkel uitleg' {
        $session = New-WebSession -Context $web
        $page = ConvertTo-WebSetupPage -Session $session -MinutesLeft 1 -Username '"><img src=x>' -Exception ([Exception]::new('<img src=x>'))
        $page | Should -Match 'action="/setup"'
        $page | Should -Match 'Nog 1 minuut beschikbaar'
        ConvertTo-WebSetupPage -Session $session -MinutesLeft 27 | Should -Match 'Nog 27 minuten'
        ConvertTo-WebSetupPage -Session $session -SchoolName '<b>School</b>' | Should -Match '<p class="eyebrow">&lt;b&gt;School&lt;/b&gt;</p>'
        ConvertTo-WebSetupPage -Session $session | Should -Not -Match 'eyebrow'
        $page | Should -Match "name=`"token`" value=`"$($session.Token)`""
        $page | Should -Not -Match '<img'
        $expired = ConvertTo-WebSetupPage -Session $session -Expired
        $expired | Should -Match 'New-WebUser\.ps1'
        $expired | Should -Not -Match 'type="password"'
    }
}
