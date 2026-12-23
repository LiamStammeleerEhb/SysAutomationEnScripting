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
                    InternalNumber = "$($_.internnummer)"
                    Username       = $_.gebruikersnaam
                    ClassCode      = $_.klas
                    Enabled        = $_.status -eq 'active'
                }
            }
        } `
        -NewAccount {
            param($Context, $Student, $Username, [securestring]$Password, $EffectiveDate)
            $id = $Student.InternalNumber
            # saveUser overschrijft een bestaand account zonder te waarschuwen: eerst kijken.
            $existing = Get-SmartschoolStudent -Context $Context -InternalNumber $id
            $name = if ($existing) { $existing.Username } else { $Username }
            $class = [ordered]@{ userIdentifier = $id; class = $Student.ClassCode; officialDate = ConvertTo-SmartschoolDate $EffectiveDate }
            if ($existing -and $existing.Enabled) {
                # Al actief, dus in gebruik: gebruikersnaam, wachtwoord en gegevens niet aanraken.
                if ($existing.ClassCode -ne $Student.ClassCode) { Invoke-SmartschoolCall -Settings $Context -Method 'saveUserToClass' -Parameters $class | Out-Null }
                return New-AccountResult -Username $name -PasswordSet $false
            }

            $plain = if ($Password) { ConvertFrom-SecureString $Password -AsPlainText } else { '' }   # enkel op het moment van verzenden
            # Volgorde = signatuur uit de API-documentatie (rpc-stijl). Een nieuw account krijgt meteen zijn wachtwoord:
            # mislukt een latere stap, dan bestaat er nooit een actief account met een onbekend wachtwoord.
            $user = [ordered]@{
                internnumber = $id; username = $name; passwd1 = if ($existing) { '' } else { $plain }; passwd2 = ''; passwd3 = ''
                name = $Student.FirstName; surname = $Student.LastName; extranames = ''; initials = ''; sex = ''
                birthday = if ($Student.BirthDate) { ([datetime]$Student.BirthDate).ToString('yyyy-MM-dd') } else { '' }
                birthplace = ''; birthcountry = ''; address = ''; postalCode = ''; location = ''; country = ''
                email = ''; mobilephone = ''; homephone = ''; fax = ''; prn = ''; stamboeknummer = ''
                basisrol = $Context.BaseRole; untis = ''
            }
            Invoke-SmartschoolCall -Settings $Context -Method 'saveUser' -Parameters $user | Out-Null
            $passwordSet = [bool]$Password -and -not $existing
            try {
                if ($Password) {
                    Invoke-SmartschoolCall -Settings $Context -Method 'savePassword' -Parameters ([ordered]@{
                            userIdentifier = $id; password = $plain; accountType = 0
                            changePasswordAtNextLogin = [int]$Context.ForcePasswordChange
                        }) | Out-Null
                    $passwordSet = $true
                }
                Invoke-SmartschoolCall -Settings $Context -Method 'saveUserToClass' -Parameters $class | Out-Null
                # Als laatste: een uitgeschreven of inactieve leerling wordt pas actief als klas en wachtwoord juist staan.
                Invoke-SmartschoolCall -Settings $Context -Method 'setAccountStatus' -Parameters ([ordered]@{
                        userIdentifier = $id; accountStatus = 'active'
                    }) | Out-Null
            }
            catch {
                $_.Exception.Data['Account'] = New-AccountResult -Username $name -PasswordSet $passwordSet
                throw
            }
            New-AccountResult -Username $name -PasswordSet $passwordSet
        } `
        -DisableAccount {
            param($Context, $InternalNumber, $EffectiveDate)
            if ($Context.DisableMethod -eq 'Inactive') {
                Invoke-SmartschoolCall -Settings $Context -Method 'setAccountStatus' -Parameters ([ordered]@{
                        userIdentifier = $InternalNumber; accountStatus = 'inactive'
                    }) | Out-Null
            }
            else {
                Invoke-SmartschoolCall -Settings $Context -Method 'unregisterStudent' -Parameters ([ordered]@{
                        userIdentifier = $InternalNumber; officialDate = ConvertTo-SmartschoolDate $EffectiveDate
                    }) | Out-Null
            }
        } `
        -MoveClass {
            param($Context, $InternalNumber, $ClassCode, $EffectiveDate)
            Invoke-SmartschoolCall -Settings $Context -Method 'saveUserToClass' -Parameters ([ordered]@{
                    userIdentifier = $InternalNumber; class = $ClassCode; officialDate = ConvertTo-SmartschoolDate $EffectiveDate
                }) | Out-Null
        }
}
