BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    . "$PSScriptRoot/Fakes/New-FakeProvider.ps1"

    function Add-Known($Id, $First, $Last, $Class, $Birth, [string]$Status = 'Active', [string]$ListNumber) {
        $s = New-Student -InternalNumber $Id -FirstName $First -LastName $Last -ClassCode $Class
        if ($Birth) { $s.BirthDate = [datetime]$Birth }
        $s | Add-Member ListNumber $ListNumber
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $s; status = $Status } { Set-StateStudent -Database $db -Student $s -Status $status }
    }
    # Rijen zoals 'Naam;Klas;Geboortedatum;Internnummer'
    function New-Row($First, $Last, $Class, $Birth, [string]$Number, [string]$Username) {
        $s = New-Student -InternalNumber $Number -FirstName $First -LastName $Last -ClassCode $Class
        if ($Birth) { $s.BirthDate = [datetime]$Birth }
        $s | Add-Member -NotePropertyMembers @{ Username = $Username } -PassThru
    }
    function Resolve-Row([object[]]$Row, [hashtable]$Extra = @{}) { Resolve-StudentIdentity -Student $Row -Database $db @Extra }
}

Describe 'Resolve-StudentIdentity' {
    BeforeEach { $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite") }

    It 'nieuwe leerlingen krijgen een eigen nummer; het nummer uit de lijst wordt nooit de sleutel' {
        $r = Resolve-Row (New-Row Sara Peeters 1AA '' '9001'), (New-Row Tom Claes 1AA)
        $r.Students.InternalNumber | Should -Be @('L00001', 'L00002')
        $r.Students[0].ListNumber | Should -Be '9001'
        $r.Questions | Should -BeNullOrEmpty
        Add-Known L00041 Jan Smets 1AA
        (Resolve-Row (New-Row Sara Peeters 1AA)).Students.InternalNumber | Should -Be 'L00042'
    }

    It 'herkent op eigen nummer, nummer uit de lijst, gebruikersnaam en exacte naam' {
        Add-Known L00001 Sara Peeters 1AA '2014-01-02' Active '9001'
        Add-Known L00002 Tom Claes 1AA
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Set-StateAccount -Database $db -Provider AD -InternalNumber L00002 -Username tom.claes -ClassCode 1AA -Enabled $true -ExternalId x }
        (Resolve-Row (New-Row Sarah Peters 2AA '' 'L00001')).Students.InternalNumber | Should -Be 'L00001'
        (Resolve-Row (New-Row Sarah Peters 2AA '' '9001')).Students.InternalNumber | Should -Be 'L00001'
        (Resolve-Row (New-Row Thomas Claes 2AA '' '' 'TOM.CLAES')).Students.InternalNumber | Should -Be 'L00002'
        $r = Resolve-Row (New-Row ' sara' PEETERS 2AA), (New-Row Tom Claes 1AA)
        $r.Students.InternalNumber | Should -Be @('L00001', 'L00002')
        $r.Students[0].BirthDate | Should -Be ([datetime]'2014-01-02')   # niet gewist door een lijst zonder datum
        $r.Matches.How | Should -Be @('Naam', 'Naam')
        (Resolve-Row (New-Row Ann Smets 1AA '' '' 'onbekend')).Warnings | Should -Match 'niet gekend'
    }

    It 'vraagt het bij <Why>' -ForEach @(
        @{ Why = 'een andere geboortedatum'; Row = @('Sara', 'Peeters', '1AA', '2013-05-05') }
        @{ Why = 'een ontbrekend accent'; Row = @('Zoe', 'Maes', '1AA', $null) }
        @{ Why = 'een tikfout'; Row = @('Sara', 'Peters', '1AA', $null) }
        @{ Why = 'naam en voornaam omgewisseld'; Row = @('Maes', 'Zoë', '1AA', $null) }
        @{ Why = 'iemand die uitgeschreven is'; Row = @('Oud', 'Leerling', '1AA', $null) }
    ) {
        Add-Known L00001 Sara Peeters 1AA '2014-01-02'
        Add-Known L00002 Zoë Maes 1AA
        Add-Known L00003 Oud Leerling 6AA '' Left
        $r = Resolve-Row (New-Row @Row)
        $r.Questions.Count | Should -Be 1
        $id = $r.Questions[0].Candidates[0].InternalNumber
        (Resolve-Row (New-Row @Row) @{ Answer = @{ '1' = $id } }).Students.InternalNumber | Should -Be $id
        $nieuw = Resolve-Row (New-Row @Row) @{ Answer = @{ '1' = 'NIEUW' } }
        $nieuw.Questions | Should -BeNullOrEmpty
        $nieuw.Students.InternalNumber | Should -Be 'L00004'
    }

    It 'een ander nummer uit de lijst bij dezelfde naam is een vraag, een eerste nummer niet' {
        Add-Known L00001 Sara Peeters 1AA '' Active '9001'
        Add-Known L00002 Tom Claes 1AA
        $r = Resolve-Row (New-Row Sara Peeters 1AA '' '9555'), (New-Row Tom Claes 1AA '' '9002')
        $r.Questions.Student.FirstName | Should -Be 'Sara'
        $r.Students[1].InternalNumber, $r.Students[1].ListNumber | Should -Be @('L00002', '9002')
    }

    It 'vraagt niets over wie zelf in de lijst staat, ook niet bij broers of gelijkende namen' {
        Add-Known L00001 Tim Claes 1AA '2014-01-02'
        $r = Resolve-Row (New-Row Tom Claes 1AA '2014-01-02'), (New-Row Tim Claes 1AA '2014-01-02')
        $r.Questions | Should -BeNullOrEmpty
        $r.Students.InternalNumber | Should -Be @('L00002', 'L00001')
        (Resolve-Row (New-Row Tom Claes 1AA '2013-01-02')).Questions | Should -BeNullOrEmpty   # andere naam en andere datum
    }

    It 'twee leerlingen met dezelfde naam: geboortedatum of klas beslist, anders vragen' {
        Add-Known L00001 Jan Peeters 1AA '2014-01-02'
        Add-Known L00002 Jan Peeters 2AA '2013-01-02'
        (Resolve-Row (New-Row Jan Peeters 3AA '2013-01-02'), (New-Row Jan Peeters 2AA '2014-01-02')).Students.InternalNumber | Should -Be @('L00002', 'L00001')
        (Resolve-Row (New-Row Jan Peeters 2AA), (New-Row Jan Peeters 1AA)).Students.InternalNumber | Should -Be @('L00002', 'L00001')
        $r = Resolve-Row (New-Row Jan Peeters 4AA)
        $r.Questions.Candidates.InternalNumber | Should -Be @('L00001', 'L00002')
        # Een derde naamgenoot in de volledige lijst is gewoon nieuw.
        (Resolve-Row (New-Row Jan Peeters 2AA), (New-Row Jan Peeters 1AA), (New-Row Jan Peeters 5AA)).Students.InternalNumber | Should -Be @('L00002', 'L00001', 'L00003')
    }

    It 'dubbele rij: overslaan met geboortedatum, anders een fout; twee rijen voor één leerling is een fout' {
        $r = Resolve-Row (New-Row Jan Peeters 1AA '2014-01-02'), (New-Row Jan Peeters 1AA '2014-01-02')
        $r.Students.Count | Should -Be 1
        $r.Warnings | Should -Match 'dubbel'
        (Resolve-Row (New-Row Jan Peeters 1AA), (New-Row Jan Peeters 1AA)).Errors | Should -Match 'geboortedatum'
        Add-Known L00001 Sara Peeters 1AA
        (Resolve-Row (New-Row Sara Peeters 1AA), (New-Row Sofie Peeters 1AA) @{ Answer = @{ '1' = 'L00001'; '2' = 'L00001' } }).Errors | Should -Match 'dezelfde leerling'
    }

    It '-AlwaysAsk koppelt nooit vanzelf' {
        Add-Known L00001 Sara Peeters 1AA
        (Resolve-Row (New-Row Sara Peeters 1AA) @{ AlwaysAsk = $true }).Questions.Count | Should -Be 1
    }

    It 'is snel genoeg voor een nieuw schooljaar (300 nieuwe, 300 vertrekkers)' {
        foreach ($i in 1..300) { Add-Known ('L{0:D5}' -f $i) "Voornaam$i" "Achternaam$($i * 7)" 6AA }
        $rows = foreach ($i in 1..300) { New-Row "Nieuw$($i * 13)" "Leerling$($i * 3)" 1AA }
        (Measure-Command { $script:r = Resolve-Row $rows }).TotalSeconds | Should -BeLessThan 20
        $r.Students.Count | Should -Be 300
    }
}

