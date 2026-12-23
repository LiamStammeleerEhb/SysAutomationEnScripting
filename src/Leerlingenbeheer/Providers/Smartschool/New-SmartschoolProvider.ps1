function New-SmartschoolProvider {
    <#
    .SYNOPSIS
        Smartschool-provider (SOAP) volgens het providercontract. Zie docs/functions.md.
    .EXAMPLE
        $ss = New-SmartschoolProvider -Settings $config.Providers.Smartschool
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een providerobject; wijzigingen lopen via Invoke-ProviderOperation.')]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        # Providerblok uit de schoolconfig. Zie Get-Help voor sleutels en standaardwaarden.
        [Parameter(Mandatory)]
        [hashtable]$Settings
    )

    $context = @{
        Url                 = $Settings['Url']
        Namespace           = $Settings['Namespace']
        AccessCode          = if ($Settings['AccessCode']) { $Settings['AccessCode'] } else { $env:SMARTSCHOOL_ACCESSCODE }
        TimeoutSec          = $Settings['TimeoutSec']
        RootGroup           = if ($Settings['RootGroup']) { $Settings['RootGroup'] } else { 'Leerlingen' }
        BaseRole            = if ($Settings['BaseRole']) { [string]$Settings['BaseRole'] } else { '1' }
        DisableMethod       = if ($Settings['DisableMethod']) { $Settings['DisableMethod'] } else { 'Unregister' }
        ForcePasswordChange = if ($Settings.ContainsKey('ForcePasswordChange')) { [bool]$Settings['ForcePasswordChange'] } else { $true }
    }
    if (-not $context.Url) { throw "Smartschool: 'Url' ontbreekt in de config." }
    if (-not $context.AccessCode) { throw "Smartschool: geen AccessCode in config of `$env:SMARTSCHOOL_ACCESSCODE." }
    if ($context.DisableMethod -notin 'Unregister', 'Inactive') {
        throw "Smartschool: DisableMethod moet 'Unregister' of 'Inactive' zijn."
    }

    # Geen GetNewClosure(): dat koppelt de scriptblocks los van de module (private functies onzichtbaar).
    New-AccountProvider -Name 'Smartschool' -Context $context `
        -GetState {
            param($Context)
            $json = Invoke-SmartschoolCall -Settings $Context -Method 'getAllAccountsExtended' `
                -Parameters ([ordered]@{ code = $Context.RootGroup; recursive = '1' })
            @($json | ConvertFrom-Json) | Where-Object { "$($_.basisrol)" -eq $Context.BaseRole } | ForEach-Object {
                [pscustomobject]@{
                    ExternalId     = $_.gebruikersnaam   # de API kent geen ander vast ID dan gebruikersnaam en intern nummer
                    InternalNumber = "$($_.internnummer)"
                    Username       = $_.gebruikersnaam
                    ClassCode      = $_.klas
                    Enabled        = $_.status -eq 'active'
                }
            }
        } `
        -NewAccount {
            param($Context, $Student, $Username, [securestring]$Password, $EffectiveDate, $AccountId)
            $id = $Student.InternalNumber
            # saveUser overschrijft een bestaand account zonder te waarschuwen: eerst kijken.
            $existing = if ($AccountId) {
                $found = Get-SmartschoolStudent -Context $Context -Identifier $AccountId
                if ($found -and $found.Username -eq $AccountId) { $found }   # userIdentifier kan ook een intern nummer zijn
            }
            if (-not $existing) {
                # Bezette naam of bezet nummer: enkel overnemen als allebei kloppen, dan maakten wij het (bv. een run die uitviel).
                foreach ($identifier in $Username, $id) {
                    $found = Get-SmartschoolStudent -Context $Context -Identifier $identifier
                    if (-not $found) { continue }
                    if ($found.Username -ne $Username -or $found.InternalNumber -ne $id) {
                        throw "Smartschool: '$identifier' is al in gebruik door '$($found.Username)' (intern nummer '$($found.InternalNumber)') en is niet gekoppeld aan deze leerling. Er is niets gewijzigd."
                    }
                    $existing = $found
                }
            }
            $name = if ($existing) { $existing.Username } else { $Username }
            $class = [ordered]@{ userIdentifier = $name; class = $Student.ClassCode; officialDate = ConvertTo-SmartschoolDate $EffectiveDate }
            if ($existing -and $existing.Enabled) {
                # Al actief, dus in gebruik: gebruikersnaam, wachtwoord en gegevens niet aanraken.
                if ($existing.ClassCode -ne $Student.ClassCode) { Invoke-SmartschoolCall -Settings $Context -Method 'saveUserToClass' -Parameters $class | Out-Null }
                return New-AccountResult -ExternalId $name -Username $name -PasswordSet $false
            }

            $plain = if ($Password) { ConvertFrom-SecureString $Password -AsPlainText } else { '' }   # enkel op het moment van verzenden
            # Een bestaand account krijgt geen saveUser: dat zou zijn gegevens overschrijven.
            # Volgorde = signatuur uit de API-documentatie (rpc-stijl). Een nieuw account krijgt meteen zijn wachtwoord:
            # mislukt een latere stap, dan bestaat er nooit een actief account met een onbekend wachtwoord.
            $user = [ordered]@{
                internnumber = $id; username = $name; passwd1 = $plain; passwd2 = ''; passwd3 = ''
                name = $Student.FirstName; surname = $Student.LastName; extranames = ''; initials = ''; sex = ''
                birthday = if ($Student.BirthDate) { ([datetime]$Student.BirthDate).ToString('yyyy-MM-dd') } else { '' }
                birthplace = ''; birthcountry = ''; address = ''; postalCode = ''; location = ''; country = ''
                email = ''; mobilephone = ''; homephone = ''; fax = ''; prn = ''; stamboeknummer = ''
                basisrol = $Context.BaseRole; untis = ''
            }
            if (-not $existing) { Invoke-SmartschoolCall -Settings $Context -Method 'saveUser' -Parameters $user | Out-Null }
            $passwordSet = [bool]$Password -and -not $existing
            try {
                if ($Password) {
                    Invoke-SmartschoolCall -Settings $Context -Method 'savePassword' -Parameters ([ordered]@{
                            userIdentifier = $name; password = $plain; accountType = 0
                            changePasswordAtNextLogin = [int]$Context.ForcePasswordChange
                        }) | Out-Null
                    $passwordSet = $true
                }
                Invoke-SmartschoolCall -Settings $Context -Method 'saveUserToClass' -Parameters $class | Out-Null
                # Als laatste: een uitgeschreven of inactieve leerling wordt pas actief als klas en wachtwoord juist staan.
                Invoke-SmartschoolCall -Settings $Context -Method 'setAccountStatus' -Parameters ([ordered]@{
                        userIdentifier = $name; accountStatus = 'active'
                    }) | Out-Null
            }
            catch {
                $_.Exception.Data['Account'] = New-AccountResult -ExternalId $name -Username $name -PasswordSet $passwordSet
                throw
            }
            New-AccountResult -ExternalId $name -Username $name -PasswordSet $passwordSet
        } `
        -DisableAccount {
            param($Context, $AccountId, $EffectiveDate)
            if ($Context.DisableMethod -eq 'Inactive') {
                Invoke-SmartschoolCall -Settings $Context -Method 'setAccountStatus' -Parameters ([ordered]@{
                        userIdentifier = $AccountId; accountStatus = 'inactive'
                    }) | Out-Null
            }
            else {
                Invoke-SmartschoolCall -Settings $Context -Method 'unregisterStudent' -Parameters ([ordered]@{
                        userIdentifier = $AccountId; officialDate = ConvertTo-SmartschoolDate $EffectiveDate
                    }) | Out-Null
            }
        } `
        -MoveClass {
            param($Context, $AccountId, $ClassCode, $EffectiveDate)
            Invoke-SmartschoolCall -Settings $Context -Method 'saveUserToClass' -Parameters ([ordered]@{
                    userIdentifier = $AccountId; class = $ClassCode; officialDate = ConvertTo-SmartschoolDate $EffectiveDate
                }) | Out-Null
        }
}
