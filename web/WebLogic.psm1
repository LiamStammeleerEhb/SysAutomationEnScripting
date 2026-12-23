Set-StrictMode -Version Latest
# Logica van de webinterface, zonder Pode (los testbaar). Synchroniseren gebeurt enkel via de cmdlets van Leerlingenbeheer.
# Een plan leeft in $Context.Plans: Open -> Running -> Done/Failed, of Open -> Refused. Het wordt hoogstens één keer uitgevoerd.

$script:MaxFileSize = 5MB
$script:PlanLifetime = [timespan]::FromHours(1)
$script:PageSize = 100
$script:SessionIdle = [timespan]::FromMinutes(30)
$script:MaxAnonymous = 1000
$script:SetupWindow = [timespan]::FromMinutes(30)

# Toegang per route ('METHODE pad'). Wat hier niet staat, is enkel voor een Beheerder: een nieuwe route is dus vanzelf beschermd.
$script:PublicRoute = '\A(GET /style\.css|(GET|POST) /(login|setup))\z'
$script:OwnAccountRoute = '\A((GET|POST) /wachtwoord|POST /uitloggen)\z'
$script:StaffRoute = '\A(GET /|GET /leerlingen|(GET|POST) /leerlingen/toevoegen|(GET|POST) /leerling|(GET|POST) /plan/[^/]+|GET /runs(/[^/]+)?)\z'

function Initialize-WebContext {
    <# .SYNOPSIS Gedeelde toestand van de server: paden, sessies en plannen. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [string]$ConfigPath,
        [Parameter(Mandatory)] [string]$DatabasePath,
        [Parameter(Mandatory)] [string]$OutputPath,
        [int]$Port = 8090,
        # Extra namen of adressen waarmee de browser de server aanspreekt (Host-header), naast 127.0.0.1 en localhost.
        [string[]]$HostName = @()
    )

    [hashtable]::Synchronized(@{
            ConfigPath   = $ConfigPath
            DatabasePath = Initialize-StateDatabase -Path $DatabasePath
            OutputPath   = $OutputPath
            Port         = $Port
            # Met de poort erbij: browsers delen cookies tussen alle poorten van 127.0.0.1.
            CookieName   = "leerlingenbeheer-$Port"
            HostNames    = @($HostName | Where-Object { $_ } | ForEach-Object { $_.Trim().ToLowerInvariant() })
            # Einde van het setupvenster: zonder gebruikers mag de eerste bezoeker tot dan een beheerder maken.
            SetupUntil   = [datetime]::UtcNow + $script:SetupWindow
            Sessions     = [hashtable]::Synchronized(@{})
            Plans        = [hashtable]::Synchronized(@{})
            # Lijsten die wachten op een antwoord (dezelfde leerling of niet), enkel in het geheugen. Eén per gebruiker.
            Questions    = [hashtable]::Synchronized(@{})
        })
}

