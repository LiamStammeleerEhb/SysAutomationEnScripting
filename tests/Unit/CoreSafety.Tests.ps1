# Kern en echte providers samen, tegen nabootsingen die hun toestand onthouden: zo blijkt of de kern gebruikt wat een provider teruggeeft.
BeforeAll {
    $script:stubs = @{
        'Get-ADUser'               = 'param($Identity, $Filter, $SearchBase, $Properties, $Server)'
        'Get-ADOrganizationalUnit' = 'param($Identity, $Server)'
        'Get-ADGroup'              = 'param($Identity, $Filter, $Server)'
        'New-ADUser'               = 'param($SamAccountName, $UserPrincipalName, $Name, $DisplayName, $GivenName, $Surname, $EmployeeID, $Path, $Enabled, $AccountPassword, $ChangePasswordAtLogon, [switch]$PassThru, $Server)'
        'Set-ADUser'               = 'param($Identity, $ChangePasswordAtLogon, $Server)'
        'Set-ADAccountPassword'    = 'param($Identity, [switch]$Reset, $NewPassword, $Server)'
        'Enable-ADAccount'         = 'param($Identity, $Server)'
        'Disable-ADAccount'        = 'param($Identity, $Server)'
        'Move-ADObject'            = 'param($Identity, $TargetPath, [switch]$PassThru, $Server)'
        'Add-ADGroupMember'        = 'param($Identity, $Members, $Server)'
        'Remove-ADGroupMember'     = '[CmdletBinding(SupportsShouldProcess)] param($Identity, $Members, $Server)'
    }
    $script:made = @(foreach ($name in $stubs.Keys) {
            if (-not (Get-Command $name -ErrorAction Ignore)) { Set-Item "function:global:$name" ([scriptblock]::Create($stubs[$name])); $name }
        })

    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
    . "$PSScriptRoot/Fakes/New-FakeGraph.ps1"
    Import-Module "$PSScriptRoot/../../mock/smartschool/MockHandlers.psm1" -Force

    function New-TestStudent($Id, $First, $Last, $Class) { New-Student -InternalNumber $Id -FirstName $First -LastName $Last -ClassCode $Class }
    function Add-TestAccount($Id, $Name, $Ou, [bool]$Enabled = $true, [string[]]$Group = @()) {
        $dir.Users[$Name] = @{ Id = $Id; Ou = $Ou; Enabled = $Enabled; Password = 'eigen'; Groups = [Collections.Generic.List[string]]::new($Group) }
    }
    function Invoke-List($Student, [hashtable]$Extra = @{}) {
        $script:export = Join-Path $TestDrive "pw-$([guid]::NewGuid()).csv"
        New-SyncPlan -Student $Student -Database $db -Provider $provider -Full -WarningAction SilentlyContinue |
            Invoke-SyncPlan -Database $db -Provider $provider -PasswordExportPath $export -WarningAction SilentlyContinue @Extra
    }
    # Het account is al gekoppeld aan de leerling, met zijn ID op het platform.
    function Add-Link($Student, $Provider, $Username, $ExternalId) {
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $Student; p = $Provider; u = $Username; x = $ExternalId } {
            Set-StateStudent -Database $db -Student $s -Status Left
            Set-StateAccount -Database $db -Provider $p -InternalNumber $s.InternalNumber -Username $u -ClassCode $s.ClassCode -Enabled $false -ExternalId $x
        }
    }
    function Get-Exported { if (Test-Path $export) { @(Import-Csv $export -Delimiter ';') } }
}

AfterAll { foreach ($name in $made) { Remove-Item "function:global:$name" -ErrorAction Ignore } }

