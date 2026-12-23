# Enkel op de lab-VM (echte AD). Overgeslagen zonder ActiveDirectory-module of LB_AD_STUDENTSOU.
# Vereist: OU's 'OU=1AA' en 'OU=2AA' onder LB_AD_STUDENTSOU, en LB_AD_DISABLEDOU, LB_AD_UPNSUFFIX.
# Maakt tijdelijk de groepen LBTEST-1AA en LBTEST-2AA en één fictieve leerling aan, en ruimt die op.
BeforeDiscovery {
    $skip = -not (Get-Command Get-ADUser -ErrorAction Ignore) -or -not $env:LB_AD_STUDENTSOU
}

Describe 'AD-provider tegen lab-AD' -Skip:$skip {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
        $p = New-ADProvider -Settings @{
            StudentsOU = $env:LB_AD_STUDENTSOU; DisabledOU = $env:LB_AD_DISABLEDOU; UpnSuffix = $env:LB_AD_UPNSUFFIX
            ClassGroupFormat = 'LBTEST-{0}'
        }
        $id = '990001'   # fictieve leerling
        $student = New-Student -InternalNumber $id -FirstName 'Test' -LastName 'Labo' -ClassCode '1AA'
        $pw = & (Get-Module Leerlingenbeheer) { New-StudentPassword }   # private functie

        function Remove-LabData {
            Get-ADUser -Filter "employeeID -eq '$id'" | Remove-ADUser -Confirm:$false
            foreach ($name in 'LBTEST-1AA', 'LBTEST-2AA') {
                Get-ADGroup -Filter "Name -eq '$name'" | Remove-ADGroup -Confirm:$false
            }
        }
        function Invoke-Step([string]$Operation, [object[]]$ArgumentList = @()) {
            $r = Invoke-ProviderOperation $p $Operation -ArgumentList $ArgumentList
            $r.Status | Should -Be 'Succeeded' -Because "$Operation gaf: $($r.Error)"
            $r.Output
        }
        function Get-LabRow { Invoke-Step GetState | Where-Object InternalNumber -EQ $id }
        function Get-LabGroup {
            @(Get-ADUser -Filter "employeeID -eq '$id'" | Get-ADPrincipalGroupMembership |
                Where-Object Name -Like 'LBTEST-*' | Select-Object -ExpandProperty Name) -join ','
        }

        Remove-LabData
    }

    AfterAll {
        Remove-LabData
    }

    It 'doorloopt aanmaken, klaswissel, uitschrijven en heractiveren' {
        Invoke-Step EnsureClass '1AA' | Out-Null
        Invoke-Step EnsureClass '2AA' | Out-Null

        $made = Invoke-Step NewAccount $student, 'test.labo', $pw
        $made.Username | Should -Be 'test.labo'
        $guid = $made.ExternalId
        $guid | Should -Be "$((Get-ADUser -Filter "employeeID -eq '$id'").ObjectGUID)"
        Get-LabGroup | Should -Be 'LBTEST-1AA'

        Invoke-Step MoveClass $guid, '2AA'
        (Get-LabRow).ClassCode | Should -Be '2AA'
        Get-LabGroup | Should -Be 'LBTEST-2AA'

        Invoke-Step DisableAccount $guid
        (Get-LabRow).Enabled | Should -BeFalse
        Get-LabGroup | Should -BeNullOrEmpty

        $r = Invoke-Step NewAccount $student, 'ander.naam', $pw, $null, $guid
        $r.Username | Should -Be 'test.labo'
        $r.PasswordSet | Should -BeTrue
        $row = Get-LabRow
        $row.Enabled | Should -BeTrue
        $row.ClassCode | Should -Be '1AA'
        Get-LabGroup | Should -Be 'LBTEST-1AA'

        # Bezette gebruikersnaam van iemand anders: weigeren. Onbekend ID: duidelijke fout.
        $other = New-Student -InternalNumber '990002' -FirstName 'Test' -LastName 'Labo' -ClassCode '1AA'
        (Invoke-ProviderOperation $p NewAccount -ArgumentList $other, 'test.labo', $pw).Error | Should -Match 'bestaat al'
        (Invoke-ProviderOperation $p MoveClass -ArgumentList ([guid]::NewGuid().ToString()), '2AA').Error | Should -Match 'bestaat niet meer'

        # Actief bestaand account: wachtwoord blijft, een verdwenen klasgroep komt terug.
        $user = Get-ADUser -Filter "employeeID -eq '$id'" -Properties pwdLastSet
        Remove-ADGroupMember -Identity 'LBTEST-1AA' -Members $user.SamAccountName -Confirm:$false
        (Invoke-Step NewAccount $student, 'ander.naam', $pw, $null, $guid).PasswordSet | Should -BeFalse
        (Get-ADUser -Filter "employeeID -eq '$id'" -Properties pwdLastSet).pwdLastSet | Should -Be $user.pwdLastSet
        Get-LabGroup | Should -Be 'LBTEST-1AA'
    }
}
