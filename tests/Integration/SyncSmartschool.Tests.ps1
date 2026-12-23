# Plan/apply-kern tegen de Smartschool-mock. Vereist: docker compose up -d smartschool-mock
BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    $url = if ($env:SMARTSCHOOL_URL) { $env:SMARTSCHOOL_URL } else { 'http://smartschool-mock:8080/Webservices/V3' }
    $base = $url -replace '/Webservices/V3$', ''
    try { Invoke-WebRequest "$base/_mock/health" -TimeoutSec 3 | Out-Null }
    catch { throw "Mock niet bereikbaar op $base. Start eerst: docker compose up -d smartschool-mock" }
    function Get-MockUser([string]$Id) { (Invoke-RestMethod "$base/_mock/state").users.$Id }
    function Set-Fault([hashtable]$Fault) {
        Invoke-WebRequest "$base/_mock/fault" -Method Post -ContentType 'application/json' -Body ($Fault | ConvertTo-Json) | Out-Null
    }
}

Describe 'Sync naar Smartschool-mock' -Tag 'Mock' {
    BeforeEach {
        Invoke-WebRequest "$base/_mock/reset" -Method Post | Out-Null
        InModuleScope Leerlingenbeheer { $script:SmartschoolErrorCodes = @{} }
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $config = @{ SchoolName = 'Test'; Providers = @{ Smartschool = @{ Enabled = $true; Url = $url } } }
        $providers = @(Initialize-AccountProvider -Config $config)
        $students = @(
            New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1AA'
            New-Student -InternalNumber 1002 -FirstName 'Sara' -LastName 'Peeters' -ClassCode '1AB'
        )
    }

    It 'twee imports: aanmaken, daarna klaswissel en uitschrijving' {
        $export = Join-Path $TestDrive 'pw.csv'
        $run = New-SyncPlan -Student $students -Database $db -Provider $providers |
            Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath $export
        $run.Status | Should -Be 'Succeeded'
        (Get-MockUser 1001).Username | Should -Be 'emile.dubois'
        (Get-MockUser 1001).MustChangePassword | Should -BeTrue
        @(Import-Csv $export -Delimiter ';').Count | Should -Be 2

        $students[0].ClassCode = '2AA'
        $plan = New-SyncPlan -Student $students[0] -Database $db -Provider $providers -Full
        $plan.Items.Operation | Sort-Object | Should -Be @('Disable', 'MoveClass')
        $run = Invoke-SyncPlan -Plan $plan -Database $db -Provider $providers
        $run.Status | Should -Be 'Succeeded'

        $state = (Invoke-ProviderOperation $providers[0] GetState).Output
        ($state | Where-Object InternalNumber -EQ '1001').ClassCode | Should -Be '2AA'
        ($state | Where-Object InternalNumber -EQ '1002').Enabled | Should -BeFalse

        # Daarna in sync: leeg plan, geen drift.
        $plan = New-SyncPlan -Student $students[0] -Database $db -Provider $providers -Full -CompareLive -WarningAction SilentlyContinue
        $plan.Items | Should -BeNullOrEmpty
        $plan.Warnings | Should -BeNullOrEmpty
    }

    It 'jaarovergang stuurt officialDate mee' {
        New-SyncPlan -Student $students -Database $db -Provider $providers | Invoke-SyncPlan -Database $db -Provider $providers | Out-Null
        $students[0].ClassCode = '2AA'
        $plan = New-SyncPlan -Student $students -Database $db -Provider $providers -Kind JaarOvergang -EffectiveDate '2026-09-01'
        $plan.Items.Operation | Should -Be 'MoveClass'   # Smartschool kent geen EnsureClass
        $run = Invoke-SyncPlan -Plan $plan -Database $db -Provider $providers
        $run.Kind | Should -Be 'JaarOvergang'
        (Get-MockUser 1001).ClassHistory[-1].officialDate | Should -Be '2026-09-01'
    }

    It 'storing bij Smartschool stoort de andere provider niet; volgende run maakt af' {
        . "$PSScriptRoot/../Unit/Fakes/New-FakeProvider.ps1"
        $both = @(New-FakeProvider -Name 'Ander') + $providers
        Set-Fault @{ mode = 'Error' }
        $run = New-SyncPlan -Student $students -Database $db -Provider $both | Invoke-SyncPlan -Database $db -Provider $both -WarningAction SilentlyContinue
        $run.Status | Should -Not -Be 'Succeeded'
        $both[0].Context.Accounts.Count | Should -Be 2
        Get-MockUser 1001 | Should -BeNullOrEmpty

        Set-Fault @{ mode = 'None' }
        $plan = New-SyncPlan -Student $students -Database $db -Provider $both
        $plan.Items.Provider | Select-Object -Unique | Should -Be 'Smartschool'
        (Invoke-SyncPlan -Plan $plan -Database $db -Provider $both).Status | Should -Be 'Succeeded'
        (Get-MockUser 1001).Class | Should -Be '1AA'
    }

    It 'trage Smartschool geeft een timeout in plaats van te blijven hangen' {
        $slow = New-SmartschoolProvider -Settings @{ Enabled = $true; Url = $url; TimeoutSec = 1 }
        Set-Fault @{ mode = 'Slow'; delaySeconds = 3 }
        $r = Invoke-ProviderOperation $slow GetState
        $r.Status | Should -Be 'Failed'
        $r.Error | Should -Match 'verbinding mislukt'
    }

    It 'webpagina toont de gesynchroniseerde leerling' {
        New-SyncPlan -Student $students -Database $db -Provider $providers | Invoke-SyncPlan -Database $db -Provider $providers | Out-Null
        $page = Invoke-WebRequest "$base/"
        $page.Headers.'Content-Type' | Should -Match 'text/html'
        $page.Content | Should -Match 'emile.dubois'
    }
}
