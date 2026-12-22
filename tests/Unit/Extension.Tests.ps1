BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    Import-Module "$PSScriptRoot/../../web/WebLogic.psm1" -Force
    Import-Module "$PSScriptRoot/../../web/WebPage.psm1" -Force

    function New-Secret([string]$Text) { [Net.NetworkCredential]::new('', $Text).SecurePassword }
    function Read-Secret($Secret) { [Net.NetworkCredential]::new('', $Secret).Password }
    function Get-DatabaseText { [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($db)) }
    # Unieke bestandsnaam: nieuwe extensies schrijven in out/extensies van het project (hier enkel gecontroleerd, nooit geschreven).
    function New-FileName { "test-$([guid]::NewGuid().ToString('N'))" }
}

Describe 'Extensies' {
    BeforeEach {
        $folder = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $folder | Out-Null
        $configPath = Join-Path $folder 'school.psd1'
        @"
@{
    SchoolName = 'Test'
    Providers = @{
        Smartschool = @{ Enabled = `$false; Url = 'http://127.0.0.1:1/x'; Namespace = 'x' }
        Bibliotheek = @{ Enabled = `$true; Type = 'CsvExport'; Path = '$folder/bib.csv' }
    }
}
"@ | Set-Content $configPath
        $db = Initialize-StateDatabase -Path (Join-Path $folder 'state.sqlite')
        $base = @{ Database = $db; ConfigPath = $configPath }
        $savedCode = $env:SMARTSCHOOL_ACCESSCODE
        $env:SMARTSCHOOL_ACCESSCODE = $null
    }
    AfterEach { $env:SMARTSCHOOL_ACCESSCODE = $savedCode }

    Context 'Get-ExtensionType' {
        It 'leest de beschrijving van CsvExport' {
            $type = Get-ExtensionType | Where-Object Type -EQ 'CsvExport'
            $type.Described | Should -BeTrue
            $type.Error | Should -BeNullOrEmpty
            $type.Settings.Name | Should -Be @('Path', 'Delimiter', 'Columns')
        }

        It 'de kolomnamen in het manifest zijn de standaardnamen van de extensie' {
            $module = Import-Module "$PSScriptRoot/../../providers/CsvExport/CsvExport.psd1" -PassThru -Force
            $defaults = & $module { $script:DefaultColumns }
            $fields = ((Get-ExtensionType | Where-Object Type -EQ 'CsvExport').Settings | Where-Object Name -EQ 'Columns').Fields
            $fields.Name | Should -Be @($defaults.Keys)
            $fields.Default | Should -Be @($defaults.Values)
        }

        It 'toont een nieuwe map vanzelf en meldt een fout manifest zonder te stoppen' {
            foreach ($case in @{ N = 'Goed'; P = "@{ Leerlingenbeheer = @{ Label = 'Goed ding'; Settings = @(@{ Name = 'Url' }) } }" }, @{ N = 'Fout'; P = "@{ Leerlingenbeheer = @{ Settings = @(@{ Name = 'X'; Kind = 'Onzin' }) } }" }, @{ N = 'Kaal'; P = '@{}' }) {
                New-Item -ItemType Directory "$folder/providers/$($case.N)" | Out-Null
                "@{ ModuleVersion = '1.0'; PrivateData = $($case.P) }" | Set-Content "$folder/providers/$($case.N)/$($case.N).psd1"
            }
            $types = Get-ExtensionType -ProviderPath "$folder/providers"
            ($types | Where-Object Type -EQ 'Goed').Label | Should -Be 'Goed ding'
            ($types | Where-Object Type -EQ 'Fout').Error | Should -Match 'onbekend soort'
            ($types | Where-Object Type -EQ 'Kaal').Described | Should -BeFalse
        }
    }

    Context 'Set-Extension' {
        It 'voegt toe (uitgeschakeld) en Import-SchoolConfig ziet ze enkel met -Database' {
            $file = New-FileName
            Set-Extension @base -Name 'Refter 1' -Type CsvExport -Settings @{ Path = $file; Delimiter = "`t" } -Initiator jan
            $e = Get-Extension @base -Name 'refter 1'
            $e.Enabled | Should -BeFalse
            $e.Source | Should -Be 'Database'
            $e.Settings.Path | Should -Be "./out/extensies/$file.csv"
            $e.Settings.Delimiter | Should -Be "`t"
            (Import-SchoolConfig -Path $configPath).Providers.Keys | Should -Not -Contain 'Refter 1'
            (Import-SchoolConfig -Path $configPath -Database $db).Providers['Refter 1'].Type | Should -Be 'CsvExport'
            $log = Get-ExtensionLog -Database $db
            $log.Username | Should -Be 'jan'
            $log.Action | Should -Be 'toegevoegd'
        }

        It 'weigert <Why>' -ForEach @(
            @{ Why = 'een map in de bestandsnaam'; Settings = @{ Path = '../geheim' }; Message = '*geen map*' }
            @{ Why = 'een absoluut pad'; Settings = @{ Path = '/etc/passwd' }; Message = '*geen map*' }
            @{ Why = 'een lege bestandsnaam'; Settings = @{ Path = ' ' }; Message = "*Vul 'Bestandsnaam' in*" }
            @{ Why = 'een scheidingsteken buiten de lijst'; Settings = @{ Path = 'x-test'; Delimiter = '|' }; Message = '*uit de lijst*' }
            @{ Why = 'een onbekende instelling'; Settings = @{ Path = 'x-test'; Enabled = 'x' }; Message = '*Onbekende instelling*' }
            @{ Why = 'dubbele kolomnamen'; Settings = @{ Path = 'x-test'; Columns = @{ LastName = 'Klas' } }; Message = '*dubbele kolomnaam*' }
        ) {
            { Set-Extension @base -Name Refter -Type CsvExport -Settings $Settings } | Should -Throw $Message
            Get-Extension @base -Name Refter | Should -BeNullOrEmpty
        }

        It 'weigert namen die niet kunnen: <Name>' -ForEach @(
            @{ Name = ''; Message = '*1 tot 40*' }, @{ Name = 'a/b'; Message = '*1 tot 40*' }, @{ Name = 'bibliotheek'; Message = '*bestaat al*' }, @{ Name = 'Graph'; Message = '*bestaat al*' }
        ) {
            { Set-Extension @base -Name $Name -Type CsvExport -Settings @{ Path = 'x-test' } } | Should -Throw $Message
        }

        It 'weigert een naam met oude accounts en een onbekende soort' {
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } {
                New-Student -InternalNumber '1' -FirstName A -LastName B -ClassCode '1AA' | Set-StateStudent -Database $db
                Set-StateAccount -Database $db -Provider Oud -InternalNumber '1' -Username a.b -ClassCode '1AA' -Enabled $true
            }
            { Set-Extension @base -Name oud -Type CsvExport -Settings @{ Path = 'x-test' } } | Should -Throw '*vroeger al gebruikt*'
            { Set-Extension @base -Name Nieuw -Type BestaatNiet } | Should -Throw '*niet in de map providers*'
        }

        It 'weigert twee extensies op hetzelfde bestand' {
            $file = New-FileName
            Set-Extension @base -Name A1 -Type CsvExport -Settings @{ Path = $file }
            { Set-Extension @base -Name B1 -Type CsvExport -Settings @{ Path = $file } } | Should -Throw "*hoort al bij 'A1'*"
        }

        It 'neemt een blok uit school.psd1 over en zet het bestaande bestand om' {
            $provider = Initialize-AccountProvider -Config (Import-SchoolConfig -Path $configPath)
            $student = New-Student -InternalNumber '0101' -FirstName 'Zoë' -LastName 'Peeters' -ClassCode '1AA'
            (Invoke-ProviderOperation $provider NewAccount -ArgumentList $student, 'zoe.peeters', $null).Status | Should -Be 'Succeeded'

            Set-Extension @base -Name Bibliotheek -Settings @{ Path = 'bib.csv'; Delimiter = ','; Columns = @{ LastName = 'Achternaam'; Status = 'Status' } }
            (Get-Content "$folder/bib.csv")[0] | Should -Be 'Internnummer,Gebruikersnaam,Achternaam,Voornaam,Klas,Status'
            (Test-Extension @base -Name Bibliotheek).AccountCount | Should -Be 1
            $e = Get-Extension @base -Name Bibliotheek
            $e.Source | Should -Be 'Database'
            $e.Enabled | Should -BeTrue
            $e.Settings.Columns.Keys | Should -Be @('LastName')
            (Get-ExtensionLog -Database $db -Last 1).Action | Should -Match 'Columns gewijzigd'
        }

        It 'bewaart niets als het bestand niet omgezet kan worden' {
            'iets;anders' | Set-Content "$folder/bib.csv"
            { Set-Extension @base -Name Bibliotheek -Settings @{ Path = 'bib.csv'; Delimiter = ',' } } | Should -Throw '*mist kolom*'
            (Get-Extension @base -Name Bibliotheek).Source | Should -Be 'Config'
            Get-Content "$folder/bib.csv" | Should -Be 'iets;anders'
        }

        It 'aan en uit; ongewijzigd logt niets; -WhatIf wijzigt niets' {
            Set-Extension @base -Name Bibliotheek -Enabled $false -WhatIf
            (Get-Extension @base -Name Bibliotheek).Enabled | Should -BeTrue
            Set-Extension @base -Name Bibliotheek -Enabled $false
            Set-Extension @base -Name Bibliotheek -Enabled $false
            (Import-SchoolConfig -Path $configPath -Database $db).Providers.Bibliotheek.Enabled | Should -BeFalse
            @(Get-ExtensionLog -Database $db).Action | Should -Be @('uitgezet')
        }

        It 'raakt ingebouwde platformen niet aan en weigert tijdens een uitvoering' {
            { Set-Extension @base -Name Smartschool -Enabled $true } | Should -Throw '*ingebouwd*'
            $lock = InModuleScope Leerlingenbeheer -Parameters @{ db = $db } { Lock-StateDatabase -Database $db }
            try { { Set-Extension @base -Name Bibliotheek -Enabled $false } | Should -Throw '*andere uitvoering*' }
            finally { $lock.Dispose() }
        }

        It 'elke wijziging verandert de vingerafdruk, dus open plannen vervallen' {
            $a = Get-StateFingerprint -Database $db
            Set-Extension @base -Name Bibliotheek -Enabled $false
            $b = Get-StateFingerprint -Database $db
            Set-ExtensionSecret @base -Name Smartschool -Key AccessCode -Value (New-Secret 'een')
            $c = Get-StateFingerprint -Database $db
            @($a, $b, $c | Sort-Object -Unique).Count | Should -Be 3
        }
    }

    Context 'Remove-Extension' {
        It 'verwijdert enkel een extensie zonder historiek die niet in school.psd1 staat' {
            Set-Extension @base -Name Refter -Type CsvExport -Settings @{ Path = New-FileName }
            Remove-Extension @base -Name Refter -Confirm:$false
            Get-Extension @base -Name Refter | Should -BeNullOrEmpty
            { Remove-Extension @base -Name Bibliotheek -Confirm:$false } | Should -Throw '*school.psd1*'
            { Remove-Extension @base -Name Refter -Confirm:$false } | Should -Throw '*bestaat niet*'

            Set-Extension @base -Name Boeken -Type CsvExport -Settings @{ Path = New-FileName }
            InModuleScope Leerlingenbeheer -Parameters @{ db = $db } {
                New-Student -InternalNumber '1' -FirstName A -LastName B -ClassCode '1AA' | Set-StateStudent -Database $db
                Set-StateAccount -Database $db -Provider Boeken -InternalNumber '1' -Username a.b -ClassCode '1AA' -Enabled $true
            }
            { Remove-Extension @base -Name Boeken -Confirm:$false } | Should -Throw '*historiek*'
        }
    }

    Context 'Geheimen' {
        BeforeEach { $value = "Proef-$([guid]::NewGuid())-é" }

        It 'staat versleuteld in de database, met de sleutel ernaast, en komt juist terug' {
            Set-ExtensionSecret @base -Name smartschool -Key AccessCode -Value (New-Secret $value) -Initiator jan
            Get-DatabaseText | Should -Not -Match ([regex]::Escape($value.Substring(0, 30)))
            $keyFile = Join-Path $folder 'school.key'
            (Get-Item $keyFile).Length | Should -Be 32
            if (-not $IsWindows) { (Get-Item $keyFile).UnixMode | Should -Be '-rw-------' }
            $code = (Import-SchoolConfig -Path $configPath -Database $db -SecretFor Smartschool).Providers.Smartschool.AccessCode
            $code | Should -BeOfType securestring
            Read-Secret $code | Should -Be $value
            $s = (Get-Extension @base -Name Smartschool).Secrets
            $s.IsSet | Should -BeTrue
            $s.UpdatedBy | Should -Be 'jan'
            Get-Extension @base | ConvertTo-Json -Depth 6 | Should -Not -Match 'Proef-'
            (Get-ExtensionLog -Database $db).Action | Should -Be 'Accesscode ingesteld'
        }

        It 'een andere of ontbrekende sleutel geeft een duidelijke fout; opnieuw invullen herstelt' {
            Set-ExtensionSecret @base -Name Smartschool -Key AccessCode -Value (New-Secret $value)
            $keyFile = Join-Path $folder 'school.key'
            Remove-Item $keyFile
            { Import-SchoolConfig -Path $configPath -Database $db -SecretFor Smartschool } | Should -Throw '*ontbreekt*'
            { Import-SchoolConfig -Path $configPath -Database $db } | Should -Not -Throw -Because 'Smartschool staat uit'
            [IO.File]::WriteAllBytes($keyFile, [byte[]]::new(32))
            { Import-SchoolConfig -Path $configPath -Database $db -SecretFor Smartschool } | Should -Throw '*niet te ontsleutelen*'
            Set-ExtensionSecret @base -Name Smartschool -Key AccessCode -Value (New-Secret $value)
            Read-Secret (Import-SchoolConfig -Path $configPath -Database $db -SecretFor Smartschool).Providers.Smartschool.AccessCode | Should -Be $value
        }

        It 'een versleutelde waarde werkt niet op een andere plaats' {
            InModuleScope Leerlingenbeheer {
                $key = [Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
                $text = Protect-Secret -Value ([Net.NetworkCredential]::new('', 'x').SecurePassword) -Key $key -Scope 'A/Code'
                { Unprotect-Secret -Value $text -Key $key -Scope 'B/Code' } | Should -Throw '*niet te ontsleutelen*'
                Unprotect-Secret -Value $text -Key $key -Scope 'a/code' | Should -BeOfType securestring
            }
        }

        It 'weigert leeg en onbekend; zonder waarde wordt het gewist' {
            { Set-ExtensionSecret @base -Name Smartschool -Key AccessCode -Value ([securestring]::new()) } | Should -Throw '*Vul*'
            { Set-ExtensionSecret @base -Name Bibliotheek -Key AccessCode -Value (New-Secret x) } | Should -Throw '*kent geen geheim*'
            Set-ExtensionSecret @base -Name Smartschool -Key AccessCode -Value (New-Secret $value)
            Set-ExtensionSecret @base -Name Smartschool -Key AccessCode
            (Get-Extension @base -Name Smartschool).Secrets.IsSet | Should -BeFalse
        }

        It 'een extensie met een verplicht geheim: eerst invullen, dan aanzetten; een geheim in school.psd1 blijft gelden na overname' {
            $providers = "$folder/providers"
            New-Item -ItemType Directory "$providers/Geheimpje" | Out-Null
            "@{ RootModule = 'Geheimpje.psm1'; ModuleVersion = '1.0'; FunctionsToExport = 'New-GeheimpjeProvider'; PrivateData = @{ Leerlingenbeheer = @{ Settings = @(@{ Name = 'Url'; Required = `$true }, @{ Name = 'Code'; Kind = 'Secret'; Required = `$true }) } } }" |
                Set-Content "$providers/Geheimpje/Geheimpje.psd1"
            @'
function New-GeheimpjeProvider { param([hashtable]$Settings) if (-not $Settings['Code']) { throw 'Code ontbreekt.' }
    New-AccountProvider -Name G -Context @{} -GetState { } -NewAccount { } -DisableAccount { } -MoveClass { } }
'@ | Set-Content "$providers/Geheimpje/Geheimpje.psm1"
            $with = $base + @{ ProviderPath = $providers }
            Set-Extension @with -Name Extra -Type Geheimpje -Settings @{ Url = 'https://voorbeeld.test' }
            { Set-Extension @with -Name Extra -Enabled $true } | Should -Throw "*Vul eerst 'Code' in*"
            Set-ExtensionSecret @with -Name Extra -Key Code -Value (New-Secret $value)
            Set-Extension @with -Name Extra -Enabled $true
            Read-Secret (Import-SchoolConfig -Path $configPath -Database $db -ProviderPath $providers).Providers.Extra.Code | Should -Be $value

            "@{ SchoolName = 'T'; Providers = @{ Vast = @{ Enabled = `$false; Type = 'Geheimpje'; Url = 'a'; Code = 'proefwaarde' } } }" | Set-Content $configPath
            $e = Get-Extension @with -Name Vast
            $e.Settings.Keys | Should -Not -Contain 'Code'
            $e.Secrets.Fallback | Should -Be 'school.psd1'
            Set-Extension @with -Name Vast -Settings @{ Url = 'b' } -Enabled $true
            $block = (Import-SchoolConfig -Path $configPath -Database $db -ProviderPath $providers).Providers.Vast
            $block.Url | Should -Be 'b'
            $block.Code | Should -Be 'proefwaarde'
            Get-DatabaseText | Should -Not -Match 'proefwaarde'
        }
    }

    Context 'Webinterface' {
        BeforeEach {
            $web = Initialize-WebContext -ConfigPath $configPath -DatabasePath $db -OutputPath "$folder/out"
            $admin = [pscustomobject]@{ Id = 1; Username = 'beheer'; DisplayName = 'Beheer'; Role = 'Beheerder'; MustChangePassword = $false; SessionVersion = 1 }
            $session = New-WebSession -Context $web -User $admin
        }

        It 'geheim over de verbinding: <Why>' -ForEach @(
            @{ Why = 'server zelf'; A = @{ RemoteAddress = '127.0.0.1'; HostHeader = '127.0.0.1:8090' }; Expected = $true }
            @{ Why = 'server zelf (IPv6)'; A = @{ RemoteAddress = '::ffff:127.0.0.1'; HostHeader = 'localhost:8090' }; Expected = $true }
            @{ Why = 'andere computer, HTTP'; A = @{ RemoteAddress = '10.0.0.5'; HostHeader = '127.0.0.1:8090' }; Expected = $false }
            @{ Why = 'proxy met HTTPS'; A = @{ RemoteAddress = '127.0.0.1'; HostHeader = 'school.test'; ForwardedProto = 'https' }; Expected = $true }
            @{ Why = 'proxy met HTTP'; A = @{ RemoteAddress = '127.0.0.1'; HostHeader = '127.0.0.1'; ForwardedProto = 'http' }; Expected = $false }
            @{ Why = 'proxy zonder protocol'; A = @{ RemoteAddress = '127.0.0.1'; HostHeader = '127.0.0.1'; ForwardedFor = '10.0.0.5' }; Expected = $false }
            @{ Why = 'proxy zonder headers'; A = @{ RemoteAddress = '127.0.0.1'; HostHeader = 'school.test' }; Expected = $false }
        ) { Test-WebSecure @A | Should -Be $Expected }

        It 'acties: enkel beheerder, geheim enkel veilig, onbekend geweigerd' {
            $staff = [pscustomobject]@{ Id = 2; Username = 'm'; DisplayName = 'M'; Role = 'Medewerker'; MustChangePassword = $false }
            { Invoke-WebExtensionAction -Context $web -User $staff -Form @{ actie = 'uit'; naam = 'Bibliotheek' } } | Should -Throw '*Enkel een beheerder*'
            $form = @{ actie = 'geheim'; naam = 'Smartschool'; sleutel = 'AccessCode' }
            { Invoke-WebExtensionAction -Context $web -User $admin -Form $form -Secret (New-Secret x) } | Should -Throw '*HTTPS*'
            Invoke-WebExtensionAction -Context $web -User $admin -Form $form -Secret (New-Secret x) -Secure $true
            (Get-Extension @base -Name Smartschool).Secrets.UpdatedBy | Should -Be 'beheer'
            { Invoke-WebExtensionAction -Context $web -User $admin -Form @{ actie = 'x'; naam = 'Bibliotheek' } } | Should -Throw '*Onbekende actie*'
            Invoke-WebExtensionAction -Context $web -User $admin -Form @{ actie = 'testen'; naam = 'Bibliotheek' } | Should -Match '0 account'
        }

        It 'pagina''s: gecodeerd, geheim nooit zichtbaar, veld enkel op een veilige verbinding' {
            Set-ExtensionSecret @base -Name Smartschool -Key AccessCode -Value (New-Secret 'proefwaarde')
            $page = Get-WebExtensionPage -Context $web
            $html = ConvertTo-WebExtensionListPage -Session $session -Page $page -Message '<b>x</b>'
            $html | Should -Match 'Bibliotheek'
            $html | Should -Match '&lt;b&gt;x'
            $html | Should -Match 'href="/extensies" aria-current="page"'
            $html | Should -Not -Match 'value="verwijderen"' -Because 'Bibliotheek staat in school.psd1'
            $smartschool = $page.Extensions | Where-Object Name -EQ 'Smartschool'
            $safe = ConvertTo-WebExtensionPage -Session $session -Extension $smartschool -Secure $true
            $safe | Should -Match 'type="password"'
            $safe | Should -Match 'enkel bekijken'
            $safe | Should -Not -Match 'proefwaarde'
            ConvertTo-WebExtensionPage -Session $session -Extension $smartschool -Secure $false | Should -Not -Match 'type="password"'
            $type = $page.Types | Where-Object Type -EQ 'CsvExport'
            $new = ConvertTo-WebExtensionPage -Session $session -Type $type -Name '"><b>' -Settings @{ Delimiter = "`t" }
            $new | Should -Not -Match '"><b>'
            $new | Should -Match "value=`"`t`" selected"
            $new | Should -Match 'name="veld:Columns:LastName" value="Naam"'
        }

        It 'een kapotte config geeft een pagina met de fout' {
            '@{ SchoolName' | Set-Content $configPath
            $page = Get-WebExtensionPage -Context $web
            $page.Error | Should -Not -BeNullOrEmpty
            ConvertTo-WebExtensionListPage -Session $session -Page $page | Should -Match 'Configuratie niet bruikbaar'
        }
    }
}
