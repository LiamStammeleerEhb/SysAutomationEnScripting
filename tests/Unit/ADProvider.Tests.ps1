BeforeAll {
    # De ActiveDirectory-module bestaat niet in de container: stubs zodat Pester de cmdlets kan mocken.
    $script:stubs = @{
        'Get-ADUser'               = 'param($Identity, $Filter, $SearchBase, $Properties, $Server)'
        'Get-ADOrganizationalUnit' = 'param($Identity, $Server)'
        'New-ADOrganizationalUnit' = 'param($Name, $Path, $Server)'
        'Get-ADGroup'              = 'param($Identity, $Filter, $Server)'
        'New-ADGroup'              = 'param($Name, $SamAccountName, $GroupScope, $GroupCategory, $Path, $Server)'
        'New-ADUser'               = 'param($SamAccountName, $UserPrincipalName, $Name, $DisplayName, $GivenName, $Surname, $EmployeeID, $Path, $Enabled, $AccountPassword, $ChangePasswordAtLogon, [switch]$PassThru, $Server)'
        'Set-ADUser'               = 'param($Identity, $ChangePasswordAtLogon, $Server)'
        'Set-ADAccountPassword'    = 'param($Identity, [switch]$Reset, $NewPassword, $Server)'
        'Enable-ADAccount'         = 'param($Identity, $Server)'
        'Disable-ADAccount'        = 'param($Identity, $Server)'
        'Move-ADObject'            = 'param($Identity, $TargetPath, [switch]$PassThru, $Server)'
        'Add-ADGroupMember'        = 'param($Identity, $Members, $Server)'
        'Remove-ADGroupMember'     = '[CmdletBinding(SupportsShouldProcess)] param($Identity, $Members, $Server)'
    }
    foreach ($name in $script:stubs.Keys) {
        if (-not (Get-Command $name -ErrorAction Ignore)) {
            Set-Item "function:global:$name" ([scriptblock]::Create($script:stubs[$name]))
        }
    }

    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    $script:guid = '11111111-1111-1111-1111-111111111111'
    $script:base = 'OU=Leerlingen,DC=school,DC=lan'
    $script:gone = 'OU=Uitgeschreven,DC=school,DC=lan'
    $settings = @{ Enabled = $true; StudentsOU = $base; DisabledOU = $gone; UpnSuffix = 'school.lan'; ClassGroupFormat = 'LL-{0}' }
    $student = New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1AA'
    $pw = ConvertTo-SecureString 'Start1234!' -AsPlainText -Force

    function New-TestUser($Dn, [bool]$Enabled = $true, [string[]]$Group = 'LL-1AA') {
        [pscustomobject]@{ ObjectGUID = $guid; SamAccountName = 'emile.dubois'; employeeID = '1001'; DistinguishedName = $Dn; Enabled = $Enabled; memberOf = @($Group | ForEach-Object { "CN=$_,DC=x" }) }
    }
}

AfterAll {
    foreach ($name in $script:stubs.Keys) { Remove-Item "function:global:$name" -ErrorAction Ignore }
}

