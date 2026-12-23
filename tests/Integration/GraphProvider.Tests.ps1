# Enkel tegen een test-tenant (bv. M365 developer tenant). Overgeslagen zonder LB_GRAPH_TENANTID.
# Vereist: LB_GRAPH_TENANTID, LB_GRAPH_CLIENTID, LB_GRAPH_UPNSUFFIX, LB_GRAPH_CERTPATH (+ LB_GRAPH_CERTPASSWORD)
# en app-rechten User.ReadWrite.All, User-PasswordProfile.ReadWrite.All, Group.ReadWrite.All (admin consent).
BeforeDiscovery {
    $skip = -not $env:LB_GRAPH_TENANTID
}

Describe 'Graph-provider tegen test-tenant' -Skip:$skip {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
        $p = New-GraphProvider -Settings @{ ClassGroupFormat = 'LB-Test-{0}' }
        $id = '990001'   # fictieve leerling
        $student = New-Student -InternalNumber $id -FirstName 'Test' -LastName 'Labo' -ClassCode '1AA'
        $pw = & (Get-Module Leerlingenbeheer) { New-StudentPassword }   # private functie

        # Opruimen: account en testgroepen definitief verwijderen.
        $cleanup = {
            InModuleScope Leerlingenbeheer -Parameters @{ c = $p.Context; id = $id } {
                $user = Find-GraphStudentUser -Context $c -UserPrincipalName "test.labo@$($c.UpnSuffix)"
                if ($user) {
                    Invoke-GraphRequest -Context $c -Method Delete -Path "/users/$($user.id)" | Out-Null
                    Invoke-GraphRequest -Context $c -Method Delete -Path "/directory/deletedItems/$($user.id)" | Out-Null
                }
                foreach ($class in '1AA', '2AA') {
                    $group = Get-GraphGroupId -Context $c -Name ($c.ClassGroupFormat -f $class)
                    if ($group) { Invoke-GraphRequest -Context $c -Method Delete -Path "/groups/$group" | Out-Null }
                }
            }
        }
        & $cleanup
    }

    AfterAll {
        & $cleanup
    }

    It 'doorloopt klassen aanmaken, aanmaken, klaswissel, uitschrijven en heractiveren' {
        foreach ($class in '1AA', '2AA') {
            (Invoke-ProviderOperation $p EnsureClass -ArgumentList $class).Status | Should -Be 'Succeeded'
        }
        $made = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'test.labo', $pw
        $made.Status | Should -Be 'Succeeded'
        $account = $made.Output.ExternalId
        (Invoke-ProviderOperation $p MoveClass -ArgumentList $account, '2AA').Status | Should -Be 'Succeeded'
        $row = (Invoke-ProviderOperation $p GetState).Output | Where-Object InternalNumber -EQ $id
        $row.ClassCode | Should -Be '2AA'

        (Invoke-ProviderOperation $p DisableAccount -ArgumentList $account).Status | Should -Be 'Succeeded'
        $row = (Invoke-ProviderOperation $p GetState).Output | Where-Object InternalNumber -EQ $id
        $row.Enabled | Should -BeFalse

        $r = Invoke-ProviderOperation $p NewAccount -ArgumentList $student, 'test.labo', $pw, $null, $account
        $r.Status | Should -Be 'Succeeded'
        $r.Output.Username | Should -Be 'test.labo'
    }
}
