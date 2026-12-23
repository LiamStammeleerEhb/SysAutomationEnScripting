function Get-StudentOverview {
    <#
    .SYNOPSIS
        Leerlingen uit de state met per platform de toestand van hun account en of die afwijkt van de gewenste toestand. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Provider
        Namen van de ingeschakelde platformen. Enkel die tellen mee als afwijking; andere platformen uit de state worden wel getoond.
    .PARAMETER InternalNumber
        Enkel deze leerling.
    .EXAMPLE
        Get-StudentOverview -Database $db -Provider AD, Smartschool | Where-Object Deviates
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.StudentOverview')]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [string[]]$Provider = @(),

        [string]$InternalNumber
    )

    $filter = @{}
    if ($InternalNumber) { $filter.InternalNumber = $InternalNumber }
    $accounts = @{}
    $names = [Collections.Generic.SortedSet[string]]::new([string[]]@($Provider | Where-Object { $_ }), [StringComparer]::OrdinalIgnoreCase)
    foreach ($a in Get-StateAccount -Database $Database @filter) {
        $accounts["$($a.Provider)|$($a.InternalNumber)"] = $a
        [void]$names.Add($a.Provider)
    }

    foreach ($s in Get-StateStudent -Database $Database @filter) {
        $username = $null
        $platforms = foreach ($name in $names) {
            $a = $accounts["$name|$($s.InternalNumber)"]
            if ($a -and -not $username) { $username = $a.Username }
            $enforced = $name -in $Provider
            $status = if (-not $a) { 'None' } elseif ($a.Enabled) { 'Active' } else { 'Disabled' }
            $deviation = if (-not $enforced) { $null }
            elseif ($s.Status -eq 'Left') { if ($status -eq 'Active') { 'StillActive' } }
            elseif ($status -eq 'None') { 'NoAccount' }
            elseif ($status -eq 'Disabled') { 'Disabled' }
            elseif ($a.ClassCode -ne $s.ClassCode) { 'OtherClass' }
            [pscustomobject]@{
                Provider  = $name
                Enforced  = $enforced      # ingeschakeld platform: hoort te kloppen
                Status    = $status        # Active | Disabled | None
                Username  = if ($a) { $a.Username } else { $null }
                ExternalId = if ($a) { $a.ExternalId } else { $null }
                ClassCode = if ($a) { $a.ClassCode } else { $null }
                UpdatedAt = if ($a) { $a.UpdatedAt } else { $null }
                Deviation = $deviation     # $null | NoAccount | Disabled | OtherClass | StillActive
            }
        }
        [pscustomobject]@{
            PSTypeName     = 'Leerlingenbeheer.StudentOverview'
            InternalNumber = $s.InternalNumber
            FirstName      = $s.FirstName
            LastName       = $s.LastName
            ClassCode      = $s.ClassCode
            GroupCode      = $s.GroupCode
            BirthDate      = $s.BirthDate
            Status         = $s.Status
            ListNumber     = $s.ListNumber
            UpdatedAt      = $s.UpdatedAt
            Username       = $username
            Accounts       = @($platforms)
            Deviates       = [bool]@($platforms | Where-Object { $_ -and $_.Deviation })
        }
    }
}
