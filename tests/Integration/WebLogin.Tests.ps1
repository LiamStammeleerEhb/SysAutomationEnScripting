# Login, sessies en rollen op de echte server (Pode). Heeft de Smartschool-testapp niet nodig.
BeforeDiscovery {
    # Uit de server zelf gelezen: een nieuwe route wordt vanzelf mee getest.
    $ast = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path "$PSScriptRoot/../../web/server.ps1"), [ref]$null, [ref]$null)
    $commands = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and "$($n.GetCommandName())" -match '^(Add|Use)-Pode\w*(Route|Page|Folder|Verb)' }, $true)
    $routes = foreach ($command in $commands) {
        $binding = [Management.Automation.Language.StaticParameterBinder]::BindCommand($command, $false).BoundParameters
        @{ Command = $command.GetCommandName(); Method = "$($binding['Method'].ConstantValue)"; Route = "$($binding['Path'].ConstantValue)"; Path = "$($binding['Path'].ConstantValue)" -replace ':\w+', 'x' }
    }
}

BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/WebServer.ps1"
    $config = Join-Path $TestDrive 'school.psd1'
    @"
@{
    SchoolName = 'Test'
    ClassProgression = @{ '1AA' = @('2AA', '2AB'); '1AB' = '2AB' }
    Providers = @{ Bibliotheek = @{ Enabled = `$true; Type = 'CsvExport'; Path = '$TestDrive/bibliotheek.csv' } }
}
"@ | Set-Content $config
    $db = Join-Path $TestDrive 'state.sqlite'
    $port = 18092
    $base = "http://127.0.0.1:$port"
    $cookieName = "leerlingenbeheer-$port"
    $log = Join-Path $TestDrive 'server.log'
    $server = Start-WebServer -Port $port -ConfigPath $config -DatabasePath $db -OutputPath (Join-Path $TestDrive 'out') -Log $log
    $emptyLogin = Invoke-WebRequest "$base/login" -MaximumRedirection 0 -SkipHttpErrorCheck -ErrorAction SilentlyContinue   # nog zonder gebruikers

    $adminPassword = New-TestUser -Database $db -Username beheer -Role Beheerder
    $staffPassword = New-TestUser -Database $db -Username medewerker -Role Medewerker
    $otherPassword = New-TestUser -Database $db -Username collega -Role Medewerker
    $admin = Connect-TestUser $base beheer $adminPassword
    $staff = Connect-TestUser $base medewerker $staffPassword

    # Zonder doorverwijzing te volgen: zo is te zien wat de server zelf antwoordt.
    function Invoke-Raw([string]$Path, [string]$Method = 'Get', $Session, [hashtable]$Body) {
        $arguments = @{ Uri = "$base$Path"; Method = $Method; MaximumRedirection = 0; SkipHttpErrorCheck = $true; ErrorAction = 'SilentlyContinue' }
        if ($Session) { $arguments.WebSession = $Session }
        if ($Body) { $arguments.Body = $Body }
        Invoke-WebRequest @arguments
    }
    function Get-Token($Session) { Get-PageToken (Invoke-WebRequest "$base/wachtwoord" -WebSession $Session).Content }
    function Get-SessionId($Session) { $Session.Cookies.GetCookies($base)[$cookieName].Value }
    function New-CookieSession([string]$Id) {
        $s = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        $s.Cookies.Add([Net.Cookie]::new($cookieName, $Id, '/', '127.0.0.1'))
        $s
    }
    function Send-Form([string]$Path, $Session, [hashtable]$Body) { Invoke-Raw $Path Post $Session ($Body + @{ token = Get-Token $Session }) }
    function Get-UserId([string]$Name) { (Get-WebUser -Database $db -Username $Name).Id }
    function Add-Student([string]$Number, $Session) {
        $response = Send-Form '/leerlingen/toevoegen' $Session @{ InternalNumber = 'NIEUW'; FirstName = 'A'; LastName = "B$Number"; ClassCode = '1AA'; BirthDate = '' }
        if ($response.StatusCode -ne 302) { throw "Geen plan ($($response.StatusCode)): $(Get-Content $log, "$log.err" -Raw)" }
        "$($response.Headers.Location)"
    }
    function Wait-Run([string]$Number) {
        foreach ($try in 1..80) { if (Get-StateStudent -Database $db -InternalNumber $Number) { if ((Get-StateRun -Database $db -Last 1).Status -ne 'Running') { return } }; Start-Sleep -Milliseconds 250 }
        throw 'Uitvoering duurt te lang.'
    }
}

AfterAll { if ($server -and -not $server.HasExited) { $server.Kill() } }

Describe 'Elke route is beschermd' {
    It 'de lijst met routes klopt' -ForEach @{ Routes = $routes } {
        $Routes.Count | Should -BeGreaterThan 20
        foreach ($r in $Routes) {
            $r.Command | Should -Be 'Add-PodeRoute' -Because 'andere soorten routes test dit bestand niet'
            $r.Method | Should -BeIn 'Get', 'Post'
            $r.Path | Should -Match '^/'
        }
        Test-Path "$PSScriptRoot/../../web/public" | Should -BeFalse -Because 'Pode geeft die bestanden zonder login'
    }

    It 'anoniem: <Method> <Route>' -ForEach $routes {
        $response = Invoke-Raw $Path $Method
        if ("$Method $Route" -in 'Get /login', 'Get /style.css') { $response.StatusCode | Should -Be 200 }
        elseif ("$Method $Route" -in 'Post /login', 'Post /setup') { $response.StatusCode | Should -Be 403 }   # geen token
        elseif ("$Method $Route" -eq 'Get /setup') { $response.StatusCode | Should -Be 404 }   # er zijn al gebruikers
        else {
            $response.StatusCode | Should -Be 302
            "$($response.Headers.Location)" | Should -Match '^/login(\?|$)'
            $response.Content | Should -BeNullOrEmpty
        }
    }

    It 'medewerker: <Method> <Route>' -ForEach $routes {
        $allowed = 'Get /style.css', 'Get /login', 'Post /login', 'Get /setup', 'Post /setup', 'Get /wachtwoord', 'Post /wachtwoord', 'Post /uitloggen', 'Get /', 'Get /leerlingen',
        'Get /leerlingen/toevoegen', 'Post /leerlingen/toevoegen', 'Get /leerling', 'Post /leerling', 'Get /plan/:id', 'Post /plan/:id', 'Get /runs', 'Get /runs/:id'
        $response = Invoke-Raw $Path $Method $staff   # zonder token: een toegelaten POST strandt daar, een verboden POST op de rol
        if ("$Method $Route" -notin $allowed) {
            $response.StatusCode | Should -Be 403
            $response.Content | Should -Match 'Geen toegang'
        }
        else { $response.Content | Should -Not -Match 'Geen toegang' }
    }

    It 'POST zonder of met een vreemd token: <Route>' -ForEach ($routes | Where-Object Method -EQ 'Post') {
        $foreign = Get-Token $staff
        foreach ($body in @{}, @{ token = '' }, @{ token = 'fout' }, @{ token = $foreign }) {
            $response = Invoke-Raw $Path Post $admin $body
            $response.StatusCode | Should -Be 403
            $response.Content | Should -Match 'Formulier verlopen'
        }
        (Invoke-Raw '/' Get $admin).StatusCode | Should -Be 200   # ook niet afgemeld
    }
}

Describe 'Login en sessie' {
    It 'zonder gebruikers stuurt de loginpagina naar /setup; daarna niet meer' {
        $emptyLogin.StatusCode | Should -Be 302
        "$($emptyLogin.Headers.Location)" | Should -Be '/setup'
        (Invoke-WebRequest "$base/login").Content | Should -Match 'type="password"'
    }

    It 'nieuw sessie-ID bij het aanmelden; cookie met HttpOnly en SameSite=Strict' {
        $page = Invoke-WebRequest "$base/login" -SessionVariable session
        $before = Get-SessionId $session
        $response = Invoke-Raw '/login' Post $session @{ token = Get-PageToken $page.Content; gebruikersnaam = 'BEHEER'; wachtwoord = $adminPassword }
        $response.StatusCode | Should -Be 302
        "$($response.Headers.Location)" | Should -Be '/'
        "$($response.Headers['Set-Cookie'])" | Should -Match "^$cookieName=[0-9A-F]{64}; Path=/; HttpOnly; SameSite=Strict$"
        Get-SessionId $session | Should -Not -Be $before
        (Invoke-Raw '/' Get (New-CookieSession $before)).StatusCode | Should -Be 302
        (Invoke-Raw '/' Get $session).StatusCode | Should -Be 200
        $response.Headers['Content-Security-Policy'] | Should -Match "default-src 'none'"
    }

    It 'onbekende gebruiker en fout wachtwoord geven hetzelfde antwoord' {
        $answers = foreach ($name in 'collega', 'bestaatniet') {
            $page = Invoke-WebRequest "$base/login" -SessionVariable session
            $response = Invoke-Raw '/login' Post $session @{ token = Get-PageToken $page.Content; gebruikersnaam = $name; wachtwoord = 'helemaal-verkeerd' }
            $response.StatusCode | Should -Be 401
            $response.Content | Should -Not -Match 'helemaal-verkeerd'
            $response.Content -replace 'value="[^"]*"', ''
        }
        $answers[0] | Should -Be $answers[1]
        Unlock-WebUser -Database $db -Id (Get-UserId 'collega')
    }

    It 'terug naar de gevraagde pagina, nooit naar een andere site' {
        "$((Invoke-Raw '/leerlingen?zoek=chlo%C3%A9&klas=1AA').Headers.Location)" | Should -Be "/login?terug=$([uri]::EscapeDataString('/leerlingen?zoek=chlo%C3%A9&klas=1AA'))"
        foreach ($case in @('/leerlingen?zoek=chlo%C3%A9', '/leerlingen?zoek=chlo%C3%A9'), @('https://evil.test/', '/'), @('//evil.test', '/'), @('/\evil.test', '/'), @("/`t/evil.test", '/')) {
            $page = Invoke-WebRequest "$base/login?terug=$([uri]::EscapeDataString($case[0]))" -SessionVariable session
            $page.Content | Should -Not -Match 'evil'
            $response = Invoke-Raw '/login' Post $session @{ token = Get-PageToken $page.Content; gebruikersnaam = 'beheer'; wachtwoord = $adminPassword; terug = $case[0] }
            "$($response.Headers.Location)" | Should -Be $case[1]
        }
    }

    It 'afmelden maakt het cookie waardeloos; enkel met POST' {
        $session = Connect-TestUser $base beheer $adminPassword
        $id = Get-SessionId $session
        (Invoke-Raw '/uitloggen' Get $session).StatusCode | Should -BeIn 404, 405
        (Invoke-Raw '/' Get (New-CookieSession $id)).StatusCode | Should -Be 200
        $response = Send-Form '/uitloggen' $session @{}
        "$($response.Headers['Set-Cookie'])" | Should -Match 'Max-Age=0'
        "$((Invoke-Raw '/' Get (New-CookieSession $id)).Headers.Location)" | Should -Be '/login'
    }

    It 'blokkeert na 5 pogingen; een beheerder ontgrendelt' {
        $page = Invoke-WebRequest "$base/login" -SessionVariable session
        $form = @{ token = Get-PageToken $page.Content; gebruikersnaam = 'collega'; wachtwoord = 'helemaal-verkeerd' }
        foreach ($i in 1..5) { (Invoke-Raw '/login' Post $session $form).StatusCode | Should -Be 401 }
        $form.wachtwoord = $otherPassword
        (Invoke-Raw '/login' Post $session $form).StatusCode | Should -Be 401
        (Invoke-WebRequest "$base/gebruikers" -WebSession $admin).Content | Should -Match 'Geblokkeerd tot'
        (Send-Form '/gebruikers' $admin @{ actie = 'ontgrendelen'; id = Get-UserId 'collega' }).StatusCode | Should -Be 302
        (Invoke-Raw '/login' Post $session $form).StatusCode | Should -Be 302
    }
}

