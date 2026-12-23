#Requires -Version 7.2
#Requires -Modules @{ ModuleName = 'Pode'; ModuleVersion = '2.10' }
<#
.SYNOPSIS
    Webinterface van Leerlingenbeheer, standaard enkel bereikbaar op deze computer (127.0.0.1). Zie README en docs/functions.md.
    Dit bestand is enkel transport: logica staat in WebLogic.psm1, HTML in WebPage.psm1.
.PARAMETER Port
    Poort (standaard 8090).
.PARAMETER Address
    IP-adres waarop de server luistert (standaard 127.0.0.1). 0.0.0.0 = alle netwerkkaarten; zet er dan een HTTPS-reverse proxy voor.
.PARAMETER HostName
    Namen of adressen waarmee de browser de server aanspreekt, naast 127.0.0.1 en localhost (bv. leerlingen.school.local). Andere Host-headers worden geweigerd.
.PARAMETER ConfigPath
    Schoolconfig (standaard config/school.psd1).
.PARAMETER DatabasePath
    SQLite-state (standaard data/state.sqlite), dezelfde als het script.
.PARAMETER OutputPath
    Map voor wachtwoord- en rollback-bestanden (standaard out/).
.PARAMETER Browse
    Opent de webinterface meteen in de browser.
.EXAMPLE
    ./web/server.ps1 -Browse
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 65535)] [int]$Port = 8090,
    [ipaddress]$Address = '127.0.0.1',
    [string[]]$HostName = @(),
    [string]$ConfigPath = "$PSScriptRoot/../config/school.psd1",
    [string]$DatabasePath = "$PSScriptRoot/../data/state.sqlite",
    [string]$OutputPath = "$PSScriptRoot/../out",
    [switch]$Browse
)

$ErrorActionPreference = 'Stop'
$module = "$PSScriptRoot/../src/Leerlingenbeheer/Leerlingenbeheer.psd1"
Import-Module $module
Import-Module "$PSScriptRoot/WebLogic.psm1"
$contextArgs = @{
    Port         = $Port
    HostName     = @($HostName; if (-not [ipaddress]::IsLoopback($Address) -and -not $Address.Equals([ipaddress]::Any) -and -not $Address.Equals([ipaddress]::IPv6Any)) { "$Address" })
    ConfigPath   = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($ConfigPath)
    DatabasePath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($DatabasePath)
    OutputPath   = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutputPath)
}
$context = Initialize-WebContext @contextArgs
$style = Get-Content -LiteralPath "$PSScriptRoot/style.css" -Raw
Write-Information "Webinterface: http://$(if ([ipaddress]::IsLoopback($Address)) { '127.0.0.1' } else { $context.HostNames + '127.0.0.1' | Select-Object -First 1 }):$Port (stoppen met Ctrl+C)" -InformationAction Continue
if (-not [ipaddress]::IsLoopback($Address)) {
    Write-Warning "Bereikbaar via het netwerk op $Address. Verkeer is onversleuteld (HTTP): zet er een HTTPS-reverse proxy voor."
}
if ((Get-WebSetupState -Context $context) -eq 'Open') {
    Write-Information 'Nog geen gebruikers: de eerste bezoeker kan de komende 30 minuten via /setup een beheerder maken.' -InformationAction Continue
}

