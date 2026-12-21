# Installatiescript tegen een AD in het geheugen (globale functies; de ActiveDirectory-module bestaat niet in de container).
BeforeAll {
    $script:Install = "$PSScriptRoot/../../scripts/Install-Leerlingenbeheer.ps1"
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    if (-not ('ADIdentityNotFoundException' -as [type])) { Add-Type 'public class ADIdentityNotFoundException : System.Exception { }' }
    $script:stubs = @{
        'Get-ADUser'               = { }
        'Get-ADDomain'             = { [pscustomobject]@{ DistinguishedName = 'DC=dorp,DC=be'; DNSRoot = 'dorp.be' } }
        'Get-ADOrganizationalUnit' = {
            param($Identity, $Server)
            if ($global:LabAD.Down) { throw 'Geen verbinding met de server.' }
            if ($Identity -notin $global:LabAD.OU) { throw [ADIdentityNotFoundException]::new() }
            $Identity
        }
        'New-ADOrganizationalUnit' = {
            [CmdletBinding(SupportsShouldProcess)] param($Name, $Path, $Server)
            if ($Path -like 'OU=*' -and $Path -notin $global:LabAD.OU) { throw "Ouder '$Path' bestaat niet." }
            if ($PSCmdlet.ShouldProcess($Name)) { $global:LabAD.OU.Add("OU=$Name,$Path") }
        }
        'Get-ADGroup'              = { param($Identity, $Server) if ($Identity -notin $global:LabAD.Group) { throw [ADIdentityNotFoundException]::new() }; $Identity }
        'New-ADGroup'              = { param($Name, $SamAccountName, $GroupScope, $GroupCategory, $Path, $Server) $global:LabAD.Group.Add($Name) }
    }
    foreach ($name in $script:stubs.Keys) { Set-Item "function:global:$name" $script:stubs[$name] }

    function Invoke-Install([hashtable]$Extra = @{}) {
        $script:Output = & $script:Install -ConfigPath $configPath @Extra 6>&1 | Out-String
        $LASTEXITCODE
    }
}

AfterAll {
    foreach ($name in $script:stubs.Keys) { Remove-Item "function:global:$name" -ErrorAction Ignore }
    Remove-Variable LabAD -Scope Global -ErrorAction Ignore
}