Describe 'Rollen en gebruikers' {
    It 'medewerker wijzigt één leerling en keurt enkel eigen plannen goed; de run toont wie' {
        $own = Add-Student 2001 $staff
        $own | Should -Match '^/plan/[0-9a-f]{32}$'
        $foreign = Add-Student 2002 $admin
        (Invoke-Raw $own Get $staff).Content | Should -Match 'Goedkeuren en uitvoeren'
        foreach ($method in 'Get', 'Post') {
            $response = Invoke-Raw $foreign $method $staff @{ token = Get-Token $staff }
            $response.StatusCode | Should -Be 404
            $response.Content | Should -Not -Match 'B2002'
        }
        $colleague = Connect-TestUser $base collega $otherPassword
        (Send-Form $own $colleague @{}).StatusCode | Should -Be 404
        Get-StateRun -Database $db | Should -BeNullOrEmpty

        (Send-Form $own $staff @{}).StatusCode | Should -Be 302
        Wait-Run L00001
        (Get-StateRun -Database $db -Last 1).Initiator | Should -Be 'medewerker'
        (Invoke-WebRequest "$base/runs" -WebSession $staff).Content | Should -Match '<td>medewerker</td>'
        (Invoke-WebRequest "$base/leerling?nummer=L00001" -WebSession $staff).Content | Should -Match 'Uitschrijven'
        (Send-Form '/leerling' $staff @{ nummer = 'L00001'; actie = 'keuze'; 'keuze:L00001' = '2AA' }).StatusCode | Should -Be 403
        (Send-Form '/import' $staff @{}).StatusCode | Should -Be 403
        (Send-Form '/gebruikers' $staff @{ actie = 'rol'; id = Get-UserId 'medewerker'; rol = 'Beheerder' }).StatusCode | Should -Be 403
        (Get-WebUser -Database $db -Username medewerker).Role | Should -Be 'Medewerker'
    }

    It 'nieuwe gebruiker: tijdelijk wachtwoord één keer te zien, eerst wijzigen, dan pas verder' {
        $page = (Send-Form '/gebruikers' $admin @{ actie = 'toevoegen'; gebruikersnaam = 'nieuw'; naam = 'Nieuw <i>'; rol = 'Medewerker' }).Content
        $encoded = [regex]::Match($page, 'Tijdelijk wachtwoord voor nieuw:</strong> <code>([^<]+)</code>').Groups[1].Value
        $temporary = [Net.WebUtility]::HtmlDecode($encoded)
        $temporary.Length | Should -BeGreaterOrEqual 12
        $page | Should -Not -Match '<i>'
        (Invoke-WebRequest "$base/gebruikers" -WebSession $admin).Content | Should -Not -Match ([regex]::Escape($encoded))

        $session = Connect-TestUser $base nieuw $temporary
        $second = Connect-TestUser $base nieuw $temporary
        foreach ($path in '/', '/leerlingen', '/runs', '/gebruikers') {
            $response = Invoke-Raw $path Get $session
            $response.StatusCode | Should -Be 302
            "$($response.Headers.Location)" | Should -Be '/wachtwoord'
        }
        "$((Send-Form '/leerlingen/toevoegen' $session @{ FirstName = 'A' }).Headers.Location)" | Should -Be '/wachtwoord'
        $new = "Eigen-$([guid]::NewGuid())"
        (Send-Form '/wachtwoord' $session @{ huidig = 'helemaal-verkeerd'; nieuw = $new; herhaal = $new }).StatusCode | Should -Be 400
        (Send-Form '/wachtwoord' $session @{ huidig = $temporary; nieuw = $temporary; herhaal = $temporary }).StatusCode | Should -Be 400
        (Send-Form '/wachtwoord' $session @{ huidig = $temporary; nieuw = 'kort'; herhaal = 'kort' }).StatusCode | Should -Be 400
        $before = Get-SessionId $session
        (Send-Form '/wachtwoord' $session @{ huidig = $temporary; nieuw = $new; herhaal = $new }).StatusCode | Should -Be 302
        (Invoke-Raw '/' Get $session).StatusCode | Should -Be 200
        foreach ($old in (New-CookieSession $before), $second) { (Invoke-Raw '/' Get $old).StatusCode | Should -Be 302 }

        $text = (Get-Content $log, "$log.err" -Raw) -join ''
        foreach ($password in $temporary, $new, $adminPassword) { $text | Should -Not -Match ([regex]::Escape($password)) }
    }

    It 'rol, deactiveren en een nieuw wachtwoord gelden meteen voor een open sessie' {
        $session = Connect-TestUser $base collega $otherPassword
        $id = Get-UserId 'collega'
        (Invoke-Raw '/import' Get $session).StatusCode | Should -Be 403
        (Send-Form '/gebruikers' $admin @{ actie = 'rol'; id = $id; rol = 'Beheerder' }).StatusCode | Should -Be 302
        (Invoke-Raw '/import' Get $session).StatusCode | Should -Be 200
        (Send-Form '/gebruikers' $admin @{ actie = 'rol'; id = $id; rol = 'Medewerker' }).StatusCode | Should -Be 302
        (Invoke-Raw '/import' Get $session).StatusCode | Should -Be 403
        (Send-Form '/gebruikers' $admin @{ actie = 'deactiveren'; id = $id }).StatusCode | Should -Be 302
        "$((Invoke-Raw '/' Get $session).Headers.Location)" | Should -Be '/login'
        { Connect-TestUser $base collega $otherPassword } | Should -Throw '*mislukt (401)*'
        (Send-Form '/gebruikers' $admin @{ actie = 'activeren'; id = $id }).StatusCode | Should -Be 302
        "$((Invoke-Raw '/' Get $session).Headers.Location)" | Should -Be '/login'

        $session = Connect-TestUser $base collega $otherPassword
        (Send-Form '/gebruikers' $admin @{ actie = 'wachtwoord'; id = $id }).Content | Should -Match 'Tijdelijk wachtwoord voor collega'
        "$((Invoke-Raw '/' Get $session).Headers.Location)" | Should -Be '/login'
    }

    It 'de laatste beheerder kan zichzelf niet deactiveren of verlagen' {
        $id = Get-UserId 'beheer'
        foreach ($form in @{ actie = 'deactiveren'; id = $id }, @{ actie = 'rol'; id = $id; rol = 'Medewerker' }) {
            $response = Send-Form '/gebruikers' $admin $form
            $response.StatusCode | Should -Be 400
            $response.Content | Should -Match 'laatste actieve beheerder'
        }
        (Invoke-Raw '/gebruikers' Get $admin).StatusCode | Should -Be 200
    }

    It 'naam wijzigen en een ongebruikte, inactieve gebruiker verwijderen; met runs niet' {
        New-TestUser -Database $db -Username tijdelijk -Role Medewerker | Out-Null
        $id = Get-UserId 'tijdelijk'
        (Send-Form '/gebruikers' $admin @{ actie = 'wijzigen'; id = $id; naam = 'Tijdelijke <collega>'; rol = 'Medewerker' }).StatusCode | Should -Be 302
        (Get-WebUser -Database $db -Id $id).DisplayName | Should -Be 'Tijdelijke <collega>'
        (Invoke-Raw '/gebruikers' Get $admin).Content | Should -Match 'Tijdelijke &lt;collega&gt;'
        $active = Send-Form '/gebruikers' $admin @{ actie = 'verwijderen'; id = $id }
        $active.StatusCode | Should -Be 400
        $active.Content | Should -Match 'Deactiveer de gebruiker eerst'
        (Send-Form '/gebruikers' $admin @{ actie = 'deactiveren'; id = $id }).StatusCode | Should -Be 302
        (Send-Form '/gebruikers' $staff @{ actie = 'verwijderen'; id = $id }).StatusCode | Should -Be 403
        (Send-Form '/gebruikers' $admin @{ actie = 'verwijderen'; id = $id }).StatusCode | Should -Be 302
        Get-WebUser -Database $db -Id $id | Should -BeNullOrEmpty

        $withRuns = Get-UserId 'medewerker'   # startte een run in 'medewerker wijzigt één leerling'
        (Get-WebUser -Database $db -Id $withRuns).HasRuns | Should -BeTrue
        (Send-Form '/gebruikers' $admin @{ actie = 'deactiveren'; id = $withRuns }).StatusCode | Should -Be 302
        $refused = Send-Form '/gebruikers' $admin @{ actie = 'verwijderen'; id = $withRuns }
        $refused.StatusCode | Should -Be 400
        $refused.Content | Should -Match 'startte runs'
        (Send-Form '/gebruikers' $admin @{ actie = 'activeren'; id = $withRuns }).StatusCode | Should -Be 302
    }
}