Describe 'Kern met AD-provider' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $script:base = 'OU=Leerlingen,DC=school,DC=lan'
        $script:gone = 'OU=Uitgeschreven,DC=school,DC=lan'
        $script:dir = @{ Users = @{}; Groups = [Collections.Generic.List[string]]@('LL-1AA', 'LL-2AA') }
        Mock -ModuleName Leerlingenbeheer Get-ADOrganizationalUnit { [pscustomobject]@{ DistinguishedName = $Identity } }
        Mock -ModuleName Leerlingenbeheer Get-ADGroup { $n = ($Filter -split "'")[1]; if ($n -in $dir.Groups) { [pscustomobject]@{ SamAccountName = $n; DistinguishedName = "CN=$n,DC=x" } } }
        Mock -ModuleName Leerlingenbeheer Get-ADUser {
            $name = if ($Identity) { $Identity -replace '^guid-' } else { ($Filter -split "'")[1] }
            foreach ($n in @($dir.Users.Keys | Where-Object { $_ -eq $name })) {
                $u = $dir.Users[$n]
                [pscustomobject]@{ ObjectGUID = "guid-$n"; SamAccountName = $n; employeeID = $u.Id; DistinguishedName = "CN=$n,$($u.Ou)"; Enabled = $u.Enabled; memberOf = @($u.Groups | ForEach-Object { "CN=$_,DC=x" }) }
            }
        }
        Mock -ModuleName Leerlingenbeheer New-ADUser {
            $plain = [Net.NetworkCredential]::new('', $AccountPassword).Password
            $dir.Users[$SamAccountName] = @{ Id = $EmployeeID; Ou = $Path; Enabled = $Enabled; Password = $plain; Groups = [Collections.Generic.List[string]]::new() }
            [pscustomobject]@{ ObjectGUID = "guid-$SamAccountName"; SamAccountName = $SamAccountName; DistinguishedName = "CN=$SamAccountName,$Path"; Enabled = $Enabled }
        }
        Mock -ModuleName Leerlingenbeheer Set-ADUser { }
        Mock -ModuleName Leerlingenbeheer Set-ADAccountPassword { $dir.Users[$Identity.SamAccountName].Password = [Net.NetworkCredential]::new('', $NewPassword).Password }
        Mock -ModuleName Leerlingenbeheer Enable-ADAccount { $dir.Users[$Identity.SamAccountName].Enabled = $true }
        Mock -ModuleName Leerlingenbeheer Disable-ADAccount { $dir.Users[$Identity.SamAccountName].Enabled = $false }
        Mock -ModuleName Leerlingenbeheer Move-ADObject { $dir.Users[$Identity.SamAccountName].Ou = $TargetPath }
        Mock -ModuleName Leerlingenbeheer Add-ADGroupMember { $dir.Users[$Members].Groups.Add($Identity) }
        Mock -ModuleName Leerlingenbeheer Remove-ADGroupMember { [void]$dir.Users[$Members].Groups.Remove($Identity) }
        $provider = New-ADProvider -Settings @{ StudentsOU = $base; DisabledOU = $gone; UpnSuffix = 'school.lan'; ClassGroupFormat = 'LL-{0}' }
        $jan = New-TestStudent 1001 'Jan' 'Dupont' '1AA'
    }

    It 'actief bestaand account: eigen wachtwoord en echte naam, ook in de state, met melding in de audit' {
        Add-TestAccount 1001 'jdupont' "OU=1AA,$base"
        Add-Link $jan AD 'jdupont' 'guid-jdupont'
        $run = Invoke-List $jan
        $run.Status | Should -Be 'Succeeded'
        $dir.Users.Keys | Should -Be 'jdupont'
        $dir.Users.jdupont.Password | Should -Be 'eigen'
        $dir.Users.jdupont.Groups | Should -Be 'LL-1AA'
        (Get-StateAccount -Database $db).Username | Should -Be 'jdupont'
        $run.Audit.message | Should -Match 'wachtwoord behouden'
        "$($run.Audit.message)" | Should -Not -Match 'jdupont'
        Test-Path $export | Should -BeFalse
    }

    It 'uitgeschakeld bestaand account: nieuw wachtwoord, op de lijst met de echte naam' {
        Add-TestAccount 1001 'jdupont' $gone $false
        Add-Link $jan AD 'jdupont' 'guid-jdupont'
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        $dir.Users.jdupont.Enabled | Should -BeTrue
        $dir.Users.jdupont.Ou | Should -Be "OU=1AA,$base"
        (Get-Exported).Gebruikersnaam | Should -Be 'jdupont'
        (Get-Exported).Startwachtwoord | Should -Be $dir.Users.jdupont.Password
    }

    It 'groep ontbreekt bij een nieuw account: wachtwoord blijft bekend en de volgende run herstelt de groep' {
        $dir.Groups.Clear()
        (Invoke-List $jan).Status | Should -Be 'Failed'
        (Get-Exported).Startwachtwoord | Should -Be $dir.Users.'jan.dupont'.Password
        $first = $dir.Users.'jan.dupont'.Password

        $dir.Groups.Add('LL-1AA')
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        $dir.Users.'jan.dupont'.Groups | Should -Be 'LL-1AA'
        $dir.Users.'jan.dupont'.Password | Should -Be $first
        Test-Path $export | Should -BeFalse
    }

    It 'groep ontbreekt bij een klaswissel: de volgende run zet alles recht' {
        Invoke-List $jan | Out-Null
        [void]$dir.Groups.Remove('LL-2AA')
        $jan.ClassCode = '2AA'
        (Invoke-List $jan).Status | Should -Be 'Failed'
        $dir.Users.'jan.dupont'.Ou | Should -Be "OU=1AA,$base"
        $dir.Users.'jan.dupont'.Groups | Should -Be 'LL-1AA'

        $dir.Groups.Add('LL-2AA')
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        $dir.Users.'jan.dupont'.Ou | Should -Be "OU=2AA,$base"
        $dir.Users.'jan.dupont'.Groups | Should -Be 'LL-2AA'
    }
}