Describe 'New-ADProvider' {
    Context 'Configuratie' {
        It 'vereist <_>' -ForEach 'StudentsOU', 'DisabledOU', 'UpnSuffix' {
            $s = $settings.Clone(); $s.Remove($_)
            { New-ADProvider -Settings $s } | Should -Throw "*$_*"
        }

        It 'weigert zonder ActiveDirectory-module' {
            Mock -ModuleName Leerlingenbeheer Get-Command { $null } -ParameterFilter { $Name -eq 'Get-ADUser' }
            { New-ADProvider -Settings $settings } | Should -Throw '*RSAT*'
        }

        It 'heeft standaardwaarden en geeft Server door' {
            (New-ADProvider -Settings $settings).Context.ForcePasswordChange | Should -BeTrue
            (New-ADProvider -Settings $settings).Context.AdParams.Count | Should -Be 0
            (New-ADProvider -Settings ($settings + @{ Server = 'dc01' })).Context.AdParams.Server | Should -Be 'dc01'
        }
    }

    Context 'Operaties' {
        BeforeEach {
            Mock -ModuleName Leerlingenbeheer Get-ADUser { }
            Mock -ModuleName Leerlingenbeheer Get-ADOrganizationalUnit { [pscustomobject]@{ DistinguishedName = $Identity } }
            Mock -ModuleName Leerlingenbeheer New-ADUser { [pscustomobject]@{ ObjectGUID = $guid; SamAccountName = $SamAccountName; DistinguishedName = "CN=$Name,$Path" } }
            # Zoals echte AD: een ADObject zonder SamAccountName, en enkel met -PassThru.
            Mock -ModuleName Leerlingenbeheer Move-ADObject { if ($PassThru) { [pscustomobject]@{ Name = 'emile.dubois'; DistinguishedName = "CN=emile.dubois,$TargetPath" } } }
            foreach ($c in 'New-ADOrganizationalUnit', 'New-ADGroup', 'Set-ADUser', 'Set-ADAccountPassword', 'Enable-ADAccount', 'Disable-ADAccount', 'Add-ADGroupMember', 'Remove-ADGroupMember') {
                Mock -ModuleName Leerlingenbeheer $c { }
            }
            Mock -ModuleName Leerlingenbeheer Get-ADGroup { $n = if ($Filter) { ($Filter -split "'")[1] } else { $Identity }; [pscustomobject]@{ SamAccountName = $n; DistinguishedName = "CN=$n,DC=x" } }
            $p = New-ADProvider -Settings $settings
        }

        It 'GetState leest beide OU''s en haalt de klas uit de OU' {
            Mock -ModuleName Leerlingenbeheer Get-ADUser {
                [pscustomobject]@{ ObjectGUID = 'guid-a'; SamAccountName = 'a'; employeeID = '1001'; DistinguishedName = "CN=a,OU=1AA,$base"; Enabled = $true }
                [pscustomobject]@{ ObjectGUID = 'guid-b'; SamAccountName = 'b'; employeeID = '1003'; DistinguishedName = "CN=b,OU=Graad1,$base"; Enabled = $true }
            } -ParameterFilter { $SearchBase -eq $base }
            Mock -ModuleName Leerlingenbeheer Get-ADUser {
                [pscustomobject]@{ ObjectGUID = 'guid-c'; SamAccountName = 'c'; employeeID = '1002'; DistinguishedName = "CN=c,$gone"; Enabled = $false }
            } -ParameterFilter { $SearchBase -eq $gone }

            $state = (Invoke-ProviderOperation $p GetState).Output
            $state.Count | Should -Be 3
            $state[0].InternalNumber | Should -Be '1001'
            $state.ExternalId | Should -Be @('guid-a', 'guid-b', 'guid-c')
            $state[0].ClassCode | Should -Be '1AA'
            $state[1].ClassCode | Should -Be 'Graad1'
            $state[2].ClassCode | Should -BeNullOrEmpty
            $state[2].Enabled | Should -BeFalse
        }

        It 'NewAccount maakt een nieuw account in de klas-OU met klasgroep' {
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $pw
            $r.Status | Should -Be 'Succeeded'
            $r.Output.Username | Should -Be 'emile.dubois'
            $r.Output.ExternalId | Should -Be $guid
            Should -Invoke -ModuleName Leerlingenbeheer New-ADUser -Times 1 -ParameterFilter {
                $Path -eq "OU=1AA,$base" -and $EmployeeID -eq '1001' -and $UserPrincipalName -eq 'emile.dubois@school.lan' -and
                $DisplayName -eq 'Émile Dubois' -and $Enabled -and $ChangePasswordAtLogon -and $AccountPassword
            }
            Should -Invoke -ModuleName Leerlingenbeheer Add-ADGroupMember -Times 1 -ParameterFilter { $Identity -eq 'LL-1AA' -and $Members -eq 'emile.dubois' }
        }

        It 'NewAccount zonder wachtwoord maakt een uitgeschakeld account' {
            Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $null | Out-Null
            Should -Invoke -ModuleName Leerlingenbeheer New-ADUser -Times 1 -ParameterFilter { -not $Enabled -and -not $AccountPassword }
        }

        It 'NewAccount faalt als de klas-OU ontbreekt' {
            Mock -ModuleName Leerlingenbeheer Get-ADOrganizationalUnit { throw 'not found' }
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $pw
            $r.Status | Should -Be 'Failed'
            $r.Error | Should -Match 'klas-OU'
            Should -Invoke -ModuleName Leerlingenbeheer New-ADUser -Times 0
        }

        It 'NewAccount heractiveert een bestaand account (idempotent)' {
            Mock -ModuleName Leerlingenbeheer Get-ADUser { New-TestUser "CN=emile.dubois,$gone" $false 'Andere' }
            $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois2', $pw, $null, $guid
            Should -Invoke -ModuleName Leerlingenbeheer Get-ADUser -ParameterFilter { $Identity -eq $guid }
            $r.Output.Username | Should -Be 'emile.dubois'
            Should -Invoke -ModuleName Leerlingenbeheer New-ADUser -Times 0
            Should -Invoke -ModuleName Leerlingenbeheer Set-ADAccountPassword -Times 1 -ParameterFilter { $Reset }
            Should -Invoke -ModuleName Leerlingenbeheer Set-ADUser -Times 1 -ParameterFilter { $ChangePasswordAtLogon }
            Should -Invoke -ModuleName Leerlingenbeheer Enable-ADAccount -Times 1
            Should -Invoke -ModuleName Leerlingenbeheer Move-ADObject -Times 1 -ParameterFilter { $TargetPath -eq "OU=1AA,$base" }
            Should -Invoke -ModuleName Leerlingenbeheer Add-ADGroupMember -Times 1 -ParameterFilter { $Identity -eq 'LL-1AA' -and $Members -eq 'emile.dubois' }
        }

        It 'NewAccount op een actief account in de juiste klas wijzigt niets' {
            Mock -ModuleName Leerlingenbeheer Get-ADUser { New-TestUser "CN=emile.dubois,OU=1AA,$base" }
            Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $null | Out-Null
            foreach ($c in 'Enable-ADAccount', 'Move-ADObject', 'Add-ADGroupMember', 'Set-ADAccountPassword') {
                Should -Invoke -ModuleName Leerlingenbeheer $c -Times 0
            }
        }

        It 'DisableAccount schakelt uit, haalt uit de klasgroep en verplaatst' {
            Mock -ModuleName Leerlingenbeheer Get-ADUser { New-TestUser "CN=emile.dubois,OU=1AA,$base" }
            (Invoke-ProviderOperation $p DisableAccount -ArgumentList $guid).Status | Should -Be 'Succeeded'
            Should -Invoke -ModuleName Leerlingenbeheer Disable-ADAccount -Times 1
            Should -Invoke -ModuleName Leerlingenbeheer Remove-ADGroupMember -Times 1 -ParameterFilter { $Identity -eq 'LL-1AA' }
            Should -Invoke -ModuleName Leerlingenbeheer Move-ADObject -Times 1 -ParameterFilter { $TargetPath -eq $gone }
        }

        It 'DisableAccount faalt als het account niet bestaat' {
            $r = Invoke-ProviderOperation $p DisableAccount -ArgumentList '9999'
            $r.Status | Should -Be 'Failed'
            $r.Error | Should -Match '9999'
        }

        It 'MoveClass verplaatst en wisselt klasgroep' {
            Mock -ModuleName Leerlingenbeheer Get-ADUser { New-TestUser "CN=emile.dubois,OU=1AA,$base" }
            Invoke-ProviderOperation $p MoveClass -ArgumentList $guid, '2AA' | Out-Null
            Should -Invoke -ModuleName Leerlingenbeheer Move-ADObject -Times 1 -ParameterFilter { $TargetPath -eq "OU=2AA,$base" }
            Should -Invoke -ModuleName Leerlingenbeheer Remove-ADGroupMember -Times 1 -ParameterFilter { $Identity -eq 'LL-1AA' }
            Should -Invoke -ModuleName Leerlingenbeheer Add-ADGroupMember -Times 1 -ParameterFilter { $Identity -eq 'LL-2AA' -and $Members -eq 'emile.dubois' }
        }

        It 'zonder ClassGroupFormat geen groepen; Server wordt doorgegeven' {
            $s = $settings.Clone(); $s.Remove('ClassGroupFormat'); $s.Server = 'dc01'
            $plain = New-ADProvider -Settings $s
            Mock -ModuleName Leerlingenbeheer Get-ADUser { New-TestUser "CN=emile.dubois,OU=1AA,$base" }
            Invoke-ProviderOperation $plain MoveClass -ArgumentList $guid, '2AA' | Out-Null
            Should -Invoke -ModuleName Leerlingenbeheer Add-ADGroupMember -Times 0
            Should -Invoke -ModuleName Leerlingenbeheer Move-ADObject -Times 1 -ParameterFilter { $Server -eq 'dc01' }
        }

        It 'EnsureClass maakt ontbrekende klas-OU en klasgroep' {
            Mock -ModuleName Leerlingenbeheer Get-ADOrganizationalUnit { throw 'not found' }
            Mock -ModuleName Leerlingenbeheer Get-ADGroup { throw 'not found' }
            $r = Invoke-ProviderOperation $p EnsureClass -ArgumentList '3AA'
            $r.Status | Should -Be 'Succeeded'
            $r.Output | Should -Be "OU=3AA,$base"
            Should -Invoke -ModuleName Leerlingenbeheer New-ADOrganizationalUnit -Times 1 -ParameterFilter { $Name -eq '3AA' -and $Path -eq $base }
            Should -Invoke -ModuleName Leerlingenbeheer New-ADGroup -Times 1 -ParameterFilter { $Name -eq 'LL-3AA' -and $Path -eq "OU=3AA,$base" }
        }

        It 'EnsureClass op een bestaande klas wijzigt niets' {
            Invoke-ProviderOperation $p EnsureClass -ArgumentList '1AA' | Out-Null
            Should -Invoke -ModuleName Leerlingenbeheer New-ADOrganizationalUnit -Times 0
            Should -Invoke -ModuleName Leerlingenbeheer New-ADGroup -Times 0
        }

        It 'NewAccount weigert een gebruikersnaam van iemand anders, zonder iets te wijzigen' {
            Mock -ModuleName Leerlingenbeheer Get-ADUser { $u = New-TestUser "CN=emile.dubois,OU=1AA,$base"; $u.employeeID = $null; $u }
            (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $pw).Error | Should -Match 'bestaat al'
            foreach ($c in 'New-ADUser', 'Set-ADAccountPassword', 'Move-ADObject', 'Add-ADGroupMember') { Should -Invoke -ModuleName Leerlingenbeheer $c -Times 0 }
        }

        It 'een onbereikbare server is een fout, geen ontbrekend account' {
            Mock -ModuleName Leerlingenbeheer Get-ADUser { throw 'server onbereikbaar' }
            (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'emile.dubois', $pw, $null, $guid).Error | Should -Match 'onbereikbaar'
            Should -Invoke -ModuleName Leerlingenbeheer New-ADUser -Times 0
        }
    }
}