Describe 'Eerste beheerder via /setup' {
    BeforeAll {
        $setupDb = Join-Path $TestDrive 'setup.sqlite'
        $setupPort = 18093
        $setupBase = "http://127.0.0.1:$setupPort"
        $setupLog = Join-Path $TestDrive 'setup.log'
        $setupServer = Start-WebServer -Port $setupPort -ConfigPath $config -DatabasePath $setupDb -OutputPath (Join-Path $TestDrive 'setup-out') -Log $setupLog -Extra '-HostName', 'leerlingen.test'
        $password = "Test-$([guid]::NewGuid())"
        function Invoke-Setup([string]$Path, [string]$Method = 'Get', $Session, [hashtable]$Body) {
            $arguments = @{ Uri = "$setupBase$Path"; Method = $Method; MaximumRedirection = 0; SkipHttpErrorCheck = $true; ErrorAction = 'SilentlyContinue'; WebSession = $Session }
            if ($Body) { $arguments.Body = $Body }
            Invoke-WebRequest @arguments
        }
    }
    AfterAll { if ($setupServer -and -not $setupServer.HasExited) { $setupServer.Kill() } }

    It 'de eerste bezoeker maakt een beheerder en is meteen aangemeld; daarna is /setup weg' {
        $visitor = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        "$((Invoke-Setup '/login' -Session $visitor).Headers.Location)" | Should -Be '/setup'
        (Invoke-Setup '/' -Session $visitor).StatusCode | Should -Be 302
        $page = Invoke-Setup '/setup' -Session $visitor
        $page.StatusCode | Should -Be 200
        $token = Get-PageToken $page.Content
        $form = @{ token = $token; gebruikersnaam = 'eerste'; naam = 'Eerste Beheerder'; wachtwoord = $password; herhaal = 'iets-anders-dan-dit' }
        $wrong = Invoke-Setup '/setup' Post $visitor $form
        $wrong.StatusCode | Should -Be 400
        $wrong.Content | Should -Match 'niet gelijk'
        $wrong.Content | Should -Not -Match ([regex]::Escape($password))
        Get-WebUser -Database $setupDb | Should -BeNullOrEmpty

        $form.herhaal = $password
        $done = Invoke-Setup '/setup' Post $visitor $form
        $done.StatusCode | Should -Be 302
        "$($done.Headers.Location)" | Should -Be '/'
        $overview = Invoke-Setup '/' -Session $visitor
        $overview.StatusCode | Should -Be 200
        $overview.Content | Should -Match '<strong>Eerste Beheerder</strong><span class="muted">Beheerder</span>'
        (Invoke-Setup '/gebruikers' -Session $visitor).StatusCode | Should -Be 200

        $other = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        (Invoke-Setup '/setup' -Session $other).StatusCode | Should -Be 404
        $login = Invoke-Setup '/login' -Session $other
        $login.Content | Should -Match 'type="password"'
        $again = Invoke-Setup '/setup' Post $other @{ token = Get-PageToken $login.Content; gebruikersnaam = 'tweede'; wachtwoord = $password; herhaal = $password }
        $again.StatusCode | Should -Be 404
        @(Get-WebUser -Database $setupDb).Count | Should -Be 1
        Get-Content $setupLog, "$setupLog.err" -Raw | Should -Not -Match ([regex]::Escape($password))
    }

    It 'aanvaardt de ingestelde naam als Host-header, andere niet' {
        (Invoke-WebRequest "$setupBase/style.css" -Headers @{ Host = "leerlingen.test:$setupPort" } -SkipHttpErrorCheck).StatusCode | Should -Be 200
        (Invoke-WebRequest "$setupBase/style.css" -Headers @{ Host = "evil.test:$setupPort" } -SkipHttpErrorCheck).StatusCode | Should -Be 403
    }
}