Describe 'Invoke-ProviderOperation' {
    It 'een niet-stoppende fout van een cmdlet telt als mislukt' {
        $result = InModuleScope Leerlingenbeheer {
            $p = New-AccountProvider -Name 'Test' -GetState { } -NewAccount { } -DisableAccount { } -MoveClass { Get-Item '/bestaat/niet' }
            Invoke-ProviderOperation $p MoveClass -ArgumentList '1', '1AA'
        }
        $result.Status | Should -Be 'Failed'
        $result.Error | Should -Match 'bestaat'
    }
}

Describe 'Kern met Graph-provider' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $script:g = New-FakeGraph
        Mock -ModuleName Leerlingenbeheer Invoke-GraphRequest { Invoke-FakeGraph $g $Method $Path $Body }
        Mock -ModuleName Leerlingenbeheer Start-Sleep { }
        $provider = New-GraphProvider -Settings @{ TenantId = 't'; ClientId = 'c'; UpnSuffix = 'school.be'; CertificatePath = '/x.pfx'; ClassGroupFormat = 'LL-{0}' }
        $jan = New-TestStudent 1001 'Jan' 'Dupont' '1AA'
    }

    It 'actief bestaand account: geen wachtwoordreset, echte naam in de state, ontbrekende groep hersteld' {
        $u = Add-FakeGraphUser $g -Upn 'jdupont@school.be' -EmployeeId '1001' -Department '1AA'
        Add-Link $jan Graph 'jdupont' $u.id
        $group = Add-FakeGraphGroup $g 'LL-1AA'
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        @($g.Calls | Where-Object { $_.Body -and $_.Body.Contains('passwordProfile') }) | Should -BeNullOrEmpty
        $group.Members | Should -Contain $u.id
        (Get-StateAccount -Database $db).Username | Should -Be 'jdupont'
        Test-Path $export | Should -BeFalse
    }

    It 'groep ontbreekt: wachtwoord blijft bekend, en ook na een klaswissel herstelt de volgende run' {
        (Invoke-List $jan).Status | Should -Be 'Failed'
        (Get-Exported).Startwachtwoord | Should -Be ($g.Calls | Where-Object { $_.Method -eq 'Post' -and $_.Path -eq '/users' }).Body.passwordProfile.password
        $g1 = Add-FakeGraphGroup $g 'LL-1AA'
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        $g1.Members | Should -HaveCount 1

        $jan.ClassCode = '2AA'
        (Invoke-List $jan).Status | Should -Be 'Failed'
        $g.Users[0].department | Should -Be '1AA'
        $g2 = Add-FakeGraphGroup $g 'LL-2AA'
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        $g.Users[0].department | Should -Be '2AA'
        $g1.Members | Should -HaveCount 0
        $g2.Members | Should -HaveCount 1
    }
}