Describe 'Install-Leerlingenbeheer.ps1' {
    BeforeEach {
        $global:LabAD = @{ OU = [Collections.Generic.List[string]]::new(); Group = [Collections.Generic.List[string]]::new(); Down = $false }
        $configPath = Join-Path $TestDrive "school-$([guid]::NewGuid()).psd1"
        $base = 'OU=Leerlingen,DC=dorp,DC=be'
        Mock Install-PSResource { }
        Mock Read-Host { 'j' }
    }

    It 'zet een lege server volledig klaar' {
        Invoke-Install | Should -Be 0
        $config = Import-SchoolConfig -Path $configPath
        $config.Providers.AD.StudentsOU | Should -Be $base
        $config.Providers.AD.DisabledOU | Should -Be 'OU=Uitgeschreven,DC=dorp,DC=be'
        $config.Providers.AD.UpnSuffix | Should -Be 'dorp.be'
        $config.Providers.AD.ClassGroupFormat | Should -Be 'LL-{0}'
        $config.Providers.Smartschool.Enabled | Should -BeFalse
        $config.Providers.Graph.Enabled | Should -BeFalse
        foreach ($class in $config.ClassProgression.Keys) {
            $global:LabAD.OU | Should -Contain "OU=$class,$base"
            $global:LabAD.Group | Should -Contain "LL-$class"
        }
    }

    It 'een tweede keer is er niets te doen' {
        Invoke-Install | Out-Null
        $count = $global:LabAD.OU.Count
        Invoke-Install | Should -Be 0
        $script:Output | Should -Match 'niets te doen'
        $global:LabAD.OU.Count | Should -Be $count
    }

    It '-WhatIf toont het plan, vraagt niets en wijzigt niets' {
        Invoke-Install @{ WhatIf = $true } | Should -Be 0
        $script:Output | Should -Match 'Config aanmaken'
        Test-Path $configPath | Should -BeFalse
        $global:LabAD.OU.Count | Should -Be 0
        Should -Invoke Read-Host -Times 0
    }

    It 'nee bij de bevestiging wijzigt niets' {
        Mock Read-Host { 'n' }
        Invoke-Install | Should -Be 0
        $script:Output | Should -Match 'Afgebroken'
        Test-Path $configPath | Should -BeFalse
        $global:LabAD.OU.Count | Should -Be 0
    }

    It 'voorbeeldklassen weigeren: wel config en OU''s, geen klassen' {
        Mock Read-Host { 'n' } -ParameterFilter { $Prompt -like '*voorbeeldklassen*' }
        Invoke-Install | Should -Be 0
        $global:LabAD.OU | Should -Be @($base, 'OU=Uitgeschreven,DC=dorp,DC=be')
    }

    It '-Force maakt voorbeeldklassen enkel met -ExampleClasses' {
        Invoke-Install @{ Force = $true } | Should -Be 0
        $global:LabAD.OU.Count | Should -Be 2
        Remove-Item $configPath
        Invoke-Install @{ Force = $true; ExampleClasses = $true } | Should -Be 0
        $global:LabAD.OU | Should -Contain "OU=1AA,$base"
        Should -Invoke Read-Host -Times 0
    }

    It 'laat een bestaande config ongemoeid en maakt daaruit ook de doelklassen' {
        "@{ SchoolName = 'S'; ClassProgression = @{ '1X' = '2X'; '2X' = `$null; '3X' = @('4X', '4Y') }
            Providers = @{ AD = @{ Enabled = `$true; StudentsOU = '$base'; DisabledOU = 'OU=Weg,DC=dorp,DC=be'; UpnSuffix = 'dorp.be' } } }" | Set-Content $configPath
        $before = Get-Content $configPath -Raw
        Invoke-Install | Should -Be 0
        Get-Content $configPath -Raw | Should -Be $before
        foreach ($class in '1X', '2X', '3X', '4X', '4Y') { $global:LabAD.OU | Should -Contain "OU=$class,$base" }
        $global:LabAD.Group.Count | Should -Be 0   # geen ClassGroupFormat
    }

    It 'installeert enkel ontbrekende modules' {
        $script:podeVersion = '2.0'
        Mock Get-Module { [pscustomobject]@{ Version = [version]$script:podeVersion } } -ParameterFilter { $ListAvailable -and $Name -eq 'Pode' }
        Mock Install-PSResource { $script:podeVersion = '2.12'; Write-Error 'Response returned status code package: Not Found.' 2>$null }
        Invoke-Install | Should -Be 0
        Should -Invoke Install-PSResource -Times 1 -Exactly
        Should -Invoke Install-PSResource -Times 1 -ParameterFilter { $Name -eq 'Pode' }
    }

    It 'stopt als een module er na de installatie nog niet is' {
        Mock Get-Module { } -ParameterFilter { $ListAvailable -and $Name -eq 'Pode' }
        Invoke-Install | Should -Be 1
        $script:Output | Should -Match 'kon niet geinstalleerd worden'
        $global:LabAD.OU.Count | Should -Be 0
    }

    It 'AD onbereikbaar is een fout, geen "bestaat niet"' {
        $global:LabAD.Down = $true
        Invoke-Install | Should -Be 2
        $script:Output | Should -Match 'Geen verbinding'
        Test-Path $configPath | Should -BeFalse
    }

    It 'zonder AD-module een duidelijke melding' {
        Mock Get-Command { } -ParameterFilter { $Name -eq 'Get-ADDomain' }
        Invoke-Install | Should -Be 2
        $script:Output | Should -Match 'RSAT'
    }

    It 'start ook in Windows PowerShell 5.1 (syntax en ASCII), om de juiste uitleg te geven' {
        $settings = @{ IncludeRules = @('PSUseCompatibleSyntax'); Rules = @{ PSUseCompatibleSyntax = @{ Enable = $true; TargetVersions = @('5.1') } } }
        Invoke-ScriptAnalyzer -Path $script:Install -Settings $settings | Should -BeNullOrEmpty
        Get-Content $script:Install -Raw | Should -Not -Match '[^\x00-\x7F]'
    }
}