function Assert-WebConfigFile {
    <# .SYNOPSIS Duidelijke melding als de config ontbreekt. #>
    param([Parameter(Mandatory)] [string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Configuratiebestand '$Path' bestaat niet. Kopieer config/school.example.psd1 en pas het aan." }
}

function Test-WebHost {
    <# .SYNOPSIS Host-header moet deze machine zijn (tegen DNS-rebinding). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] [AllowEmptyString()] [string]$HostHeader)

    $allowed = @("127.0.0.1:$($Context.Port)", "localhost:$($Context.Port)")
    # Een eigen naam ook zonder poort: achter een reverse proxy op 80 of 443.
    foreach ($name in $Context.HostNames) { $allowed += $name, "${name}:$($Context.Port)" }
    "$HostHeader".ToLowerInvariant() -in $allowed
}

function Get-WebSetupState {
    <# .SYNOPSIS Kan de eerste beheerder via de website: Open, Expired (venster van 30 minuten voorbij) of Done (er zijn al gebruikers). #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Context)

    if (Get-WebUser -Database $Context.DatabasePath) { return 'Done' }
    if ([datetime]::UtcNow -gt $Context.SetupUntil) { return 'Expired' }
    'Open'
}

function Complete-WebSetup {
    <# .SYNOPSIS Maakt de eerste beheerder met een zelf gekozen wachtwoord en meldt die aan. Enkel zolang Get-WebSetupState 'Open' geeft. #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De gebruiker bevestigt met het formulier.')]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [AllowNull()] [hashtable]$Session,
        [AllowNull()] [AllowEmptyString()] [string]$Username,
        [AllowNull()] [AllowEmptyString()] [string]$DisplayName,
        [Parameter(Mandatory)] [securestring]$Password,
        [Parameter(Mandatory)] [securestring]$Repeat
    )
    # Vlak voor het maken nog eens nagaan; de server verwerkt één aanvraag tegelijk (-Threads 1), dus twee bezoekers kunnen niet allebei.
    switch (Get-WebSetupState -Context $Context) {
        'Done' { throw [InvalidOperationException]::new('Er is al een gebruiker. Meld aan op de loginpagina.') }
        'Expired' { throw [InvalidOperationException]::new('Het setupvenster van 30 minuten is voorbij. Herstart de webinterface en probeer opnieuw.') }
    }
    $text = { param($Secret) [Net.NetworkCredential]::new('', $Secret).Password }
    if ((& $text $Password) -cne (& $text $Repeat)) { throw 'De twee wachtwoorden zijn niet gelijk.' }
    $user = New-WebUser -Database $Context.DatabasePath -Username "$Username" -DisplayName "$DisplayName" -Role Beheerder -Password $Password -Confirm:$false
    Remove-WebSession -Context $Context -Session $Session
    New-WebSession -Context $Context -User $user
}

function Test-WebToken {
    <# .SYNOPSIS CSRF-token van een POST vergelijken met dat van de sessie, in constante tijd. #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()] [hashtable]$Session, [AllowNull()] [AllowEmptyString()] [string]$Token)

    if (-not $Session) { return $false }
    [Security.Cryptography.CryptographicOperations]::FixedTimeEquals(
        [Text.Encoding]::UTF8.GetBytes("$Token"), [Text.Encoding]::UTF8.GetBytes($Session.Token))
}

function New-WebSession {
    <# .SYNOPSIS Nieuwe sessie met een willekeurig ID en CSRF-token. Zonder gebruiker: enkel om het loginformulier te beschermen. #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Enkel geheugen van de server.')]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] $User)

    $sessions = $Context.Sessions
    foreach ($old in @($sessions.Values | Where-Object { $_.LastSeen -lt [datetime]::UtcNow - $script:SessionIdle })) { $sessions.Remove($old.Id) }
    if (-not $User) {
        $anonymous = @($sessions.Values | Where-Object { -not $_.UserId } | Sort-Object LastSeen)
        if ($anonymous.Count -ge $script:MaxAnonymous) { $sessions.Remove($anonymous[0].Id) }
    }
    $session = @{
        Id       = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
        Token    = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
        UserId   = if ($User) { $User.Id }
        Version  = if ($User) { $User.SessionVersion }
        LastSeen = [datetime]::UtcNow
    }
    $sessions[$session.Id] = $session
    @{ Id = $session.Id; Token = $session.Token; User = $User }
}

function Get-WebSession {
    <# .SYNOPSIS Geldige sessie met de gebruiker zoals die nu in de database staat, of niets. Leest bij elke aanvraag opnieuw. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] [AllowEmptyString()] [string]$Id)

    $session = if ($Id) { $Context.Sessions[$Id] }
    if (-not $session) { return }
    $user = if ($session.UserId) { Get-WebUser -Database $Context.DatabasePath -Id $session.UserId }
    $isStale = $session.UserId -and (-not $user -or -not $user.Active -or $user.SessionVersion -ne $session.Version)
    if ($isStale -or $session.LastSeen -lt [datetime]::UtcNow - $script:SessionIdle) {
        $Context.Sessions.Remove($Id)
        return
    }
    $session.LastSeen = [datetime]::UtcNow
    @{ Id = $session.Id; Token = $session.Token; User = $user }
}

function Remove-WebSession {
    <# .SYNOPSIS Beëindigt een sessie op de server: het cookie is daarna waardeloos. #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Enkel geheugen van de server.')]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] [hashtable]$Session)
    if ($Session) { $Context.Sessions.Remove($Session.Id) }
}

function Get-WebCookie {
    <# .SYNOPSIS Waarde van de Set-Cookie-header voor een sessie; zonder sessie wist ze het cookie. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] [hashtable]$Session)
    "$($Context.CookieName)=$(if ($Session) { $Session.Id }); Path=/; HttpOnly; SameSite=Strict$(if (-not $Session) { '; Max-Age=0' })"
}

function Get-WebAccess {
    <# .SYNOPSIS Mag deze aanvraag door: Allow, Login (eerst aanmelden), Password (eerst wachtwoord wijzigen) of Forbidden. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()] [hashtable]$Session, [Parameter(Mandatory)] [string]$Method, [Parameter(Mandatory)] [string]$Path)

    $route = "$($Method.ToUpperInvariant()) $Path"
    if ($route -match $script:PublicRoute) { return 'Allow' }
    if (-not $Session -or -not $Session.User) { return 'Login' }
    if ($route -match $script:OwnAccountRoute) { return 'Allow' }
    if ($Session.User.MustChangePassword) { return 'Password' }
    if ($Session.User.Role -eq 'Beheerder' -or ($Session.User.Role -eq 'Medewerker' -and $route -match $script:StaffRoute)) { return 'Allow' }
    'Forbidden'
}

function Get-WebReturnUrl {
    <# .SYNOPSIS Pagina na het aanmelden: enkel een pad op deze server, anders het overzicht. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()] [AllowEmptyString()] [string]$Url)
    # Browsers lezen '//', '/\' en '/<tab>/' als een andere server.
    if ($Url -match '\A/(?!/)[\x21-\x5B\x5D-\x7E]*\z' -and $Url -notmatch '\A/(login|uitloggen|setup)\b') { $Url } else { '/' }
}

function ConvertTo-WebSecret {
    <# .SYNOPSIS Veld uit een formulier als SecureString, zodat het nooit als tekst in een fout of log belandt. #>
    [CmdletBinding()]
    [OutputType([securestring])]
    param([AllowNull()] [AllowEmptyString()] [string]$Text)
    $secret = [securestring]::new()
    foreach ($c in "$Text".ToCharArray()) { $secret.AppendChar($c) }
    $secret
}

function Connect-WebSession {
    <# .SYNOPSIS Aanmelden. Geeft een nieuwe sessie (nieuw ID, tegen session fixation) of niets. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [AllowNull()] [hashtable]$Session,
        [AllowNull()] [AllowEmptyString()] [string]$Username,
        [Parameter(Mandatory)] [securestring]$Password
    )
    $user = Confirm-WebUserLogin -Database $Context.DatabasePath -Username "$Username" -Password $Password
    if (-not $user) { return }
    Remove-WebSession -Context $Context -Session $Session
    New-WebSession -Context $Context -User $user
}

function Set-WebOwnPassword {
    <# .SYNOPSIS Eigen wachtwoord wijzigen. Beëindigt alle sessies van de gebruiker en geeft een nieuwe terug. #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'De gebruiker bevestigt met het formulier.')]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] [hashtable]$Session,
        [Parameter(Mandatory)] [securestring]$Current,
        [Parameter(Mandatory)] [securestring]$New,
        [Parameter(Mandatory)] [securestring]$Repeat
    )
    $text = { param($Secret) [Net.NetworkCredential]::new('', $Secret).Password }
    if ((& $text $New) -cne (& $text $Repeat)) { throw 'De twee nieuwe wachtwoorden zijn niet gelijk.' }
    if ((& $text $New) -ceq (& $text $Current)) { throw 'Kies een ander wachtwoord dan het huidige.' }
    # Zelfde teller als bij het aanmelden: ook hier is raden begrensd.
    if (-not (Confirm-WebUserLogin -Database $Context.DatabasePath -Username $Session.User.Username -Password $Current)) {
        throw 'Het huidige wachtwoord klopt niet, of je account is tijdelijk geblokkeerd.'
    }
    $user = Set-WebUserPassword -Database $Context.DatabasePath -Id $Session.User.Id -Password $New -Confirm:$false
    Remove-WebSession -Context $Context -Session $Session
    New-WebSession -Context $Context -User $user
}