Start-PodeServer -Threads 1 -Browse:$Browse {
    Add-PodeEndpoint -Address "$Address" -Port $Port -Protocol Http
    New-PodeLoggingMethod -Terminal | Enable-PodeErrorLogging
    foreach ($path in $module, "$PSScriptRoot/WebLogic.psm1", "$PSScriptRoot/WebPage.psm1") { Import-PodeModule -Path $path }
    Set-PodeState -Name 'web' -Value $context | Out-Null
    Set-PodeState -Name 'style' -Value $style | Out-Null

    # Geldt voor elke route: headers, Host-controle (DNS-rebinding), login en rol, en token op elke POST (CSRF).
    # Maak geen map web/public: Pode geeft die bestanden vóór deze controle.
    Add-PodeMiddleware -Name 'Beveiliging' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        Set-PodeHeader -Name 'Content-Security-Policy' -Value "default-src 'none'; style-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
        Set-PodeHeader -Name 'X-Content-Type-Options' -Value 'nosniff'
        Set-PodeHeader -Name 'X-Frame-Options' -Value 'DENY'
        Set-PodeHeader -Name 'Referrer-Policy' -Value 'no-referrer'
        Set-PodeHeader -Name 'Cache-Control' -Value 'no-store'
        if (-not (Test-WebHost -Context $web -HostHeader $WebEvent.Request.Headers['Host'])) {
            Write-PodeTextResponse -Value 'Ongeldige Host-header.' -StatusCode 403
            return $false
        }

        $cookie = $WebEvent.Cookies[$web.CookieName]
        $session = Get-WebSession -Context $web -Id "$(if ($cookie) { $cookie.Value })"
        $WebEvent.WebSession = $session
        $isRead = $WebEvent.Method -in 'get', 'head'
        $access = Get-WebAccess -Session $session -Method $WebEvent.Method -Path $WebEvent.Path
        if ($access -ne 'Allow') {
            switch ($access) {
                'Login' {
                    $target = if ($isRead) { Get-WebReturnUrl -Url $WebEvent.Request.Url.PathAndQuery } else { '/' }
                    Move-PodeResponseUrl -Url $(if ($target -eq '/') { '/login' } else { "/login?terug=$([uri]::EscapeDataString($target))" })
                }
                'Password' { Move-PodeResponseUrl -Url '/wachtwoord' }
                default { Write-PodeHtmlResponse -StatusCode 403 -Value (ConvertTo-WebMessagePage -Session $session -Title 'Geen toegang' -Message 'Enkel een beheerder mag dit.') }
            }
            return $false
        }
        if ($isRead) { return $true }

        $token = $WebEvent.Data.token
        if ($WebEvent.Request.ContentType -like 'multipart/form-data*') {
            # Zelf lezen op veldnaam: Pode bewaart uploads per bestandsnaam en weigert twee gelijke (of lege) namen.
            $WebEvent.Request.ParseFormData()
            $form = @{}
            $upload = @{}
            foreach ($item in $WebEvent.Request.Form.Data) { $form[$item.Key] = $item.Values[0] }
            foreach ($file in $WebEvent.Request.Form.Files) { $upload[$file.Name] = @{ FileName = $file.FileName; Bytes = $file.Bytes } }
            $WebEvent.WebForm = $form
            $WebEvent.WebUpload = $upload
            $token = $form['token']
        }
        if (-not (Test-WebToken -Session $session -Token $token)) {
            Write-PodeHtmlResponse -StatusCode 403 -Value (ConvertTo-WebMessagePage -Session $session -Title 'Formulier verlopen' -Message 'Deze pagina hoort bij een vorige sessie. Open ze opnieuw en probeer nog eens.')
            return $false
        }
        $true
    }

    Add-PodeTask -Name 'Plan uitvoeren' -Timeout -1 -ScriptBlock {
        param($Id)
        Invoke-WebPlan -Context (Get-PodeState -Name 'web') -Id $Id
    }

    Add-PodeRoute -Method Get -Path '/style.css' -ScriptBlock { Write-PodeTextResponse -Value (Get-PodeState -Name 'style') -ContentType 'text/css; charset=utf-8' }

    Add-PodeRoute -Method Get -Path '/login' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $session = $WebEvent.WebSession
        if ($session -and $session.User) { Move-PodeResponseUrl -Url '/'; return }
        $setup = Get-WebSetupState -Context $web
        if ($setup -eq 'Open') { Move-PodeResponseUrl -Url '/setup'; return }
        if (-not $session) {
            $session = New-WebSession -Context $web
            Set-PodeHeader -Name 'Set-Cookie' -Value (Get-WebCookie -Context $web -Session $session)
        }
        Write-PodeHtmlResponse -Value (ConvertTo-WebLoginPage -Session $session -ReturnUrl (Get-WebReturnUrl -Url "$($WebEvent.Query['terug'])") -NoUsers:($setup -ne 'Done') -SchoolName (Get-WebSchoolName -Context (Get-PodeState -Name 'web')))
    }

    # Eerste beheerder zonder terminal: enkel zolang er geen gebruikers zijn, en tot 30 minuten na de start (Get-WebSetupState).
    Add-PodeRoute -Method Get -Path '/setup' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $setup = Get-WebSetupState -Context $web
        if ($setup -eq 'Done') {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Pagina niet gevonden' -Message 'Er zijn al gebruikers. Meld aan op de loginpagina.')
            return
        }
        $session = $WebEvent.WebSession
        if (-not $session) {
            $session = New-WebSession -Context $web
            Set-PodeHeader -Name 'Set-Cookie' -Value (Get-WebCookie -Context $web -Session $session)
        }
        $minutes = [math]::Ceiling(($web.SetupUntil - [datetime]::UtcNow).TotalMinutes)
        Write-PodeHtmlResponse -Value (ConvertTo-WebSetupPage -Session $session -Expired:($setup -eq 'Expired') -MinutesLeft $minutes -SchoolName (Get-WebSchoolName -Context (Get-PodeState -Name 'web')))
    }

    Add-PodeRoute -Method Post -Path '/setup' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $name = "$($WebEvent.Data['gebruikersnaam'])"
        $display = "$($WebEvent.Data['naam'])"
        try {
            $session = Complete-WebSetup -Context $web -Session $WebEvent.WebSession -Username $name -DisplayName $display -Password (ConvertTo-WebSecret "$($WebEvent.Data['wachtwoord'])") -Repeat (ConvertTo-WebSecret "$($WebEvent.Data['herhaal'])")
            Set-PodeHeader -Name 'Set-Cookie' -Value (Get-WebCookie -Context $web -Session $session)
            Move-PodeResponseUrl -Url '/'
        }
        catch {
            $setup = Get-WebSetupState -Context $web
            if ($setup -eq 'Done') {
                Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Pagina niet gevonden' -Message 'Er zijn al gebruikers. Meld aan op de loginpagina.')
                return
            }
            $minutes = [math]::Ceiling(($web.SetupUntil - [datetime]::UtcNow).TotalMinutes)
            Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebSetupPage -Session $WebEvent.WebSession -Expired:($setup -eq 'Expired') -MinutesLeft $minutes -Username $name -DisplayName $display -Exception $_.Exception -SchoolName (Get-WebSchoolName -Context (Get-PodeState -Name 'web')))
        }
    }

    Add-PodeRoute -Method Post -Path '/login' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $name = "$($WebEvent.Data['gebruikersnaam'])"
        $returnUrl = Get-WebReturnUrl -Url "$($WebEvent.Data['terug'])"
        $session = Connect-WebSession -Context $web -Session $WebEvent.WebSession -Username $name -Password (ConvertTo-WebSecret "$($WebEvent.Data['wachtwoord'])")
        if (-not $session) {
            Write-PodeHtmlResponse -StatusCode 401 -Value (ConvertTo-WebLoginPage -Session $WebEvent.WebSession -ReturnUrl $returnUrl -Username $name -Failed -SchoolName (Get-WebSchoolName -Context (Get-PodeState -Name 'web')))
            return
        }
        Set-PodeHeader -Name 'Set-Cookie' -Value (Get-WebCookie -Context $web -Session $session)
        Move-PodeResponseUrl -Url $returnUrl
    }

    Add-PodeRoute -Method Post -Path '/uitloggen' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        Remove-WebSession -Context $web -Session $WebEvent.WebSession
        Set-PodeHeader -Name 'Set-Cookie' -Value (Get-WebCookie -Context $web)
        Move-PodeResponseUrl -Url '/login'
    }

    Add-PodeRoute -Method Get -Path '/wachtwoord' -ScriptBlock {
        Write-PodeHtmlResponse -Value (ConvertTo-WebPasswordPage -Session $WebEvent.WebSession -SchoolName (Get-WebSchoolName -Context (Get-PodeState -Name 'web')))
    }

    Add-PodeRoute -Method Post -Path '/wachtwoord' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        try {
            $secret = @{}
            foreach ($field in @{ Current = 'huidig'; New = 'nieuw'; Repeat = 'herhaal' }.GetEnumerator()) { $secret[$field.Key] = ConvertTo-WebSecret "$($WebEvent.Data[$field.Value])" }
            $session = Set-WebOwnPassword -Context $web -Session $WebEvent.WebSession @secret
            Set-PodeHeader -Name 'Set-Cookie' -Value (Get-WebCookie -Context $web -Session $session)
            Move-PodeResponseUrl -Url '/'
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebPasswordPage -Session $WebEvent.WebSession -Exception $_.Exception -SchoolName (Get-WebSchoolName -Context (Get-PodeState -Name 'web'))) }
    }

    Add-PodeRoute -Method Get -Path '/gebruikers' -ScriptBlock {
        Write-PodeHtmlResponse -Value (ConvertTo-WebUserPage -Session $WebEvent.WebSession -User @(Get-WebUser -Database (Get-PodeState -Name 'web').DatabasePath))
    }

    Add-PodeRoute -Method Post -Path '/gebruikers' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $form = @{}
        foreach ($field in 'actie', 'id', 'rol', 'gebruikersnaam', 'naam') { $form[$field] = "$($WebEvent.Data[$field])" }
        try {
            $changed = Invoke-WebUserAction -Context $web -User $WebEvent.WebSession.User -Form $form
            # Geen redirect bij een nieuw wachtwoord: het staat enkel in dit ene antwoord en wordt nergens bewaard.
            if ($changed) { Write-PodeHtmlResponse -Value (ConvertTo-WebUserPage -Session $WebEvent.WebSession -User @(Get-WebUser -Database $web.DatabasePath) -Changed $changed) }
            else { Move-PodeResponseUrl -Url '/gebruikers' }
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebUserPage -Session $WebEvent.WebSession -User @(Get-WebUser -Database $web.DatabasePath) -Exception $_.Exception -Form $form) }
    }

    Add-PodeRoute -Method Get -Path '/extensies' -ScriptBlock {
        Write-PodeHtmlResponse -Value (ConvertTo-WebExtensionListPage -Session $WebEvent.WebSession -Page (Get-WebExtensionPage -Context (Get-PodeState -Name 'web')))
    }

    Add-PodeRoute -Method Get -Path '/extensies/toevoegen' -ScriptBlock {
        $type = (Get-WebExtensionPage -Context (Get-PodeState -Name 'web')).Types | Where-Object { $_.Type -eq "$($WebEvent.Query['soort'])" -and $_.Described }
        if (-not $type) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Extensie niet gevonden' -Message 'Deze soort staat niet in de map providers.')
            return
        }
        Write-PodeHtmlResponse -Value (ConvertTo-WebExtensionPage -Session $WebEvent.WebSession -Type $type)
    }

    Add-PodeRoute -Method Get -Path '/extensies/bewerken' -ScriptBlock {
        $page = Get-WebExtensionPage -Context (Get-PodeState -Name 'web')
        $extension = $page.Extensions | Where-Object Name -EQ "$($WebEvent.Query['naam'])"
        if (-not $extension) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Extensie niet gevonden' -Message 'Dit platform bestaat niet.')
            return
        }
        $headers = $WebEvent.Request.Headers
        $secure = Test-WebSecure -RemoteAddress $WebEvent.Request.RemoteEndPoint.Address -HostHeader $headers['Host'] -ForwardedProto $headers['X-Forwarded-Proto'] -ForwardedFor $headers['X-Forwarded-For']
        Write-PodeHtmlResponse -Value (ConvertTo-WebExtensionPage -Session $WebEvent.WebSession -Extension $extension -Type ($page.Types | Where-Object Type -EQ $extension.Type) -Secure $secure)
    }

    Add-PodeRoute -Method Get -Path '/extensies/bestand' -ScriptBlock {
        $file = Get-WebExtensionFile -Context (Get-PodeState -Name 'web') -Name "$($WebEvent.Query['naam'])"
        if (-not $file) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Nog geen bestand' -Message 'Het bestand ontstaat bij de eerste import met deze extensie aan.')
            return
        }
        Set-PodeHeader -Name 'Content-Disposition' -Value "attachment; filename=`"$($file.Name -replace '[^A-Za-z0-9 ._-]', '_')`""
        Write-PodeTextResponse -Bytes ([IO.File]::ReadAllBytes($file.FullName)) -ContentType 'application/octet-stream'
    }

    Add-PodeRoute -Method Post -Path '/extensies' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $form = @{}
        foreach ($key in @($WebEvent.Data.Keys)) { if ($key -notin 'token', 'geheim') { $form[$key] = "$($WebEvent.Data[$key])" } }
        $headers = $WebEvent.Request.Headers
        $secure = Test-WebSecure -RemoteAddress $WebEvent.Request.RemoteEndPoint.Address -HostHeader $headers['Host'] -ForwardedProto $headers['X-Forwarded-Proto'] -ForwardedFor $headers['X-Forwarded-For']
        try {
            $message = Invoke-WebExtensionAction -Context $web -User $WebEvent.WebSession.User -Form $form -Secret (ConvertTo-WebSecret "$($WebEvent.Data['geheim'])") -Secure $secure
            if ($message) { Write-PodeHtmlResponse -Value (ConvertTo-WebExtensionListPage -Session $WebEvent.WebSession -Page (Get-WebExtensionPage -Context $web) -Message $message) }
            else {
                # Een nieuwe extensie met een geheim: meteen naar de plaats waar je het invult.
                $toDetail = $form['actie'] -like 'geheim*' -or ($form['actie'] -eq 'toevoegen' -and @((Get-WebExtensionPage -Context $web).Extensions | Where-Object Name -EQ $form['naam'].Trim() | ForEach-Object { $_.Secrets }).Count)
                Move-PodeResponseUrl -Url $(if ($toDetail) { "/extensies/bewerken?naam=$([uri]::EscapeDataString($form['naam'].Trim()))#geheim" } else { '/extensies' })
            }
        }
        catch {
            $exception = $_.Exception
            $page = Get-WebExtensionPage -Context $web
            $extension = $page.Extensions | Where-Object Name -EQ $form['naam']
            $isNew = $form['actie'] -eq 'toevoegen'
            $type = $page.Types | Where-Object Type -EQ $(if ($isNew) { $form['soort'] } elseif ($extension) { $extension.Type })
            $html = if ($isNew -and $type) { ConvertTo-WebExtensionPage -Session $WebEvent.WebSession -Type $type -Name $form['naam'] -Settings (ConvertFrom-WebExtensionForm -Form $form -ExtensionType $type) -Exception $exception }
            elseif ($form['actie'] -eq 'bewaren' -and $extension -and $type) { ConvertTo-WebExtensionPage -Session $WebEvent.WebSession -Extension $extension -Type $type -Settings (ConvertFrom-WebExtensionForm -Form $form -ExtensionType $type) -Exception $exception -Secure $secure }
            elseif ($form['actie'] -like 'geheim*' -and $extension) { ConvertTo-WebExtensionPage -Session $WebEvent.WebSession -Extension $extension -Type $type -Exception $exception -Secure $secure }
            else { ConvertTo-WebExtensionListPage -Session $WebEvent.WebSession -Page $page -Exception $exception }
            Write-PodeHtmlResponse -StatusCode 400 -Value $html
        }
    }

    Add-PodeRoute -Method Get -Path '/' -ScriptBlock {
        Write-PodeHtmlResponse -Value (ConvertTo-WebOverviewPage -Session $WebEvent.WebSession -Overview (Get-WebOverview -Context (Get-PodeState -Name 'web')))
    }

    Add-PodeRoute -Method Get -Path '/import' -ScriptBlock {
        Write-PodeHtmlResponse -Value (ConvertTo-WebImportPage -Session $WebEvent.WebSession)
    }

    # -ContentType octet-stream: Pode laat de body ongemoeid, de middleware leest het formulier.
    Add-PodeRoute -Method Post -Path '/import' -ContentType 'application/octet-stream' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        try {
            $result = Add-WebImport -Context $web -User $WebEvent.WebSession.User -Upload $WebEvent.WebUpload['InputPath'] -Partial:($WebEvent.WebForm['soort'] -eq 'aanvulling')
            if ($result['PlanId']) { Move-PodeResponseUrl -Url "/plan/$($result.PlanId)" }
            else { Write-PodeHtmlResponse -Value (ConvertTo-WebQuestionPage -Session $WebEvent.WebSession -Question $result) }
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebImportPage -Session $WebEvent.WebSession -Exception $_.Exception) }
    }

    # Antwoorden op 'is dit dezelfde leerling?'; de lijst zelf staat nog op de server.
    Add-PodeRoute -Method Post -Path '/import/vragen' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        try {
            $result = Add-WebImport -Context $web -User $WebEvent.WebSession.User -QuestionId "$($WebEvent.Data['id'])" -Answer (Get-WebDecision -Form $WebEvent.Data -Prefix 'rij:')
            if ($result['PlanId']) { Move-PodeResponseUrl -Url "/plan/$($result.PlanId)" }
            else { Write-PodeHtmlResponse -Value (ConvertTo-WebQuestionPage -Session $WebEvent.WebSession -Question $result) }
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebImportPage -Session $WebEvent.WebSession -Exception $_.Exception) }
    }

    Add-PodeRoute -Method Get -Path '/jaarovergang' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        Write-PodeHtmlResponse -Value (ConvertTo-WebPromotionPage -Session $WebEvent.WebSession -Overview (Get-WebOverview -Context $web))
    }

    Add-PodeRoute -Method Post -Path '/jaarovergang' -ContentType 'application/octet-stream' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $choice = Get-WebDecision -Form $WebEvent.WebForm -Prefix 'keuze:'
        $class = Get-WebDecision -Form $WebEvent.WebForm -Prefix 'klas:'
        $effective = "$($WebEvent.WebForm['EffectiveDate'])"
        try {
            $date = [datetime]::MinValue
            if (-not [datetime]::TryParseExact($effective, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, 'None', [ref]$date)) {
                throw 'Geef een geldige ingangsdatum.'
            }
            $upload = @{ ChoicePath = $WebEvent.WebUpload['ChoicePath']; RepeaterPath = $WebEvent.WebUpload['RepeaterPath'] }
            $id = Add-WebPlan -Context $web -User $WebEvent.WebSession.User -Kind JaarOvergang -Upload $upload -EffectiveDate $date -Choice $choice -ClassDecision $class
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebPromotionPage -Session $WebEvent.WebSession -Overview (Get-WebOverview -Context $web) -Exception $_.Exception -Choice $choice -ClassDecision $class -EffectiveDate $effective) }
    }

    Add-PodeRoute -Method Post -Path '/jaarovergang/keuzes' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $choice = Get-WebDecision -Form $WebEvent.Data -Prefix 'keuze:'
        try {
            $id = Add-WebStudentPlan -Context $web -User $WebEvent.WebSession.User -Action Choice -Choice $choice -ReturnUrl '/jaarovergang'
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebPromotionPage -Session $WebEvent.WebSession -Overview (Get-WebOverview -Context $web) -Exception $_.Exception -Choice $choice) }
    }

    Add-PodeRoute -Method Get -Path '/leerlingen' -ScriptBlock {
        $query = $WebEvent.Query
        $list = Get-WebStudentList -Context (Get-PodeState -Name 'web') -Search "$($query['zoek'])" -ClassCode "$($query['klas'])" -Status "$($query['status'])" -Page "$($query['pagina'])"
        Write-PodeHtmlResponse -Value (ConvertTo-WebStudentListPage -Session $WebEvent.WebSession -List $list)
    }

    Add-PodeRoute -Method Get -Path '/leerlingen/toevoegen' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $students = @(Get-StateStudent -Database $web.DatabasePath)
        $form = @{}
        $known = $students | Where-Object InternalNumber -EQ "$($WebEvent.Query['nummer'])"
        if ($known) {
            foreach ($field in 'InternalNumber', 'FirstName', 'LastName', 'ClassCode') { $form[$field] = $known.$field }
            if ($known.BirthDate) { $form.BirthDate = $known.BirthDate.ToString('yyyy-MM-dd') }
        }
        $classes = @(Get-WebClass -Config (Get-WebConfig -Context $web).Config -Student $students)
        Write-PodeHtmlResponse -Value (ConvertTo-WebStudentAddPage -Session $WebEvent.WebSession -Class $classes -Form $form)
    }

    Add-PodeRoute -Method Post -Path '/leerlingen/toevoegen' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $form = @{}
        foreach ($field in 'InternalNumber', 'FirstName', 'LastName', 'ClassCode', 'BirthDate') { $form[$field] = "$($WebEvent.Data[$field])" }
        try {
            $id = Add-WebStudentPlan -Context $web -User $WebEvent.WebSession.User -Action Add -Form $form -ReturnUrl '/leerlingen'
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch {
            $exception = $_.Exception
            $classes = @(Get-WebClass -Config (Get-WebConfig -Context $web).Config -Student (Get-StateStudent -Database $web.DatabasePath))
            Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebStudentAddPage -Session $WebEvent.WebSession -Class $classes -Form $form -Exception $exception)
        }
    }

    # Internnummer in de query: het mag elk teken behalve een spatie bevatten, dus ook een '/'.
    Add-PodeRoute -Method Get -Path '/leerling' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $detail = Get-WebStudent -Context $web -InternalNumber "$($WebEvent.Query['nummer'])"
        if (-not $detail) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Leerling niet gevonden' -Message 'Dit internnummer staat niet in de database.')
            return
        }
        Write-PodeHtmlResponse -Value (ConvertTo-WebStudentPage -Detail $detail -Session $WebEvent.WebSession)
    }

    Add-PodeRoute -Method Post -Path '/leerling' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $number = "$($WebEvent.Data['nummer'])"
        $detail = Get-WebStudent -Context $web -InternalNumber $number
        if (-not $detail) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Leerling niet gevonden' -Message 'Dit internnummer staat niet in de database.')
            return
        }
        try {
            $planArgs = @{ Context = $web; User = $WebEvent.WebSession.User; InternalNumber = $number; ReturnUrl = "/leerling?nummer=$([uri]::EscapeDataString($number))" }
            $id = switch ("$($WebEvent.Data['actie'])") {
                'klas' { Add-WebStudentPlan @planArgs -Action Move -ClassCode "$($WebEvent.Data['klas'])" }
                'uitschrijven' { Add-WebStudentPlan @planArgs -Action Leave }
                'keuze' { Add-WebStudentPlan @planArgs -Action Choice -Choice @{ $number = "$($WebEvent.Data["keuze:$number"])" } }
                default { throw 'Onbekende actie.' }
            }
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch { Write-PodeHtmlResponse -StatusCode $(if ($_.Exception -is [UnauthorizedAccessException]) { 403 } else { 400 }) -Value (ConvertTo-WebStudentPage -Detail $detail -Session $WebEvent.WebSession -Exception $_.Exception) }
    }

    Add-PodeRoute -Method Get -Path '/plan/:id' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $entry = Get-WebPlan -Context $web -Id $WebEvent.Parameters['id'] -User $WebEvent.WebSession.User
        if (-not $entry) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Plan niet gevonden' -Message 'Dit plan bestaat niet meer. Plannen verdwijnen na een uur of als de server herstart. Uitgevoerde runs staan bij Runs.')
            return
        }
        $pageArgs = @{ Entry = $entry; Session = $WebEvent.WebSession }
        # Kopie van de status: de uitvoering kan intussen klaar raken.
        switch ($entry.Status) {
            'Open' { $pageArgs.Problem = Get-WebPlanProblem -Context $web -Entry $entry }
            'Running' { $pageArgs.Entry = $entry.Clone(); $pageArgs.Entry.Status = 'Running'; $pageArgs.Run = Get-WebCurrentRun -Context $web -Entry $entry }
            { $_ -in 'Done', 'Failed' -and $entry.RunId } {
                $pageArgs.Run = Get-StateRun -Database $web.DatabasePath -RunId $entry.RunId -IncludeAudit
                $pageArgs.Name = Get-WebStudentName -Context $web
                $pageArgs.Report = @(Get-SyncReport -Database $web.DatabasePath -RunId $entry.RunId)
            }
        }
        Write-PodeHtmlResponse -Value (ConvertTo-WebPlanPage @pageArgs)
    }

    Add-PodeRoute -Method Post -Path '/plan/:id' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $id = $WebEvent.Parameters['id']
        if (-not (Get-WebPlan -Context $web -Id $id -User $WebEvent.WebSession.User)) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Plan niet gevonden' -Message 'Dit plan bestaat niet meer. Er is niets uitgevoerd.')
            return
        }
        if (Approve-WebPlan -Context $web -Id $id -User $WebEvent.WebSession.User -AllowMassDisable:($WebEvent.Data['massaal'] -eq 'ja')) {
            try { Invoke-PodeTask -Name 'Plan uitvoeren' -ArgumentList @{ Id = $id } | Out-Null }
            catch {
                $web.Plans[$id].Message = "Uitvoering niet gestart: $($_.Exception.Message)"
                $web.Plans[$id].Status = 'Failed'
            }
        }
        # Ook bij weigering of dubbelklik: de planpagina toont wat er aan de hand is.
        Move-PodeResponseUrl -Url "/plan/$id"
    }

    Add-PodeRoute -Method Get -Path '/runs' -ScriptBlock {
        Write-PodeHtmlResponse -Value (ConvertTo-WebRunListPage -Session $WebEvent.WebSession -Run @(Get-StateRun -Database (Get-PodeState -Name 'web').DatabasePath -Last 100))
    }

    Add-PodeRoute -Method Get -Path '/runs/:id' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $db = $web.DatabasePath
        $run = Get-StateRun -Database $db -RunId $WebEvent.Parameters['id'] -IncludeAudit
        if (-not $run) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Session $WebEvent.WebSession -Title 'Run niet gevonden' -Message 'Deze run staat niet in de database.')
            return
        }
        Write-PodeHtmlResponse -Value (ConvertTo-WebRunPage -Session $WebEvent.WebSession -Run $run -Report @(Get-SyncReport -Database $db -RunId $run.RunId) -Name (Get-WebStudentName -Context $web))
    }
}
