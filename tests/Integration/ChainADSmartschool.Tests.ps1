# Volledige keten op de lab-VM: één lijst naar echte AD én de Smartschool-testapp.
# Overgeslagen zonder ActiveDirectory-module, LB_AD_STUDENTSOU, SMARTSCHOOL_URL of SMARTSCHOOL_ACCESSCODE.
# Vereist: LB_AD_DISABLEDOU, LB_AD_UPNSUFFIX en OU 'OU=1AA' en 'OU=2AA' onder LB_AD_STUDENTSOU.
# LET OP: wist alle gegevens in de testapp. In AD worden enkel de fictieve leerlingen 990011 en 990012 opgeruimd.
BeforeDiscovery {
    $skip = -not (Get-Command Get-ADUser -ErrorAction Ignore) -or -not $env:LB_AD_STUDENTSOU -or
        -not $env:SMARTSCHOOL_URL -or -not $env:SMARTSCHOOL_ACCESSCODE
}

Describe 'Keten: lijst naar AD en Smartschool-testapp' -Skip:$skip {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
        $base = $env:SMARTSCHOOL_URL -replace '/Webservices/V3$', ''
        $ids = '990011', '990012'

        function Remove-LabUser {
            foreach ($id in $ids) { Get-ADUser -Filter "employeeID -eq '$id'" | Remove-ADUser -Confirm:$false }
        }
        function Set-Fault([hashtable]$Fault) {
            Invoke-WebRequest "$base/_mock/fault" -Method Post -ContentType 'application/json' -Body ($Fault | ConvertTo-Json) | Out-Null
        }
        function Invoke-List([object[]]$Student) {
            New-SyncPlan -Student $Student -Database $db -Provider $providers -Full |
                Invoke-SyncPlan -Database $db -Provider $providers -PasswordExportPath (Join-Path $TestDrive "pw-$([guid]::NewGuid()).csv") -WarningAction SilentlyContinue
        }
        # Toestand per provider als 'klas/actief', zodat beide platformen te vergelijken zijn.
        function Get-Live([string]$Id) {
            foreach ($p in $providers) {
                $row = (Invoke-ProviderOperation $p GetState).Output | Where-Object InternalNumber -EQ $Id
                "$($p.Name):$($row.ClassCode)/$($row.Enabled)"
            }
        }

        Invoke-WebRequest "$base/_mock/reset" -Method Post -TimeoutSec 10 | Out-Null
        Remove-LabUser
        $db = Initialize-StateDatabase -Path (Join-Path $TestDrive 'state.sqlite')
        $providers = @(Initialize-AccountProvider -Config @{ SchoolName = 'Lab'; Providers = [ordered]@{
                    AD          = @{ Enabled = $true; StudentsOU = $env:LB_AD_STUDENTSOU; DisabledOU = $env:LB_AD_DISABLEDOU; UpnSuffix = $env:LB_AD_UPNSUFFIX }
                    Smartschool = @{ Enabled = $true; Url = $env:SMARTSCHOOL_URL }
                } })
        $anna = New-Student -InternalNumber 990011 -FirstName 'Keten' -LastName 'Een' -ClassCode '1AA'
        $bram = New-Student -InternalNumber 990012 -FirstName 'Keten' -LastName 'Twee' -ClassCode '1AA'
    }

    AfterAll {
        Set-Fault @{ mode = 'None' }
        Remove-LabUser
    }

    It 'maakt aan op beide platformen, ook na een storing bij Smartschool' {
        Set-Fault @{ mode = 'Error' }
        (Invoke-List $anna, $bram).Status | Should -Not -Be 'Succeeded'
        (Get-ADUser -Filter "employeeID -eq '990011'").SamAccountName | Should -Be 'keten.een'

        Set-Fault @{ mode = 'None' }
        (Invoke-List $anna, $bram).Status | Should -Be 'Succeeded'
        Get-Live 990011 | Sort-Object | Should -Be @('AD:1AA/True', 'Smartschool:1AA/True')
    }

    It 'klaswissel en uitschrijving op beide platformen' {
        $anna.ClassCode = '2AA'
        (Invoke-List $anna).Status | Should -Be 'Succeeded'
        Get-Live 990011 | Sort-Object | Should -Be @('AD:2AA/True', 'Smartschool:2AA/True')
        Get-Live 990012 | Sort-Object | Should -Be @('AD:/False', 'Smartschool:1AA/False')
    }

    It 'terugkerende leerling is op beide platformen weer actief' {
        (Invoke-List $anna, $bram).Status | Should -Be 'Succeeded'
        Get-Live 990012 | Sort-Object | Should -Be @('AD:1AA/True', 'Smartschool:1AA/True')
    }
}