function Invoke-WebUserAction {
    <# .SYNOPSIS Actie van de pagina Gebruikers. Geeft bij een nieuw tijdelijk wachtwoord de gebruiker met TemporaryPassword terug, anders niets. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] $User, [Parameter(Mandatory)] [hashtable]$Form)

    Assert-WebAdmin $User
    $db = @{ Database = $Context.DatabasePath; Confirm = $false }
    $role = "$($Form['rol'])"
    if ($Form['actie'] -in 'toevoegen', 'rol', 'wijzigen' -and $role -notin 'Beheerder', 'Medewerker') { throw 'Kies een rol uit de lijst.' }
    if ($Form['actie'] -eq 'toevoegen') { return New-WebUser @db -Username "$($Form['gebruikersnaam'])" -DisplayName "$($Form['naam'])" -Role $role }

    $id = 0
    if (-not [int]::TryParse("$($Form['id'])", [ref]$id)) { throw 'Deze gebruiker bestaat niet.' }
    switch ("$($Form['actie'])") {
        'rol' { Set-WebUser @db -Id $id -Role $role }
        'wijzigen' { Set-WebUser @db -Id $id -Role $role -DisplayName "$($Form['naam'])" }
        'verwijderen' {
            if ($id -eq $User.Id) { throw 'Je kunt jezelf niet verwijderen.' }
            Remove-WebUser @db -Id $id
        }
        'activeren' { Set-WebUser @db -Id $id -Active $true }
        'deactiveren' { Set-WebUser @db -Id $id -Active $false }
        'ontgrendelen' { Unlock-WebUser @db -Id $id }
        'wachtwoord' {
            if ($id -eq $User.Id) { throw "Je eigen wachtwoord wijzig je via 'Wachtwoord wijzigen'." }
            Set-WebUserPassword @db -Id $id
        }
        default { throw 'Onbekende actie.' }
    }
}

function Assert-WebAdmin {
    <# .SYNOPSIS Stopt als de gebruiker geen Beheerder is. #>
    param([Parameter(Mandatory)] $User)
    if ($User.Role -ne 'Beheerder') { throw [UnauthorizedAccessException]::new('Enkel een beheerder mag dit.') }
}

function Get-WebPlan {
    <# .SYNOPSIS Plan dat deze gebruiker mag zien en goedkeuren, of niets. Een medewerker: enkel eigen plannen voor één leerling. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [string]$Id, [Parameter(Mandatory)] $User)
    $entry = $Context.Plans[$Id]
    if ($entry -and ($User.Role -eq 'Beheerder' -or ($entry.OwnerId -eq $User.Id -and $entry.Plan.Kind -eq 'Manual'))) { $entry }
}

function Save-WebUpload {
    <# .SYNOPSIS Controleert een upload en schrijft hem naar een tijdelijk bestand met een eigen naam. Geeft het pad terug. #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string]$FileName,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [byte[]]$Bytes,
        [Parameter(Mandatory)] [string[]]$Extension
    )

    # Enkel de extensie komt uit de opgegeven naam, en die moet in de lijst staan.
    $type = $Extension | Where-Object { $FileName.EndsWith($_, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
    if (-not $type) { throw "'$FileName' heeft een ongeldig type. Toegelaten: $($Extension -join ', ')." }
    if (-not $Bytes.Length) { throw "'$FileName' is leeg." }
    if ($Bytes.Length -gt $script:MaxFileSize) { throw "'$FileName' is te groot (maximum $($script:MaxFileSize / 1MB) MB)." }
    $isZip = $Bytes.Length -ge 4 -and $Bytes[0] -eq 0x50 -and $Bytes[1] -eq 0x4B -and $Bytes[2] -eq 3 -and $Bytes[3] -eq 4
    if ($type -eq '.xlsx' -and -not $isZip) { throw "'$FileName' is geen geldig Excel-bestand." }
    if ($type -eq '.csv' -and [Array]::IndexOf($Bytes, [byte]0) -ge 0) { throw "'$FileName' is geen CSV-tekstbestand." }

    $path = Join-Path ([IO.Path]::GetTempPath()) "leerlingenbeheer-$([guid]::NewGuid())$type"
    [IO.File]::WriteAllBytes($path, $Bytes)
    $path
}

function Save-WebPlan {
    <# .SYNOPSIS Maakt een plan met $Build en bewaart het op de server. Geeft het plan-ID terug. Wijzigt niets in state of providers. #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] $User,
        # param($Config, $Providers) -> @{ Plan; Warnings }
        [Parameter(Mandatory)] [scriptblock]$Build,
        [Parameter(Mandatory)] [string]$ReturnUrl,
        [string]$Source
    )

    # Hash en vingerafdruk vóór het lezen: een wijziging tijdens het plannen wordt dan ook gezien.
    Assert-WebConfigFile $Context.ConfigPath
    $configHash = (Get-FileHash -LiteralPath $Context.ConfigPath).Hash
    $fingerprint = Get-StateFingerprint -Database $Context.DatabasePath
    $config = Import-SchoolConfig -Path $Context.ConfigPath -Database $Context.DatabasePath
    $providers = @(Initialize-AccountProvider -Config $config -WarningVariable providerWarnings -WarningAction SilentlyContinue)
    if (-not $providers) { throw 'Geen ingeschakelde providers.' }
    $result = & $Build $config $providers

    foreach ($old in @($Context.Plans.Values | Where-Object { $_.Status -ne 'Running' -and $_.CreatedAt -lt [datetime]::UtcNow - $script:PlanLifetime })) {
        $Context.Plans.Remove($old.Id)
    }
    $id = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16)).ToLowerInvariant()
    $Context.Plans[$id] = [hashtable]::Synchronized(@{
            Id           = $id
            Status       = 'Open'
            CreatedAt    = [datetime]::UtcNow
            OwnerId      = $User.Id
            Initiator    = $null   # wie goedkeurde
            ApprovedAt   = $null
            Source       = $Source
            ReturnUrl    = $ReturnUrl
            Plan         = $result.Plan
            Matches      = @($result['Matches'] | Where-Object { $_ })   # herkend zonder nummer
            Warnings     = @(@($result.Warnings) + @($providerWarnings) + @($result.Plan.Warnings) | Where-Object { $_ } | ForEach-Object { "$_" } | Select-Object -Unique)
            Config       = $config
            ConfigHash   = $configHash
            Fingerprint  = $fingerprint
            RunId        = $null
            Message      = $null
            # Uitschrijven apart bevestigen: bij een import altijd, anders enkel bij uitzonderlijk veel leerlingen.
            ConfirmLeave = [bool]($result.Plan.MassDisable -or ($result.Plan.Kind -eq 'Import' -and @($result.Plan.Leavers | Where-Object Status -EQ 'Active')))
            MassDisable  = $false   # die bevestiging is gegeven
            Notice       = $null
            PasswordPath = $null
            RollbackPath = $null
        })
    $id
}