Describe 'Import zonder nummers' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $config = @{ ColumnMap = @{} }
        $fake = New-FakeProvider
        function Invoke-Import($Rows, [hashtable]$Extra = @{}) {
            $path = Join-Path $TestDrive 'lijst.csv'
            "Voornaam;Naam;Klas`n$Rows" | Set-Content $path
            $planArgs = (Import-SyncInput -Config $config -Database $db -InputPath $path @Extra).PlanArguments
            $script:plan = New-SyncPlan -Database $db -Provider $fake @planArgs -WarningAction SilentlyContinue
            $plan | Invoke-SyncPlan -Database $db -Provider $fake
        }
    }

    It 'de voorbeeldlijst zonder internnummer lukt, en een tweede keer is er niets te doen' {
        $path = "$PSScriptRoot/../../examples/leerlingen2.csv"
        foreach ($count in 5, 0) {
            $planArgs = (Import-SyncInput -Config $config -Database $db -InputPath $path).PlanArguments
            $plan = New-SyncPlan -Database $db -Provider $fake @planArgs
            $plan.Items.Count | Should -Be $count
            $plan | Invoke-SyncPlan -Database $db -Provider $fake | Out-Null
        }
        (Get-StateStudent -Database $db).InternalNumber | Should -Be (1..5 | ForEach-Object { "L0000$_" })
    }

    It 'schrijft standaard niemand uit, enkel met -Full' {
        Invoke-Import "Sara;Peeters;1AA`nTom;Claes;1AA" | Out-Null
        Invoke-Import "Tom;Claes;1AB`nLien;Maes;1AB" | Out-Null
        $plan.Items.Operation | Sort-Object | Should -Be @('Create', 'MoveClass')
        $plan.MassDisable | Should -BeFalse
        $plan.NotListed | Should -Be 1
        @(Get-StateStudent -Database $db -Status Active).Count | Should -Be 3
        Invoke-Import "Tom;Claes;1AB`nLien;Maes;1AB" @{ Full = $true } | Out-Null
        $plan.Items.Operation | Should -Be 'Disable'
        $plan.NotListed | Should -Be 0
        (Get-StateStudent -Database $db -Status Active).FirstName | Sort-Object | Should -Be @('Lien', 'Tom')
        { Import-SyncInput -Config $config -Database $db -Kind JaarOvergang -EffectiveDate 2027-09-01 -Full } | Should -Throw '*Full*'
        { New-SyncPlan -Student @() -Database $db -Provider $fake -Kind Manual -Full } | Should -Throw '*Full*'
    }

    It 'een open vraag geeft een fout met de vragen, zonder iets te wijzigen' {
        Invoke-Import 'Zoë;Maes;1AA' | Out-Null
        $before = Get-StateFingerprint -Database $db
        try { Invoke-Import 'Zoe;Maes;1AA'; throw 'geen fout' }
        catch { $_.Exception.Data['Questions'][0].Key | Should -Be '2' }   # rijnummer in het bestand
        Get-StateFingerprint -Database $db | Should -Be $before
        Invoke-Import 'Zoe;Maes;1AA' @{ Answer = @{ '2' = 'L00001' } } | Out-Null
        (Get-StateStudent -Database $db).FirstName | Should -Be 'Zoe'
    }

    It 'een plan met een intussen uitgedeeld nummer wordt geweigerd' {
        $a = New-SyncPlan -Student (New-Student -InternalNumber L00001 -FirstName A -LastName B -ClassCode 1AA) -Database $db -Provider $fake
        $b = New-SyncPlan -Student (New-Student -InternalNumber L00001 -FirstName C -LastName D -ClassCode 1AA) -Database $db -Provider $fake
        $a | Invoke-SyncPlan -Database $db -Provider $fake | Out-Null
        { $b | Invoke-SyncPlan -Database $db -Provider $fake } | Should -Throw '*nieuw plan*'
        (Get-StateStudent -Database $db).FirstName | Should -Be 'A'
    }
}

