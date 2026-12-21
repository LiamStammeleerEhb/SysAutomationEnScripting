#Requires -Version 7.2
#Requires -Modules @{ ModuleName = 'Pode'; ModuleVersion = '2.10' }
<#
.SYNOPSIS
    Webinterface van Leerlingenbeheer, enkel bereikbaar op deze computer (127.0.0.1). Zie README en docs/functions.md.
    Dit bestand is enkel transport: logica staat in WebLogic.psm1, HTML in WebPage.psm1.
.PARAMETER Port
    Poort op 127.0.0.1 (standaard 8090).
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
    ConfigPath   = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($ConfigPath)
    DatabasePath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($DatabasePath)
    OutputPath   = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutputPath)
}
$context = Initialize-WebContext @contextArgs
$style = Get-Content -LiteralPath "$PSScriptRoot/style.css" -Raw
Write-Information "Webinterface: http://127.0.0.1:$Port (stoppen met Ctrl+C)" -InformationAction Continue

Start-PodeServer -Threads 1 -Browse:$Browse {
    Add-PodeEndpoint -Address 127.0.0.1 -Port $Port -Protocol Http
    New-PodeLoggingMethod -Terminal | Enable-PodeErrorLogging
    foreach ($path in $module, "$PSScriptRoot/WebLogic.psm1", "$PSScriptRoot/WebPage.psm1") { Import-PodeModule -Path $path }
    Set-PodeState -Name 'web' -Value $context | Out-Null
    Set-PodeState -Name 'style' -Value $style | Out-Null

    # Geldt voor elke route: headers, Host-controle (DNS-rebinding) en token op elke POST (CSRF).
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
        if ($WebEvent.Method -ne 'post') { return $true }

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
        if (-not (Test-WebToken -Context $web -Token $token)) {
            Write-PodeHtmlResponse -StatusCode 403 -Value (ConvertTo-WebMessagePage -Title 'Formulier verlopen' -Message 'Deze pagina hoort bij een vorige start van de server. Open ze opnieuw en probeer nog eens.')
            return $false
        }
        $true
    }

    Add-PodeTask -Name 'Plan uitvoeren' -Timeout -1 -ScriptBlock {
        param($Id)
        Invoke-WebPlan -Context (Get-PodeState -Name 'web') -Id $Id
    }

    Add-PodeRoute -Method Get -Path '/style.css' -ScriptBlock { Write-PodeTextResponse -Value (Get-PodeState -Name 'style') -ContentType 'text/css; charset=utf-8' }

    Add-PodeRoute -Method Get -Path '/' -ScriptBlock {
        Write-PodeHtmlResponse -Value (ConvertTo-WebOverviewPage -Overview (Get-WebOverview -Context (Get-PodeState -Name 'web')))
    }

    Add-PodeRoute -Method Get -Path '/import' -ScriptBlock {
        Write-PodeHtmlResponse -Value (ConvertTo-WebImportPage -Token (Get-PodeState -Name 'web').Token)
    }

    # -ContentType octet-stream: Pode laat de body ongemoeid, de middleware leest het formulier.
    Add-PodeRoute -Method Post -Path '/import' -ContentType 'application/octet-stream' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        try {
            $id = Add-WebPlan -Context $web -Kind Import -Upload @{ InputPath = $WebEvent.WebUpload['InputPath'] }
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebImportPage -Token $web.Token -Exception $_.Exception) }
    }

    Add-PodeRoute -Method Get -Path '/jaarovergang' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        Write-PodeHtmlResponse -Value (ConvertTo-WebPromotionPage -Token $web.Token -Overview (Get-WebOverview -Context $web))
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
            $id = Add-WebPlan -Context $web -Kind JaarOvergang -Upload $upload -EffectiveDate $date -Choice $choice -ClassDecision $class
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebPromotionPage -Token $web.Token -Overview (Get-WebOverview -Context $web) -Exception $_.Exception -Choice $choice -ClassDecision $class -EffectiveDate $effective) }
    }

    Add-PodeRoute -Method Post -Path '/jaarovergang/keuzes' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $choice = Get-WebDecision -Form $WebEvent.Data -Prefix 'keuze:'
        try {
            $id = Add-WebStudentPlan -Context $web -Action Choice -Choice $choice -ReturnUrl '/jaarovergang'
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebPromotionPage -Token $web.Token -Overview (Get-WebOverview -Context $web) -Exception $_.Exception -Choice $choice) }
    }

    Add-PodeRoute -Method Get -Path '/leerlingen' -ScriptBlock {
        $query = $WebEvent.Query
        $list = Get-WebStudentList -Context (Get-PodeState -Name 'web') -Search "$($query['zoek'])" -ClassCode "$($query['klas'])" -Status "$($query['status'])" -Page "$($query['pagina'])"
        Write-PodeHtmlResponse -Value (ConvertTo-WebStudentListPage -List $list)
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
        Write-PodeHtmlResponse -Value (ConvertTo-WebStudentAddPage -Token $web.Token -Class $classes -Form $form)
    }

    Add-PodeRoute -Method Post -Path '/leerlingen/toevoegen' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $form = @{}
        foreach ($field in 'InternalNumber', 'FirstName', 'LastName', 'ClassCode', 'BirthDate') { $form[$field] = "$($WebEvent.Data[$field])" }
        try {
            $id = Add-WebStudentPlan -Context $web -Action Add -Form $form -ReturnUrl '/leerlingen'
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch {
            $exception = $_.Exception
            $classes = @(Get-WebClass -Config (Get-WebConfig -Context $web).Config -Student (Get-StateStudent -Database $web.DatabasePath))
            Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebStudentAddPage -Token $web.Token -Class $classes -Form $form -Exception $exception)
        }
    }

    # Internnummer in de query: het mag elk teken behalve een spatie bevatten, dus ook een '/'.
    Add-PodeRoute -Method Get -Path '/leerling' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $detail = Get-WebStudent -Context $web -InternalNumber "$($WebEvent.Query['nummer'])"
        if (-not $detail) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Title 'Leerling niet gevonden' -Message 'Dit internnummer staat niet in de database.')
            return
        }
        Write-PodeHtmlResponse -Value (ConvertTo-WebStudentPage -Detail $detail -Token $web.Token)
    }

    Add-PodeRoute -Method Post -Path '/leerling' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $number = "$($WebEvent.Data['nummer'])"
        $detail = Get-WebStudent -Context $web -InternalNumber $number
        if (-not $detail) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Title 'Leerling niet gevonden' -Message 'Dit internnummer staat niet in de database.')
            return
        }
        try {
            $planArgs = @{ Context = $web; InternalNumber = $number; ReturnUrl = "/leerling?nummer=$([uri]::EscapeDataString($number))" }
            $id = switch ("$($WebEvent.Data['actie'])") {
                'klas' { Add-WebStudentPlan @planArgs -Action Move -ClassCode "$($WebEvent.Data['klas'])" }
                'uitschrijven' { Add-WebStudentPlan @planArgs -Action Leave }
                'keuze' { Add-WebStudentPlan @planArgs -Action Choice -Choice @{ $number = "$($WebEvent.Data["keuze:$number"])" } }
                default { throw 'Onbekende actie.' }
            }
            Move-PodeResponseUrl -Url "/plan/$id"
        }
        catch { Write-PodeHtmlResponse -StatusCode 400 -Value (ConvertTo-WebStudentPage -Detail $detail -Token $web.Token -Exception $_.Exception) }
    }

    Add-PodeRoute -Method Get -Path '/plan/:id' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $entry = $web.Plans[$WebEvent.Parameters['id']]
        if (-not $entry) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Title 'Plan niet gevonden' -Message 'Dit plan bestaat niet meer. Plannen verdwijnen na een uur of als de server herstart. Uitgevoerde runs staan bij Runs.')
            return
        }
        $pageArgs = @{ Entry = $entry; Token = $web.Token }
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
        if (Approve-WebPlan -Context $web -Id $id) {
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
        Write-PodeHtmlResponse -Value (ConvertTo-WebRunListPage -Run @(Get-StateRun -Database (Get-PodeState -Name 'web').DatabasePath -Last 100))
    }

    Add-PodeRoute -Method Get -Path '/runs/:id' -ScriptBlock {
        $web = Get-PodeState -Name 'web'
        $db = $web.DatabasePath
        $run = Get-StateRun -Database $db -RunId $WebEvent.Parameters['id'] -IncludeAudit
        if (-not $run) {
            Write-PodeHtmlResponse -StatusCode 404 -Value (ConvertTo-WebMessagePage -Title 'Run niet gevonden' -Message 'Deze run staat niet in de database.')
            return
        }
        Write-PodeHtmlResponse -Value (ConvertTo-WebRunPage -Run $run -Report @(Get-SyncReport -Database $db -RunId $run.RunId) -Name (Get-WebStudentName -Context $web))
    }
}