function Add-WebPlan {
    <#
    .SYNOPSIS
        Maakt een plan uit de uploads. Geeft het plan-ID terug.
    .PARAMETER Upload
        Hashtable: InputPath, RepeaterPath, ChoicePath (argumenten van Import-SyncInput) -> @{ FileName; Bytes }.
    .PARAMETER Choice
        Jaarovergang: internnummer -> beslissing (klas, BLIJVER, ONZEKER, UITSCHRIJVEN); leeg = zoals de klas.
    .PARAMETER ClassDecision
        Jaarovergang: klascode -> beslissing voor de hele klas; leeg = volgens de configuratie.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] $User,
        [Parameter(Mandatory)] [ValidateSet('Import', 'JaarOvergang')] [string]$Kind,
        [hashtable]$Upload = @{},
        [Nullable[datetime]]$EffectiveDate,
        [hashtable]$Choice = @{},
        [hashtable]$ClassDecision = @{},
        # Import: de lijst is volledig, schrijf uit wie er niet in staat.
        [switch]$Full,
        # Import: antwoorden op vragen over wie wie is (rijnummer -> nummer of NIEUW).
        [hashtable]$Answer = @{}
    )

    Assert-WebAdmin $User
    $files = @{}
    $names = @{}
    try {
        $inputArgs = @{ Kind = $Kind }
        if ($Full) { $inputArgs.Full = $true }
        if ($Answer.Count) { $inputArgs.Answer = $Answer }
        if ($EffectiveDate) { $inputArgs.EffectiveDate = $EffectiveDate }
        foreach ($field in 'InputPath', 'RepeaterPath', 'ChoicePath') {
            $file = $Upload[$field]
            if (-not $file -or -not $file.FileName) { continue }
            # Blijvers- en keuzelijst zijn enkel CSV (Import-ListFile).
            $types = if ($field -eq 'InputPath') { '.csv', '.xlsx' } else { , '.csv' }
            $files[$field] = Save-WebUpload -FileName $file.FileName -Bytes $file.Bytes -Extension $types
            $names[$files[$field]] = $file.FileName
            $inputArgs[$field] = $files[$field]
        }
        $choices = @(ConvertTo-WebChoice -Choice $Choice)
        if ($choices) {
            # Nooit stil negeren: een beslissing die niet aankomt, zou iemand toch doorschuiven.
            $active = @(Get-StateStudent -Database $Context.DatabasePath -Status Active | ForEach-Object InternalNumber)
            $unknown = @($choices.InternalNumber | Where-Object { $_ -notin $active })
            if ($unknown) { throw "Geen actieve leerling: $($unknown -join ', '). Open de pagina opnieuw." }
            $inputArgs.Choice = $choices
        }
        $classes = @{}
        foreach ($class in $ClassDecision.Keys) { if ($ClassDecision[$class]) { $classes[$class] = "$($ClassDecision[$class])" } }
        if ($classes.Count) { $inputArgs.ClassDecision = $classes }
        if ($Kind -eq 'Import' -and -not $files['InputPath']) { throw 'Kies een leerlingenlijst.' }

        $returnUrl = if ($Kind -eq 'Import') { '/import' } else { '/jaarovergang' }
        Save-WebPlan -Context $Context -User $User -Source $names[[string]$files['InputPath']] -ReturnUrl $returnUrl -Build {
            param($Config, $Providers)
            $syncInput = Import-SyncInput -Config $Config -Database $Context.DatabasePath @inputArgs -WarningVariable inputWarnings -WarningAction SilentlyContinue
            $planArgs = $syncInput.PlanArguments
            @{
                Plan     = New-SyncPlan -Database $Context.DatabasePath -Provider $Providers -Config $Config @planArgs -WarningAction SilentlyContinue
                Matches  = $syncInput.Matches
                Warnings = @($inputWarnings | ForEach-Object { ConvertTo-WebUploadMessage -Message "$_" -Name $names })
            }
        }
    }
    catch {
        $exception = [InvalidOperationException]::new((ConvertTo-WebUploadMessage -Message $_.Exception.Message -Name $names), $_.Exception)
        foreach ($key in 'RowErrors', 'Questions') { if ($_.Exception.Data[$key]) { $exception.Data[$key] = $_.Exception.Data[$key] } }
        throw $exception
    }
    finally {
        foreach ($path in $files.Values) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
    }
}

function Add-WebImport {
    <#
    .SYNOPSIS
        Plan uit een leerlingenlijst, of vragen als niet zeker is wie wie is. Geeft @{ PlanId } of @{ QuestionId; Questions; Answer } terug.
    .PARAMETER QuestionId
        Eerder gestelde vragen: de lijst staat nog in het geheugen en hoeft niet opnieuw opgeladen te worden.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] $User,
        $Upload,
        [switch]$Full,
        [string]$QuestionId,
        [hashtable]$Answer = @{}
    )

    foreach ($old in @($Context.Questions.Values | Where-Object { $_.CreatedAt -lt [datetime]::UtcNow - $script:PlanLifetime })) { $Context.Questions.Remove($old.Id) }
    if ($QuestionId) {
        $entry = $Context.Questions[$QuestionId]
        if (-not $entry -or $entry.UserId -ne $User.Id) { throw 'Deze vragen zijn niet meer geldig. Laad de lijst opnieuw op.' }
        foreach ($key in $Answer.Keys) { if ($Answer[$key]) { $entry.Answer[$key] = "$($Answer[$key])" } }
    }
    else {
        foreach ($old in @($Context.Questions.Values | Where-Object UserId -EQ $User.Id)) { $Context.Questions.Remove($old.Id) }
        $entry = @{
            Id        = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16)).ToLowerInvariant()
            UserId    = $User.Id
            CreatedAt = [datetime]::UtcNow
            Upload    = $Upload
            Full      = [bool]$Full
            Answer    = @{}
        }
    }

    try {
        $planId = Add-WebPlan -Context $Context -User $User -Kind Import -Upload @{ InputPath = $entry.Upload } -Full:$entry.Full -Answer $entry.Answer
        $Context.Questions.Remove($entry.Id)
        @{ PlanId = $planId }
    }
    catch {
        $questions = $_.Exception.Data['Questions']
        if (-not $questions) { $Context.Questions.Remove($entry.Id); throw }
        $Context.Questions[$entry.Id] = $entry
        @{ QuestionId = $entry.Id; Questions = @($questions); Source = $entry.Upload.FileName }
    }
}

