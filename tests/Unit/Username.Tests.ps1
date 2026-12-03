BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
}

Describe 'Get-StudentUsername' {
    BeforeAll {
        $student = New-Student -InternalNumber 'A12' -FirstName 'Émile-Jean' -LastName "D'Hondt van Damme" -ClassCode '1A'
    }

    It 'verwijdert accenten en speciale tekens' {
        InModuleScope Leerlingenbeheer -Parameters @{ s = $student } {
            Get-StudentUsername -Student $s -MaxLength 50 | Should -Be 'emilejean.dhondtvandamme'
        }
    }

    It 'ondersteunt {f} en {id}' {
        InModuleScope Leerlingenbeheer -Parameters @{ s = $student } {
            Get-StudentUsername -Student $s -Format '{f}{last}{id}' -MaxLength 50 | Should -Be 'edhondtvandammea12'
        }
    }

    It 'respecteert MaxLength zonder punt op het einde' {
        InModuleScope Leerlingenbeheer -Parameters @{ s = $student } {
            $name = Get-StudentUsername -Student $s -MaxLength 10
            $name.Length | Should -BeLessOrEqual 10
            $name | Should -Not -Match '\.$'
        }
    }

    It 'voegt suffix toe bij botsing (case-insensitive)' {
        InModuleScope Leerlingenbeheer -Parameters @{ s = $student } {
            $existing = 'EMILEJEAN.DHONDTVANDA', 'emilejean.dhondtvand2'
            $name = Get-StudentUsername -Student $s -MaxLength 21 -Existing $existing
            $name | Should -Be 'emilejean.dhondtvand3'
        }
    }
}
