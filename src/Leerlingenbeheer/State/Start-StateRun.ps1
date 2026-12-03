function Start-StateRun {
    <#
    .SYNOPSIS
        Registreert een nieuwe run en geeft het run-ID terug. Ook previews worden geregistreerd (-Preview).
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Een preview-run moet ook geregistreerd worden; -WhatIf zou dat verhinderen.')]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory)]
        [ValidateSet('Import', 'JaarOvergang', 'Manual')]
        [string]$Kind,

        [switch]$Preview
    )

    $runId = [guid]::NewGuid().ToString()
    Invoke-StateQuery -Database $Database -Parameters @{
        id      = $runId
        kind    = $Kind
        whatIf  = [int]$Preview.IsPresent
        now     = [datetime]::UtcNow.ToString('o')
    } -Query 'INSERT INTO runs (run_id, kind, what_if, started_at) VALUES (@id, @kind, @whatIf, @now);' | Out-Null
    $runId
}