function ConvertTo-WebChoice {
    <# .SYNOPSIS Ingevulde beslissingen uit een formulier (internnummer -> waarde) als ClassChoice-objecten. #>
    param([hashtable]$Choice)
    foreach ($id in $Choice.Keys) {
        if ($Choice[$id]) { [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.ClassChoice'; InternalNumber = "$id"; ClassCode = "$($Choice[$id])" } }
    }
}

function Get-WebDecision {
    <# .SYNOPSIS Velden van een formulier die met $Prefix beginnen, zonder dat voorvoegsel. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] $Form, [Parameter(Mandatory)] [string]$Prefix)
    $result = @{}
    foreach ($key in @($Form.Keys)) { if ("$key".StartsWith($Prefix)) { $result["$key".Substring($Prefix.Length)] = "$($Form[$key])" } }
    $result
}

function Get-WebPromotionGroup {
    <# .SYNOPSIS Per klas wie voor dit schooljaar nog niet verwerkt is en ook niet wacht, met de geldige doelen. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [hashtable]$Config, [Parameter(Mandatory)] [string]$SchoolYear)

    $known = [Collections.Generic.HashSet[string]]::new([string[]]@(Get-StatePromotion -Database $Context.DatabasePath -SchoolYear $SchoolYear | ForEach-Object InternalNumber))
    $progression = $Config['ClassProgression']
    foreach ($g in Get-StateStudent -Database $Context.DatabasePath -Status Active | Where-Object { -not $known.Contains($_.InternalNumber) } | Group-Object ClassCode | Sort-Object Name) {
        $targets = [string[]]@($progression[$g.Name] | Where-Object { $_ } | ForEach-Object { $_.Trim().ToUpperInvariant() })
        $mapped = $progression.ContainsKey($g.Name)
        @{
            ClassCode = $g.Name
            Targets   = $targets
            Mapped    = $mapped
            FinalYear = $mapped -and -not $targets
            Late      = $known.Count -gt 0
            Students  = @($g.Group | Sort-Object LastName, FirstName, InternalNumber)
        }
    }
}

function ConvertTo-WebUploadMessage {
    <# .SYNOPSIS Vervangt tijdelijke paden door de bestandsnaam die de gebruiker kent. #>
    [OutputType([string])]
    param([string]$Message, [hashtable]$Name)
    foreach ($path in $Name.Keys) { $Message = $Message.Replace($path, $Name[$path]) }
    $Message
}

function Add-WebStudentPlan {
    <#
    .SYNOPSIS
        Maakt een plan voor één leerling (Move, Leave, Add) of voor klaskeuzes van wachtenden (Choice). Geeft het plan-ID terug.
    .PARAMETER Form
        Velden van het formulier bij Add: InternalNumber (leeg = nieuw), FirstName, LastName, ClassCode, BirthDate (yyyy-MM-dd of leeg).
    .PARAMETER Choice
        Internnummer -> klas, BLIJVER of UITSCHRIJVEN bij Choice; leeg = nog niet beslist (blijft wachten).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] $User,
        [Parameter(Mandatory)] [ValidateSet('Move', 'Leave', 'Add', 'Choice')] [string]$Action,
        [string]$InternalNumber,
        [string]$ClassCode,
        [hashtable]$Form = @{},
        [hashtable]$Choice = @{},
        [string]$ReturnUrl = '/leerlingen'
    )

    if ($Action -eq 'Choice') { Assert-WebAdmin $User }   # hoort bij de jaarovergang
    $request = @{ Action = $Action; InternalNumber = $InternalNumber; ClassCode = $ClassCode; Form = $Form; Choice = $Choice }
    Save-WebPlan -Context $Context -User $User -ReturnUrl $ReturnUrl -Build {
        param($Config, $Providers)
        $common = @{ Database = $Context.DatabasePath; Provider = $Providers; Config = $Config; WarningAction = 'SilentlyContinue' }
        if ($request.Action -eq 'Add') { $request.ClassCode = "$($request.Form['ClassCode'])" }
        # De keuzelijst is ook op de server de grens: nooit een klas uit een zelfgemaakt formulier.
        if ($request.Action -in 'Move', 'Add' -and $request.ClassCode -notin @(Get-WebClass -Config $Config -Student (Get-StateStudent -Database $Context.DatabasePath))) {
            throw 'Kies een klas uit de lijst.'
        }
        $plan = switch ($request.Action) {
            'Move' { New-StudentPlan @common -InternalNumber $request.InternalNumber -ClassCode $request.ClassCode }
            'Leave' { New-StudentPlan @common -InternalNumber $request.InternalNumber -Leave }
            'Add' {
                # InternalNumber = opnieuw inschrijven, of het antwoord op 'is dit dezelfde leerling?' (nummer of NIEUW).
                $identity = Resolve-StudentIdentity -Student (ConvertTo-WebStudent -Form $request.Form) -Database $Context.DatabasePath -AlwaysAsk -Answer @{ '1' = "$($request.Form['InternalNumber'])" }
                if ($identity.Questions) {
                    $exception = [InvalidOperationException]::new('Deze naam lijkt op een leerling die al bestaat. Kies hieronder.')
                    $exception.Data['Questions'] = [object[]]$identity.Questions
                    throw $exception
                }
                New-StudentPlan @common -Student $identity.Students[0]
            }
            'Choice' {
                $choices = @(ConvertTo-WebChoice -Choice $request.Choice)
                if (-not $choices) { throw 'Beslis voor minstens één leerling.' }
                New-ClassChoicePlan @common -Choice $choices
            }
        }
        @{ Plan = $plan; Warnings = @() }
    }
}

function ConvertTo-WebStudent {
    <# .SYNOPSIS Leerling uit het formulier 'Leerling toevoegen', met Nederlandse foutmeldingen. #>
    param([Parameter(Mandatory)] [hashtable]$Form)

    $labels = [ordered]@{ FirstName = 'Voornaam'; LastName = 'Naam'; ClassCode = 'Klas' }
    $missing = @($labels.Keys | Where-Object { [string]::IsNullOrWhiteSpace("$($Form[$_])") } | ForEach-Object { $labels[$_] })
    if ($missing) { throw "Vul nog in: $($missing -join ', ')." }
    $studentArgs = @{}
    foreach ($field in $labels.Keys) { $studentArgs[$field] = "$($Form[$field])" }
    if ("$($Form['BirthDate'])") {
        $date = [datetime]::MinValue
        if (-not [datetime]::TryParseExact("$($Form['BirthDate'])", 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, 'None', [ref]$date)) { throw 'Geef een geldige geboortedatum of laat ze leeg.' }
        $studentArgs.BirthDate = $date
    }
    New-Student @studentArgs
}

function Get-WebClass {
    <# .SYNOPSIS Klassen waaruit gekozen mag worden: uit ClassProgression (klassen en doelen) en uit de state. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([hashtable]$Config, [object[]]$Student = @())

    $progression = if ($Config -and $Config['ClassProgression']) { $Config['ClassProgression'] } else { @{} }
    @($progression.Keys) + @($progression.Values | ForEach-Object { $_ }) + @($Student | Where-Object { $_ } | ForEach-Object { $_.ClassCode }) |
        Where-Object { $_ } | ForEach-Object { $_.Trim().ToUpperInvariant() } | Sort-Object -Unique
}

