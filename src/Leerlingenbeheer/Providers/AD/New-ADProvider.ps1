function New-ADProvider {
    <#
    .SYNOPSIS
        Active Directory-provider volgens het providercontract. Zie docs/functions.md.
    .EXAMPLE
        $ad = New-ADProvider -Settings $config.Providers.AD
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een providerobject; wijzigingen lopen via Invoke-ProviderOperation.')]
    [OutputType('Leerlingenbeheer.Provider')]
    param(
        # Providerblok uit de schoolconfig. Zie docs/functions.md voor sleutels en standaardwaarden.
        [Parameter(Mandatory)]
        [hashtable]$Settings
    )

    foreach ($key in 'StudentsOU', 'DisabledOU', 'UpnSuffix') {
        if (-not $Settings[$key]) { throw "AD: '$key' ontbreekt in de config." }
    }
    if (-not (Get-Command -Name 'Get-ADUser' -ErrorAction Ignore)) {
        throw 'AD: ActiveDirectory-module (RSAT) niet gevonden.'
    }

    $adParams = @{}
    if ($Settings['Server']) { $adParams.Server = $Settings['Server'] }

    $context = @{
        StudentsOU          = $Settings['StudentsOU']
        DisabledOU          = $Settings['DisabledOU']
        UpnSuffix           = $Settings['UpnSuffix']
        ClassGroupFormat    = $Settings['ClassGroupFormat']
        ForcePasswordChange = if ($Settings.ContainsKey('ForcePasswordChange')) { [bool]$Settings['ForcePasswordChange'] } else { $true }
        AdParams            = $adParams
    }

    # Geen GetNewClosure(): dat koppelt de scriptblocks los van de module (private functies onzichtbaar).
    New-AccountProvider -Name 'AD' -Context $context -NoEffectiveDate `
        -GetState {
            param($Context)
            $ad = $Context.AdParams
            foreach ($base in $Context.StudentsOU, $Context.DisabledOU) {
                Get-ADUser @ad -Filter * -SearchBase $base -Properties employeeID | ForEach-Object {
                    [pscustomobject]@{
                        ExternalId     = "$($_.ObjectGUID)"
                        InternalNumber = "$($_.employeeID)"   # enkel een label op accounts die wij maakten
                        Username       = $_.SamAccountName
                        ClassCode      = Get-ADStudentClass -Context $Context -DistinguishedName $_.DistinguishedName
                        Enabled        = [bool]$_.Enabled
                    }
                }
            }
        } `
        -NewAccount {
            param($Context, $Student, $Username, [securestring]$Password, $EffectiveDate, $AccountId)
            $null = $EffectiveDate   # geen betekenis in AD
            $ad = $Context.AdParams
            $classOU = Resolve-ADClassOU -Context $Context -ClassCode $Student.ClassCode
            $user = if ($AccountId) { Find-ADStudentUser -Context $Context -AccountId $AccountId }
            if (-not $user) {
                # Is de naam al bezet, dan enkel overnemen als wij dat account zelf maakten (bv. een run die uitviel).
                $user = Find-ADStudentUser -Context $Context -Username $Username
                if ($user -and "$($user.employeeID)" -ne $Student.InternalNumber) { throw "AD: gebruikersnaam '$Username' bestaat al en is niet gekoppeld aan deze leerling. Er is niets gewijzigd." }
            }

            if (-not $user) {
                $new = @{
                    SamAccountName    = $Username
                    UserPrincipalName = "$Username@$($Context.UpnSuffix)"
                    Name              = $Username   # uniek in de OU, ook bij gelijke namen
                    DisplayName       = "$($Student.FirstName) $($Student.LastName)"
                    GivenName         = $Student.FirstName
                    Surname           = $Student.LastName
                    EmployeeID        = "$($Student.InternalNumber)"
                    Path              = $classOU
                    Enabled           = [bool]$Password   # AD weigert een actief account zonder wachtwoord
                }
                if ($Password) {
                    $new.AccountPassword = $Password
                    $new.ChangePasswordAtLogon = $Context.ForcePasswordChange
                }
                $user = New-ADUser @ad @new -PassThru
                try { Set-ADStudentClassGroup -Context $Context -User $user -NewClassCode $Student.ClassCode }
                catch {
                    # Het account bestaat al met dit wachtwoord: dat mag niet verloren gaan.
                    $_.Exception.Data['Account'] = New-AccountResult -ExternalId "$($user.ObjectGUID)" -Username $Username -PasswordSet ([bool]$Password)
                    throw
                }
                return New-AccountResult -ExternalId "$($user.ObjectGUID)" -Username $Username -PasswordSet ([bool]$Password)
            }

            # Bestaand account hergebruiken: de gebruikersnaam blijft die van AD. Eerst groep en OU, dan pas aanzetten.
            $oldClass = Get-ADStudentClass -Context $Context -DistinguishedName $user.DistinguishedName
            Set-ADStudentClassGroup -Context $Context -User $user -OldClassCode $oldClass -NewClassCode $Student.ClassCode
            if ((Get-ADParentPath $user.DistinguishedName) -ne $classOU) {
                Move-ADObject @ad -Identity $user -TargetPath $classOU
                $user = Find-ADStudentUser -Context $Context -AccountId "$($user.ObjectGUID)" -Required   # de DN is gewijzigd
            }
            # Was het al actief, dan is het in gebruik: wachtwoord niet aanraken.
            if ($user.Enabled) { return New-AccountResult -ExternalId "$($user.ObjectGUID)" -Username $user.SamAccountName -PasswordSet $false }
            if ($Password) { Set-ADAccountPassword @ad -Identity $user -Reset -NewPassword $Password }
            try {
                if ($Password -and $Context.ForcePasswordChange) { Set-ADUser @ad -Identity $user -ChangePasswordAtLogon $true }
                Enable-ADAccount @ad -Identity $user
            }
            catch {
                $_.Exception.Data['Account'] = New-AccountResult -ExternalId "$($user.ObjectGUID)" -Username $user.SamAccountName -PasswordSet ([bool]$Password)
                throw
            }
            New-AccountResult -ExternalId "$($user.ObjectGUID)" -Username $user.SamAccountName -PasswordSet ([bool]$Password)
        } `
        -DisableAccount {
            param($Context, $AccountId)
            $ad = $Context.AdParams
            $user = Find-ADStudentUser -Context $Context -AccountId $AccountId -Required
            $oldClass = Get-ADStudentClass -Context $Context -DistinguishedName $user.DistinguishedName
            if ($user.Enabled) { Disable-ADAccount @ad -Identity $user }
            Set-ADStudentClassGroup -Context $Context -User $user -OldClassCode $oldClass
            if ((Get-ADParentPath $user.DistinguishedName) -ne $Context.DisabledOU) {
                Move-ADObject @ad -Identity $user -TargetPath $Context.DisabledOU
            }
        } `
        -MoveClass {
            param($Context, $AccountId, $ClassCode)
            $ad = $Context.AdParams
            $classOU = Resolve-ADClassOU -Context $Context -ClassCode $ClassCode
            $user = Find-ADStudentUser -Context $Context -AccountId $AccountId -Required
            $oldClass = Get-ADStudentClass -Context $Context -DistinguishedName $user.DistinguishedName
            # Groep vóór OU: mislukt de groep, dan staat de leerling nog in de oude klas en herhaalt een volgende run alles.
            Set-ADStudentClassGroup -Context $Context -User $user -OldClassCode $oldClass -NewClassCode $ClassCode
            if ((Get-ADParentPath $user.DistinguishedName) -ne $classOU) { Move-ADObject @ad -Identity $user -TargetPath $classOU }
        } `
        -EnsureClass {
            param($Context, $ClassCode)
            $ad = $Context.AdParams
            $dn = "OU=$ClassCode,$($Context.StudentsOU)"
            try { Get-ADOrganizationalUnit @ad -Identity $dn | Out-Null }
            catch { New-ADOrganizationalUnit @ad -Name $ClassCode -Path $Context.StudentsOU }
            if ($Context.ClassGroupFormat) {
                $group = $Context.ClassGroupFormat -f $ClassCode
                try { Get-ADGroup @ad -Identity $group | Out-Null }
                catch { New-ADGroup @ad -Name $group -SamAccountName $group -GroupScope Global -GroupCategory Security -Path $dn }
            }
            $dn
        }
}
