# Wachtwoordbestand: meteen weggeschreven, per platform, afgeschermd.
BeforeAll {
    $script:module = Resolve-Path "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1"
    $script:fakes = Resolve-Path "$PSScriptRoot/Fakes/New-FakeProvider.ps1"
    Import-Module $module -Force
    . $fakes

    function New-TestStudent($Id, $First, $Last, $Class) { New-Student -InternalNumber $Id -FirstName $First -LastName $Last -ClassCode $Class }
    function Invoke-Test([object[]]$Provider) {
        New-SyncPlan -Student $students -Database $db -Provider $Provider |
            Invoke-SyncPlan -Database $db -Provider $Provider -PasswordExportPath $export -WarningAction SilentlyContinue
    }
    # Provider die bij het aanmaken een eigen scriptblock uitvoert.
    function New-ScriptProvider([string]$Name, [scriptblock]$NewAccount, [hashtable]$Context = @{}) {
        New-AccountProvider -Name $Name -Context $Context -GetState { } -DisableAccount { } -MoveClass { } -NewAccount $NewAccount
    }
}

Describe 'Wachtwoordbestand' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $folder = Join-Path $TestDrive ([guid]::NewGuid())
        $export = Join-Path $folder 'pw.csv'
        $students = @(
            New-TestStudent 1001 'Zoë' 'Peeters' '1AB'
            New-TestStudent 1002 'Tom' 'Claes; Maes' '1AA'
        )
    }

    It 'één regel per leerling als alle platformen dezelfde aanmelding hebben' {
        Invoke-Test (New-FakeProvider -Name 'A'), (New-FakeProvider -Name 'B') | Out-Null
        $rows = @(Import-Csv $export -Delimiter ';')
        $rows.Naam | Should -Be @('Claes; Maes', 'Peeters')
        $rows[1].Voornaam | Should -Be 'Zoë'
        $rows.Platform | Should -Be @('A, B', 'A, B')
        @(Get-ChildItem $folder).Name | Should -Be 'pw.csv'
    }

    It 'noemt enkel het platform waar het wachtwoord gezet is' {
        Invoke-Test (New-FakeProvider -Name 'A'), (New-FakeProvider -Name 'B' -FailOn NewAccount) | Out-Null
        (Import-Csv $export -Delimiter ';').Platform | Should -Be @('A', 'A')
        $first = (Import-Csv $export -Delimiter ';').Startwachtwoord
        $export = Join-Path $folder 'pw2.csv'
        Invoke-Test (New-FakeProvider -Name 'A'), (New-FakeProvider -Name 'B') | Out-Null
        (Import-Csv $export -Delimiter ';').Platform | Should -Be @('B', 'B')
        (Import-Csv $export -Delimiter ';').Startwachtwoord | Should -Not -Be $first
    }

    It 'twee regels als de gebruikersnaam per platform verschilt' {
        $own = New-ScriptProvider 'B' { [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.AccountResult'; Username = "eigen.$($args[1].InternalNumber)"; PasswordSet = $true } }
        Invoke-Test (New-FakeProvider -Name 'A'), $own | Out-Null
        $rows = Import-Csv $export -Delimiter ';' | Where-Object Internnummer -EQ '1001' | Sort-Object Platform
        $rows.Gebruikersnaam | Should -Be @('zoe.peeters', 'eigen.1001')
        $rows[0].Startwachtwoord | Should -Be $rows[1].Startwachtwoord
    }

    It 'staat al in het bestand voor het account gemaakt wordt; daarna verdwijnt (onzeker)' {
        $seen = [Collections.Generic.List[string]]::new()
        $spy = New-ScriptProvider 'Spion' { $args[0].Seen.Add([IO.File]::ReadAllText($args[0].Path)) } @{ Seen = $seen; Path = $export }
        Invoke-Test $spy | Out-Null
        $rows = $seen[1] | ConvertFrom-Csv -Delimiter ';'
        $rows.Internnummer | Should -Be @('1001', '1002')
        $rows.Platform | Should -Be @('Spion', 'Spion (onzeker)')
        (Import-Csv $export -Delimiter ';').Platform | Should -Be @('Spion', 'Spion')
    }

    It 'enkel de eigenaar kan het bestand lezen, ook tijdens de run' -Skip:$IsWindows {
        $modes = [Collections.Generic.List[string]]::new()
        $spy = New-ScriptProvider 'Spion' { $args[0].Modes.Add((& stat -c %a $args[0].Path)) } @{ Modes = $modes; Path = $export }
        Invoke-Test $spy | Out-Null
        $modes | Should -Be @('600', '600')
        & stat -c %a $export | Should -Be '600'
    }

    It 'enkel de eigenaar staat in de rechten (Windows)' -Skip:(-not $IsWindows) {
        Invoke-Test (New-FakeProvider) | Out-Null
        $acl = Get-Acl $export
        $acl.AreAccessRulesProtected | Should -BeTrue
        @($acl.Access).IdentityReference.Value | Should -Be ([Security.Principal.WindowsIdentity]::GetCurrent().Name)
    }

    It 'kan het bestand niet gemaakt worden, dan wordt er geen account gemaakt' {
        $p = New-FakeProvider
        'x' | Set-Content $folder   # een bestand waar de map moet komen
        { Invoke-Test $p } | Should -Throw
        $p.Context.Calls | Should -BeNullOrEmpty
    }

    It 'lukt het sorteren niet, dan blijft het bestand van tijdens de run staan' {
        Mock -ModuleName Leerlingenbeheer Export-StudentPassword { throw 'bestand in gebruik' }
        (Invoke-Test (New-FakeProvider -Name 'A')).Status | Should -Be 'Succeeded'
        (Import-Csv $export -Delimiter ';').Internnummer | Should -Be @('1001', '1002')
    }

    It 'een hard gestopt proces wist geen wachtwoorden' {
        $script = Join-Path $TestDrive 'crash.ps1'
        @'
param($Module, $Fakes, $Db, $Export)
Import-Module $Module; . $Fakes
$list = 1..5 | ForEach-Object { New-Student -InternalNumber (1000 + $_) -FirstName 'L' -LastName "Nummer$_" -ClassCode '1AA' }
$p = New-AccountProvider -Name 'A' -Context @{} -GetState { } -DisableAccount { } -MoveClass { } -NewAccount {
    if ($args[1].InternalNumber -eq '1004') { [Diagnostics.Process]::GetCurrentProcess().Kill(); Start-Sleep 30 }
}
New-SyncPlan -Student $list -Database $Db -Provider $p | Invoke-SyncPlan -Database $Db -Provider $p -PasswordExportPath $Export
'@ | Set-Content $script
        & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -File $script $module $fakes $db $export *> $null
        $rows = Import-Csv $export -Delimiter ';'
        $rows.Internnummer | Should -Be @('1001', '1002', '1003', '1004')
        $rows.Platform | Should -Be @('A', 'A', 'A', 'A (onzeker)')
        @($rows.Startwachtwoord | Where-Object Length -EQ 12).Count | Should -Be 4
        @(Get-StateAccount -Database $db).Count | Should -Be 3
    }
}