function Test-WebPlanWork {
    <# .SYNOPSIS Is er iets goed te keuren: acties op een platform, of enkel een wijziging in de state (bv. uitschrijven zonder account). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] $Plan)
    [bool]($Plan.Items -or $Plan.StateChanges)
}

function Get-WebPlanProblem {
    <# .SYNOPSIS Waarom een open plan niet meer uitgevoerd mag worden, of niets als het nog geldig is. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [hashtable]$Entry)

    if (@($Context.Plans.Values | Where-Object Status -EQ 'Running')) { return 'Er loopt al een andere uitvoering. Wacht tot die klaar is en maak een nieuw plan.' }
    if ($Entry.CreatedAt -lt [datetime]::UtcNow - $script:PlanLifetime) { return 'Dit plan is ouder dan een uur. Maak een nieuw plan.' }
    if (-not (Test-Path -LiteralPath $Context.ConfigPath) -or (Get-FileHash -LiteralPath $Context.ConfigPath).Hash -ne $Entry.ConfigHash) {
        return 'De configuratie is gewijzigd sinds dit plan gemaakt werd. Maak een nieuw plan.'
    }
    if ((Get-StateFingerprint -Database $Context.DatabasePath) -ne $Entry.Fingerprint) {
        return 'Er is sinds dit plan een andere run uitgevoerd, of gegevens of een extensie zijn gewijzigd. Maak een nieuw plan.'
    }
}

function Approve-WebPlan {
    <# .SYNOPSIS Zet een open plan op Running. $true = deze oproep mag uitvoeren; $false = niet (al gebruikt, geweigerd of onbekend). #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [string]$Id, [Parameter(Mandatory)] $User, [switch]$AllowMassDisable)

    [Threading.Monitor]::Enter($Context.SyncRoot)
    try {
        $entry = Get-WebPlan -Context $Context -Id $Id -User $User
        if (-not $entry -or $entry.Status -ne 'Open' -or -not (Test-WebPlanWork -Plan $entry.Plan)) { return $false }
        $problem = Get-WebPlanProblem -Context $Context -Entry $entry
        if ($problem) {
            $entry.Message = $problem
            $entry.Status = 'Refused'
            return $false
        }
        if ($entry.ConfirmLeave -and -not $AllowMassDisable) {
            $entry.Notice = 'Er is niets uitgevoerd. Vink aan dat de leerlingen uitgeschreven mogen worden.'
            return $false
        }
        $entry.MassDisable = [bool]$AllowMassDisable
        $entry.ApprovedAt = [datetime]::UtcNow
        $entry.Initiator = $User.Username
        $entry.Status = 'Running'
        $true
    }
    finally { [Threading.Monitor]::Exit($Context.SyncRoot) }
}

