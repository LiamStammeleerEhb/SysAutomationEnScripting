# Enkel op de lab-VM (echte AD). Overgeslagen zonder ActiveDirectory-module of LB_AD_STUDENTSOU.
# Vereist: OU's 'OU=1AA' en 'OU=2AA' onder LB_AD_STUDENTSOU, en LB_AD_DISABLEDOU, LB_AD_UPNSUFFIX.
BeforeDiscovery {
    $skip = -not (Get-Command Get-ADUser -ErrorAction Ignore) -or -not $env:LB_AD_STUDENTSOU
}

Describe 'AD-provider tegen lab-AD' -Skip:$skip {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
        $p = New-ADProvider -Settings @{
            StudentsOU = $env:LB_AD_STUDENTSOU; DisabledOU = $env:LB_AD_DISABLEDOU; UpnSuffix = $env:LB_AD_UPNSUFFIX
        }
        $id = '990001'   # fictieve leerling
        $student = New-Student -InternalNumber $id -FirstName 'Test' -LastName 'Labo' -ClassCode '1AA'
        $pw = & (Get-Module Leerlingenbeheer) { New-StudentPassword }   # private functie
        Get-ADUser -Filter "employeeID -eq '$id'" | Remove-ADUser -Confirm:$false
    }

    AfterAll {
        Get-ADUser -Filter "employeeID -eq '$id'" | Remove-ADUser -Confirm:$false
    }

    It 'doorloopt aanmaken, klaswissel, uitschrijven en heractiveren' {
        (Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'test.labo', $pw).Status | Should -Be 'Succeeded'
        (Invoke-ProviderOperation $p MoveClass -ArgumentList $id, '2AA').Status | Should -Be 'Succeeded'
        $row = (Invoke-ProviderOperation $p GetState).Output | Where-Object InternalNumber -EQ $id
        $row.ClassCode | Should -Be '2AA'

        (Invoke-ProviderOperation $p DisableAccount -ArgumentList $id).Status | Should -Be 'Succeeded'
        $row = (Invoke-ProviderOperation $p GetState).Output | Where-Object InternalNumber -EQ $id
        $row.Enabled | Should -BeFalse

        $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'ander.naam', $pw
        $r.Output | Should -Be 'test.labo'
        $row = (Invoke-ProviderOperation $p GetState).Output | Where-Object InternalNumber -EQ $id
        $row.Enabled | Should -BeTrue
        $row.ClassCode | Should -Be '1AA'
    }
}