Describe 'ID per platform' {
    BeforeEach {
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive "state-$([guid]::NewGuid()).sqlite")
        $script:calls = [Collections.Generic.List[string]]::new()
        $script:live = @([pscustomobject]@{ ExternalId = 'guid-9'; InternalNumber = ''; Username = 'sara.peeters'; ClassCode = '1AA'; Enabled = $true })
        $platform = New-AccountProvider -Name Echt -GetState { $calls.Add('GetState'); $live } `
            -NewAccount { param($c, $s, $u, $pw, $date, $id) $calls.Add("New:$id"); [pscustomobject]@{ PSTypeName = 'Leerlingenbeheer.AccountResult'; ExternalId = 'guid-1'; Username = $u; PasswordSet = $false } } `
            -DisableAccount { param($c, $id) $calls.Add("Disable:$id") } -MoveClass { param($c, $id, $class) $calls.Add("Move:${id}:$class") }
        $sara = New-Student -InternalNumber L00001 -FirstName Sara -LastName Peeters -ClassCode 1AA
        function Invoke-List($Student) { New-SyncPlan -Student $Student -Database $db -Provider $platform -Full -WarningAction SilentlyContinue | Invoke-SyncPlan -Database $db -Provider $platform -AllowMassDisable -WarningAction SilentlyContinue }
    }

    It 'bewaart het ID van het platform en gebruikt het bij elke volgende actie' {
        Invoke-List $sara | Out-Null
        (Get-StateAccount -Database $db).ExternalId | Should -Be 'guid-1'
        $sara.ClassCode = '2AA'
        Invoke-List $sara | Out-Null
        Invoke-List @() | Out-Null
        Invoke-List $sara | Out-Null
        $calls | Should -Be @('New:', 'Move:guid-1:2AA', 'Disable:guid-1', 'New:guid-1')
    }

    It 'zoekt een ontbrekend ID (oude database) één keer op via de gebruikersnaam' {
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $sara } {
            Set-StateStudent -Database $db -Student $s
            Set-StateAccount -Database $db -Provider Echt -InternalNumber L00001 -Username sara.peeters -ClassCode 1AA -Enabled $true
        }
        $sara.ClassCode = '2AA'
        Invoke-List $sara | Out-Null
        $sara.ClassCode = '3AA'
        Invoke-List $sara | Out-Null
        $calls | Should -Be @('GetState', 'Move:guid-9:2AA', 'Move:guid-9:3AA')
    }

    It 'mislukt duidelijk als dat account er niet is, en raakt niemand anders aan' {
        InModuleScope Leerlingenbeheer -Parameters @{ db = $db; s = $sara } {
            Set-StateStudent -Database $db -Student $s
            Set-StateAccount -Database $db -Provider Echt -InternalNumber L00001 -Username weg -ClassCode 1AA -Enabled $true
        }
        $sara.ClassCode = '2AA'
        (Invoke-List $sara).Audit.message | Should -Match 'niet gevonden'
        $calls | Should -Be 'GetState'
    }
}