function Invoke-WebPlan {
    <# .SYNOPSIS Voert een goedgekeurd plan uit (op de achtergrond) en zet het resultaat op het plan. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [string]$Id)

    $entry = $Context.Plans[$Id]
    if (-not $entry -or $entry.Status -ne 'Running') { return }
    # Plan-ID erbij: twee uitvoeringen in dezelfde seconde mogen geen bestandsnaam delen.
    $stamp = "$(Get-Date -Format 'yyyyMMdd-HHmmss')-$($Id.Substring(0, 6))"
    $passwordPath = Join-Path $Context.OutputPath "wachtwoorden-$stamp.csv"
    $status = 'Failed'
    try {
        # Providers hier opnieuw laden: hun scriptblocks horen bij de runspace die ze uitvoert.
        $providers = @(Initialize-AccountProvider -Config $entry.Config -WarningAction SilentlyContinue)
        if ($entry.Plan.Kind -eq 'JaarOvergang') {
            $rollbackPath = Join-Path $Context.OutputPath "rollback-$stamp.csv"
            $entry.RollbackPath = (Export-StateSnapshot -Database $Context.DatabasePath -Path $rollbackPath -ColumnMap $entry.Config.ColumnMap -Confirm:$false).FullName
        }
        # Foutstroom apart houden: 'uitgevoerd maar state niet bijgewerkt' staat niet in de audit. (-ErrorVariable bevat ook opgevangen fouten.)
        $output = $entry.Plan | Invoke-SyncPlan -Database $Context.DatabasePath -Provider $providers -PasswordExportPath $passwordPath `
            -ExpectedState $entry.Fingerprint -Initiator $entry.Initiator -AllowMassDisable:$entry.MassDisable -Confirm:$false -WarningAction SilentlyContinue -ErrorAction Continue 2>&1
        $runErrors = @($output | Where-Object { $_ -is [Management.Automation.ErrorRecord] })
        $entry.RunId = ($output | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] }).RunId
        if ($runErrors) { $entry.Message = @($runErrors | ForEach-Object { "$_" } | Select-Object -Unique) -join ' ' }
        $status = 'Done'
    }
    catch {
        $entry.Message = $_.Exception.Message
        if ($_.Exception.Data['Refused']) {
            $status = 'Refused'
            if ($entry.RollbackPath) { Remove-Item -LiteralPath $entry.RollbackPath -Force; $entry.RollbackPath = $null }
        }
        else { $entry.RunId = (Get-WebCurrentRun -Context $Context -Entry $entry).RunId }
    }
    finally {
        if (Test-Path -LiteralPath $passwordPath) { $entry.PasswordPath = (Get-Item -LiteralPath $passwordPath).FullName }
        $entry.Status = $status   # als laatste: hierna toont de pagina het eindresultaat
    }
}

function Get-WebCurrentRun {
    <# .SYNOPSIS Run die bij een goedgekeurd plan hoort: laatste echte run sinds de goedkeuring. Dient ook voor de voortgang. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [hashtable]$Entry)

    $run = Get-StateRun -Database $Context.DatabasePath -Last 5 |
        Where-Object { -not $_.Preview -and $_.StartedAt.ToUniversalTime() -ge $Entry.ApprovedAt } | Select-Object -First 1
    if ($run) { $run } else { [pscustomobject]@{ RunId = $null; Succeeded = 0; Failed = 0; Skipped = 0 } }
}

function Get-WebConfig {
    <# .SYNOPSIS Config en namen van de ingeschakelde platformen, of de foutmelding. Pagina's die enkel lezen, blijven werken met een kapotte config. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context)

    $result = @{ Config = $null; Error = $null; Platforms = [string[]]@() }
    try {
        Assert-WebConfigFile $Context.ConfigPath
        $result.Config = Import-SchoolConfig -Path $Context.ConfigPath -Database $Context.DatabasePath
        $result.Platforms = [string[]]@($result.Config.Providers.Keys | Where-Object { $result.Config.Providers[$_].Enabled } | Sort-Object)
    }
    catch { $result.Error = $_.Exception.Message }
    $result
}

function Get-WebSchoolName {
    <# .SYNOPSIS Naam van de school voor de aanmeldpagina's; niets bij een ontbrekende of kapotte config. #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [hashtable]$Context)
    $config = (Get-WebConfig -Context $Context).Config
    if ($config) { "$($config.SchoolName)" }
}

function Get-WebPending {
    <# .SYNOPSIS Wie nog op een klaskeuze wacht, met geldige doelen. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] [hashtable]$Config)
    Get-PendingPromotion -Database $Context.DatabasePath -Config $(if ($Config) { $Config } else { @{} }) | Sort-Object ClassCode, LastName, FirstName, InternalNumber
}

function Get-WebStudentName {
    <# .SYNOPSIS Internnummer -> naam, voor rapporten (de audit bevat enkel internnummers). #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context)
    $names = @{}
    foreach ($s in Get-StateStudent -Database $Context.DatabasePath) { $names[$s.InternalNumber] = "$($s.FirstName) $($s.LastName)" }
    $names
}

function ConvertTo-WebSearchText {
    <# .SYNOPSIS Kleine letters zonder accenten, om op te zoeken. #>
    [OutputType([string])]
    param([AllowNull()] [string]$Text)
    ("$Text".Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', '').ToLowerInvariant()
}

function Get-WebStudentList {
    <# .SYNOPSIS Eén pagina leerlingen na zoeken (naam, nummer, gebruikersnaam) en filteren, met de keuzes voor de filters. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [AllowNull()] [string]$Search,
        [AllowNull()] [string]$ClassCode,
        [AllowNull()] [string]$Status,
        [AllowNull()] [string]$Page
    )

    if ($Status -notin 'actief', 'uitgeschreven', 'afwijkend', 'alle') { $Status = 'actief' }
    $web = Get-WebConfig -Context $Context
    $all = @(Get-StudentOverview -Database $Context.DatabasePath -Provider $web.Platforms)
    # Elk woord moet ergens voorkomen: 'peeters sara' vindt ook Sara Peeters.
    $words = @((ConvertTo-WebSearchText $Search) -split '\s+' | Where-Object { $_ })
    $found = foreach ($s in $all) {
        $keep = switch ($Status) { 'actief' { $s.Status -eq 'Active' } 'uitgeschreven' { $s.Status -eq 'Left' } 'afwijkend' { $s.Deviates } default { $true } }
        if (-not $keep -or ($ClassCode -and $s.ClassCode -ne $ClassCode)) { continue }
        if ($words) {
            $text = ConvertTo-WebSearchText "$($s.FirstName) $($s.LastName) $($s.InternalNumber) $($s.ListNumber) $(@($s.Accounts | ForEach-Object { $_.Username }) -join ' ')"
            if (@($words | Where-Object { -not $text.Contains($_) })) { continue }
        }
        $s
    }
    $found = @($found | Sort-Object LastName, FirstName, InternalNumber)
    $pages = [math]::Max(1, [int][math]::Ceiling($found.Count / $script:PageSize))
    $number = 1
    if (-not [int]::TryParse($Page, [ref]$number)) { $number = 1 }
    $number = [math]::Clamp($number, 1, $pages)

    @{
        ConfigError = $web.Error
        Platforms   = @($all | Select-Object -First 1 | ForEach-Object { $_.Accounts } | ForEach-Object { $_.Provider })
        Classes     = @($all | ForEach-Object { $_.ClassCode } | Sort-Object -Unique)
        Search      = "$Search".Trim()
        ClassCode   = $ClassCode
        Status      = $Status
        Total       = $found.Count
        Page        = $number
        PageCount   = $pages
        Students    = @($found | Select-Object -Skip (($number - 1) * $script:PageSize) -First $script:PageSize)
    }
}

function Get-WebStudent {
    <# .SYNOPSIS Alles voor de detailpagina van één leerling, of niets als het nummer onbekend is. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context, [AllowNull()] [string]$InternalNumber)

    if (-not $InternalNumber) { return }
    $web = Get-WebConfig -Context $Context
    $student = Get-StudentOverview -Database $Context.DatabasePath -Provider $web.Platforms -InternalNumber $InternalNumber
    if (-not $student) { return }
    $history = @(Get-StudentHistory -Database $Context.DatabasePath -InternalNumber $InternalNumber)
    $lastError = $null
    $solved = [Collections.Generic.HashSet[string]]::new()
    foreach ($h in $history) {   # nieuwste eerst: een latere geslaagde actie op hetzelfde platform heeft de fout opgelost
        if ($h.Status -eq 'Failed') { $lastError = @{ Entry = $h; Solved = $solved.Contains($h.Provider) }; break }
        if ($h.Status -eq 'Succeeded') { [void]$solved.Add($h.Provider) }
    }
    @{
        ConfigError = $web.Error
        Student     = $student
        History     = $history
        LastError   = $lastError
        Pending     = Get-WebPending -Context $Context -Config $web.Config | Where-Object InternalNumber -EQ $student.InternalNumber
        Classes     = @(Get-WebClass -Config $web.Config -Student (Get-StateStudent -Database $Context.DatabasePath))
    }
}

function Get-WebOverview {
    <# .SYNOPSIS Gegevens voor het overzicht en het formulier van de jaarovergang. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context)

    $db = $Context.DatabasePath
    $web = Get-WebConfig -Context $Context
    $config = $web.Config
    $all = @(Get-StudentOverview -Database $db -Provider $web.Platforms)
    $students = @($all | Where-Object Status -EQ 'Active')
    $deviations = @($all | ForEach-Object { $_.Accounts } | Where-Object { $_ -and $_.Deviation })
    $date = Get-NextEffectiveDate -Database $db -Config $(if ($config) { $config } else { @{} })
    $hasMapping = [bool]($config -and $config['ClassProgression'])

    @{
        SchoolName     = if ($config) { $config.SchoolName } else { 'Leerlingenbeheer' }
        ConfigError    = $web.Error
        Providers      = @(if ($config) { foreach ($name in $config.Providers.Keys | Sort-Object) { @{ Name = $name; Enabled = $config.Providers[$name].Enabled } } })
        StudentCount   = $students.Count
        Classes        = @($students | Group-Object ClassCode | Sort-Object Name)
        DeviatingCount = @($all | Where-Object Deviates).Count
        Deviations     = @($deviations | Group-Object Provider, Deviation | Sort-Object Name | ForEach-Object { @{ Provider = $_.Group[0].Provider; Deviation = $_.Group[0].Deviation; Count = $_.Count } })
        Runs           = @(Get-StateRun -Database $db -Last 5)
        EffectiveDate  = $date
        HasMapping     = $hasMapping
        SchoolYear     = Get-SchoolYear $date
        Promotable     = @(if ($hasMapping) { Get-WebPromotionGroup -Context $Context -Config $config -SchoolYear (Get-SchoolYear $date) })
        Pending        = @(Get-WebPending -Context $Context -Config $config)
    }
}

function Test-WebSecure {
    <#
    .SYNOPSIS
        Mag een geheim over deze verbinding? Ja op de server zelf (127.0.0.1) en achter een proxy die HTTPS meldt; niet over gewone HTTP van een andere computer.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()] [ipaddress]$RemoteAddress, [AllowNull()] [string]$HostHeader, [AllowNull()] [string]$ForwardedProto, [AllowNull()] [string]$ForwardedFor)

    if ($ForwardedProto) { return $ForwardedProto -eq 'https' }
    # Een proxy op deze server lijkt ook lokaal: herkenbaar aan de header of aan een andere naam in Host.
    if ($ForwardedFor -or -not $RemoteAddress) { return $false }
    if ($RemoteAddress.IsIPv4MappedToIPv6) { $RemoteAddress = $RemoteAddress.MapToIPv4() }
    [ipaddress]::IsLoopback($RemoteAddress) -and "$HostHeader" -match '\A(127\.0\.0\.1|localhost)(:\d+)?\z'
}

function Get-WebExtensionPage {
    <# .SYNOPSIS Gegevens voor de pagina Extensies: platformen, soorten en logboek. Een kapotte config geeft een lege lijst met de fout. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Context)

    $page = @{ Extensions = @(); Types = @(Get-ExtensionType); Log = @(Get-ExtensionLog -Database $Context.DatabasePath); Error = $null }
    try {
        Assert-WebConfigFile $Context.ConfigPath
        $page.Extensions = @(Get-Extension -Database $Context.DatabasePath -ConfigPath $Context.ConfigPath)
    }
    catch { $page.Error = $_.Exception }
    $page
}

function ConvertFrom-WebExtensionForm {
    <# .SYNOPSIS Instellingen uit de velden 'veld:<Naam>' en 'veld:<Naam>:<Onderdeel>' van het formulier. #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [hashtable]$Form, [Parameter(Mandatory)] $ExtensionType)

    $settings = @{}
    foreach ($field in $ExtensionType.Settings) {
        $key = "veld:$($field.Name)"
        switch ($field.Kind) {
            'Secret' { }
            'Boolean' { $settings[$field.Name] = [bool]$Form[$key] }
            'Map' { $settings[$field.Name] = @{}; foreach ($f in $field.Fields) { $settings[$field.Name][$f.Name] = "$($Form["${key}:$($f.Name)"])" } }
            default { $settings[$field.Name] = "$($Form[$key])" }
        }
    }
    $settings
}

function Invoke-WebExtensionAction {
    <# .SYNOPSIS Actie van de pagina Extensies. Geeft een melding terug (enkel bij testen), anders niets. #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        [Parameter(Mandatory)] $User,
        # Velden van het formulier, zonder het geheim.
        [Parameter(Mandatory)] [hashtable]$Form,
        [securestring]$Secret,
        # Resultaat van Test-WebSecure.
        [bool]$Secure
    )

    Assert-WebAdmin $User
    Assert-WebConfigFile $Context.ConfigPath
    $name = "$($Form['naam'])".Trim()
    $target = @{ Database = $Context.DatabasePath; ConfigPath = $Context.ConfigPath; Name = $name }
    $change = $target + @{ Initiator = $User.Username; Confirm = $false }
    switch ("$($Form['actie'])") {
        { $_ -in 'toevoegen', 'bewaren' } {
            $type = if ($_ -eq 'toevoegen') { "$($Form['soort'])" } else { (Get-Extension @target | Select-Object -ExpandProperty Type) }
            $definition = Get-ExtensionType | Where-Object Type -EQ $type
            if (-not $definition) { throw 'Deze extensie bestaat niet.' }
            if ($_ -eq 'toevoegen') { $change.Type = $definition.Type }
            Set-Extension @change -Settings (ConvertFrom-WebExtensionForm -Form $Form -ExtensionType $definition)
        }
        'aan' { Set-Extension @change -Enabled $true }
        'uit' { Set-Extension @change -Enabled $false }
        'verwijderen' { Remove-Extension @change }
        'testen' { "$name werkt: $((Test-Extension @target).AccountCount) account(s) gelezen. Er is niets gewijzigd." }
        'geheim' {
            if (-not $Secure) { throw 'Een geheim kun je enkel invullen op de server zelf (127.0.0.1) of via HTTPS.' }
            if (-not $Secret) { $Secret = [securestring]::new() }
            Set-ExtensionSecret @change -Key "$($Form['sleutel'])" -Value $Secret
        }
        'geheim-wissen' { Set-ExtensionSecret @change -Key "$($Form['sleutel'])" }
        default { throw 'Onbekende actie.' }
    }
}

function Get-WebExtensionFile {
    <# .SYNOPSIS Bestand van een extensie om te downloaden, of niets. Enkel het bestand uit de instellingen, nooit een pad uit de aanvraag. #>
    [CmdletBinding()]
    [OutputType([IO.FileInfo])]
    param([Parameter(Mandatory)] [hashtable]$Context, [Parameter(Mandatory)] [AllowEmptyString()] [string]$Name)

    $extension = (Get-WebExtensionPage -Context $Context).Extensions | Where-Object Name -EQ $Name
    if ($extension -and $extension.File -and [IO.File]::Exists($extension.File)) { Get-Item -LiteralPath $extension.File }
}

Export-ModuleMember -Function Test-WebSecure, Get-WebExtensionPage, ConvertFrom-WebExtensionForm, Invoke-WebExtensionAction, Get-WebExtensionFile, Initialize-WebContext, Get-WebDecision, Test-WebHost, Get-WebSetupState, Complete-WebSetup, Test-WebToken, New-WebSession, Get-WebSession, Remove-WebSession, Get-WebCookie,
Get-WebAccess, Get-WebReturnUrl, ConvertTo-WebSecret, Connect-WebSession, Set-WebOwnPassword, Invoke-WebUserAction, Get-WebPlan, Save-WebUpload, Add-WebPlan, Add-WebImport, Add-WebStudentPlan, Get-WebPlanProblem,
Approve-WebPlan, Invoke-WebPlan, Get-WebCurrentRun, Get-WebOverview, Get-WebStudentList, Get-WebStudent, Get-WebStudentName, Get-WebSchoolName, Get-WebConfig, Get-WebClass
