BeforeDiscovery {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    $functions = (Get-Module Leerlingenbeheer).ExportedFunctions.Keys | Sort-Object | ForEach-Object { @{ Name = $_ } }
}

BeforeAll {
    Import-Module "$PSScriptRoot/../../src/Leerlingenbeheer/Leerlingenbeheer.psd1" -Force
    $common = [Management.Automation.PSCmdlet]::CommonParameters + [Management.Automation.PSCmdlet]::OptionalCommonParameters
}

Describe 'Comment-based help: <Name>' -ForEach $functions {
    BeforeAll {
        $help = Get-Help $Name -Full
        $parameters = (Get-Command $Name).Parameters.Keys | Where-Object { $_ -notin $common }
    }

    It 'heeft een synopsis' {
        # Zonder help genereert PowerShell de syntax als synopsis.
        "$($help.Synopsis)".Trim() | Should -Not -BeLike "$Name *"
        "$($help.Synopsis)".Trim() | Should -Not -BeNullOrEmpty
    }

    It 'beschrijft elke parameter' {
        foreach ($p in $parameters) {
            $entry = @($help.parameters.parameter) | Where-Object name -EQ $p
            "$($entry.description.Text)".Trim() | Should -Not -BeNullOrEmpty -Because "parameter -$p van $Name"
        }
    }

    It 'heeft een voorbeeld' {
        $help.examples.example | Should -Not -BeNullOrEmpty
    }
}

Describe 'about_Leerlingenbeheer' {
    It 'wordt gevonden door Get-Help' {
        $about = Get-Help about_Leerlingenbeheer
        "$about" | Should -Match 'Invoke-JaarOvergang'
    }
}
