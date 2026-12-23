# Gedeelde contracttest: elke provider die zonder extern systeem kan draaien, doorstaat dezelfde tests.
# Nieuwe provider: één regel toevoegen bij $providers. New krijgt een lege map en geeft de provider terug.
BeforeDiscovery {
    $providers = @(
        @{ Name = 'Fake'; New = { param($Folder) $null = $Folder; New-FakeProvider } }
        @{ Name = 'CsvExport'; New = { param($Folder)
                Initialize-AccountProvider -Config @{ Providers = @{ CsvExport = @{ Enabled = $true; Path = "$Folder/lijst.csv" } } }
            }
        }
        @{ Name = 'RestApi'; New = { param($Folder)
                $null = $Folder
                Connect-FakeMemberApi (New-MemberStore -PageSize 1) | Out-Null
                Initialize-AccountProvider -Config @{ Providers = @{ RestApi = @{ Enabled = $true; Url = 'https://leden.test'; Secret = 'proef'; ListPath = '/members'; ListField = 'data'; NextField = 'next'; CreatePath = '/members'; UpdatePath = '/members/{id}' } } }
            }
        }
    )
}

BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
    . "$PSScriptRoot/Fakes/Connect-FakeMemberApi.ps1"

    function Invoke-Operation($Operation, $Arguments = @()) {
        $result = Invoke-ProviderOperation -Provider $provider -Operation $Operation -ArgumentList $Arguments
        $result.Error | Should -BeNullOrEmpty
        $result.Output
    }
    # ID op het platform; zonder eigen ID telt ons nummer (zoals in de kern).
    function Get-Id($Number) {
        $account = Invoke-Operation GetState | Where-Object InternalNumber -EQ $Number
        if ($account.PSObject.Properties['ExternalId']) { $account.ExternalId } else { $account.InternalNumber }
    }
}

Describe 'Providercontract: <Name>' -ForEach $providers {
    BeforeEach {
        $folder = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $folder | Out-Null
        $provider = & $New $folder
        $student = New-Student -InternalNumber '0101' -FirstName 'Zoë' -LastName "D'Hondt; Peeters" -ClassCode '1AA'
        $other = New-Student -InternalNumber '0102' -FirstName 'Tom' -LastName 'Claes' -ClassCode '1AB'
    }

    It 'begint leeg en geeft aangemaakte accounts volledig terug' {
        Invoke-Operation GetState | Should -BeNullOrEmpty
        Invoke-Operation NewAccount @($student, 'zoe.dhondt', $null) | Out-Null
        Invoke-Operation NewAccount @($other, 'tom.claes', $null) | Out-Null
        $state = @(Invoke-Operation GetState | Sort-Object InternalNumber)
        $state.InternalNumber | Should -Be @('0101', '0102')
        $state[0].Username | Should -Be 'zoe.dhondt'
        $state[0].ClassCode | Should -Be '1AA'
        $state[0].Enabled | Should -BeOfType [bool]
        $state.Enabled | Should -Be @($true, $true)
    }

    It 'tweemaal aanmaken geeft één account' {
        1..2 | ForEach-Object { Invoke-Operation NewAccount @($student, 'zoe.dhondt', $null) | Out-Null }
        @(Invoke-Operation GetState).Count | Should -Be 1
    }

    It 'verplaatst enkel de gevraagde leerling' {
        Invoke-Operation NewAccount @($student, 'zoe.dhondt', $null) | Out-Null
        Invoke-Operation NewAccount @($other, 'tom.claes', $null) | Out-Null
        Invoke-Operation MoveClass @((Get-Id '0101'), '2AA') | Out-Null
        (Invoke-Operation GetState | Sort-Object InternalNumber).ClassCode | Should -Be @('2AA', '1AB')
    }

    It 'schrijft uit zonder te verwijderen en heractiveert met de nieuwe klas' {
        Invoke-Operation NewAccount @($student, 'zoe.dhondt', $null) | Out-Null
        Invoke-Operation DisableAccount @((Get-Id '0101')) | Out-Null
        $state = @(Invoke-Operation GetState)
        $state.Count | Should -Be 1
        $state[0].Enabled | Should -BeFalse
        $student.ClassCode = '3AA'
        Invoke-Operation NewAccount @($student, 'zoe.dhondt', $null) | Out-Null
        $state = @(Invoke-Operation GetState)
        $state.Count | Should -Be 1
        $state[0].Enabled | Should -BeTrue
        $state[0].ClassCode | Should -Be '3AA'
    }

    It 'aanvaardt een ingangsdatum als laatste argument' {
        $date = [datetime]'2027-09-01'
        Invoke-Operation NewAccount @($student, 'zoe.dhondt', $null, $date) | Out-Null
        Invoke-Operation MoveClass @((Get-Id '0101'), '2AA', $date) | Out-Null
        Invoke-Operation DisableAccount @((Get-Id '0101'), $date) | Out-Null
        (Invoke-Operation GetState).ClassCode | Should -Be '2AA'
    }

    It 'meldt een onbekende leerling als mislukt' {
        (Invoke-ProviderOperation $provider MoveClass -ArgumentList '9999', '2AA').Status | Should -Be 'Failed'
        (Invoke-ProviderOperation $provider DisableAccount -ArgumentList '9999').Status | Should -Be 'Failed'
    }
}