Describe 'Kern met Smartschool-provider' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $script:school = New-MockState
        $script:sent = [Collections.Generic.List[object]]::new()
        $script:failOn = ''
        Mock -ModuleName Leerlingenbeheer Invoke-SmartschoolCall {
            $p = @{ accesscode = 'x' }
            foreach ($k in $Parameters.Keys) { $p[$k] = $Parameters[$k] }
            $sent.Add(@{ Method = $Method; Parameters = $p })
            if ($Method -eq $failOn) { throw "Smartschool ${Method}: verbinding mislukt." }
            $value = Invoke-MockMethod -State $school -AccessCode 'x' -Method $Method -Parameters $p
            if ($value -match '^\d+$' -and $value -ne '0') { throw "Smartschool ${Method}: fout $value - $($school.ErrorCodes[$value])." }
            $value
        }
        $provider = New-SmartschoolProvider -Settings @{ Url = 'http://x'; AccessCode = 'x' }
        $jan = New-TestStudent 1001 'Jan' 'Dupont' '1AA'
        function Add-SchoolUser([string]$Status = 'active') {
            $school.Users['1001'] = @{ InternalNumber = '1001'; Username = 'jdupont'; FirstName = 'Jan'; LastName = 'Dupont'; BaseRole = '1'; Status = $Status; Class = '1AA'
                ClassHistory = [Collections.Generic.List[object]]::new(); HasPassword = $true; MustChangePassword = $false; UnregisteredAt = $null }
        }
    }

    It 'actief bestaand account wordt enkel gelezen' {
        Add-SchoolUser
        Add-Link $jan Smartschool 'jdupont' 'jdupont'
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        $sent.Method | Should -Be 'getUserDetails'
        (Get-StateAccount -Database $db).Username | Should -Be 'jdupont'
        Test-Path $export | Should -BeFalse
    }

    It 'uitgeschreven account: behoudt zijn naam en krijgt een nieuw wachtwoord' {
        Add-SchoolUser 'unregistered'
        Add-Link $jan Smartschool 'jdupont' 'jdupont'
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        $school.Users['1001'].Username | Should -Be 'jdupont'
        $school.Users['1001'].Status | Should -Be 'active'
        (Get-Exported).Gebruikersnaam | Should -Be 'jdupont'
    }

    It 'fout na het aanmaken: het wachtwoord van het nieuwe account staat op de lijst' {
        $script:failOn = 'saveUserToClass'
        (Invoke-List $jan).Status | Should -Be 'Failed'
        (Get-Exported).Startwachtwoord | Should -Be ($sent | Where-Object Method -EQ 'saveUser').Parameters.passwd1
        $script:failOn = ''
        (Invoke-List $jan).Status | Should -Be 'Succeeded'
        $school.Users['1001'].Class | Should -Be '1AA'
        Test-Path $export | Should -BeFalse
    }

    It 'wijzigt niets als niet na te gaan is of het account bestaat' {
        $script:failOn = 'getUserDetails'
        (Invoke-List $jan).Status | Should -Be 'Failed'
        $sent.Method | Should -Be 'getUserDetails'
        Test-Path $export | Should -BeFalse
        Mock -ModuleName Leerlingenbeheer Invoke-SmartschoolCall { '99' }
        (Invoke-List $jan).Audit.message | Should -Match 'kan niet nagaan'
    }
}

Describe 'Massale uitschrijving' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $provider = New-FakeProvider
        $all = 1..100 | ForEach-Object { New-TestStudent (1000 + $_) 'Leerling' "Nummer$_" '1AA' }
        Invoke-List $all | Out-Null
    }

    It 'weigert zonder -AllowMassDisable en registreert geen run' {
        { Invoke-List $all[0..2] } | Should -Throw '*AllowMassDisable*'
        @($provider.Context.Accounts.Values | Where-Object Enabled).Count | Should -Be 100
        @(Get-StateRun -Database $db -Last 5).Count | Should -Be 1
    }

    It 'preview mag, en -AllowMassDisable voert uit' {
        (Invoke-List $all[0..2] @{ WhatIf = $true }).Preview | Should -BeTrue
        (Invoke-List $all[0..2] @{ AllowMassDisable = $true }).Status | Should -Be 'Succeeded'
        @($provider.Context.Accounts.Values | Where-Object Enabled).Count | Should -Be 3
    }

    It 'gewone vertrekkers hebben geen toelating nodig' {
        (Invoke-List $all[0..79]).Status | Should -Be 'Succeeded'
    }
}
