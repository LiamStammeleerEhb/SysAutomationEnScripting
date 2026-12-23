function Get-StateFingerprint {
    <#
    .SYNOPSIS
        Vingerafdruk van de state, de uitgevoerde runs en de extensies. Verandert bij elke wijziging; previews tellen niet mee. Zie docs/functions.md.
    .PARAMETER Database
        Pad naar de state-database.
    .EXAMPLE
        $voor = Get-StateFingerprint -Database $db   # vóór New-SyncPlan, daarna Invoke-SyncPlan -ExpectedState $voor
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Database
    )

    $rows = Invoke-StateQuery -Database $Database -Query @'
SELECT 'r|' || quote(run_id) || quote(status) AS line FROM runs WHERE what_if = 0
UNION ALL
SELECT 's|' || quote(internal_number) || quote(first_name) || quote(last_name) || quote(class_code) || quote(group_code)
            || quote(birth_date) || quote(status) || quote(updated_at) FROM students
UNION ALL
SELECT 'a|' || quote(internal_number) || quote(provider) || quote(username) || quote(class_code) || quote(external_id) || enabled || quote(updated_at) FROM accounts
UNION ALL
SELECT 'i|' || quote(source) || quote(external_id) || quote(internal_number) FROM student_ids
UNION ALL
SELECT 'p|' || quote(internal_number) || quote(school_year) || quote(from_class) || quote(to_class) || quote(status) || quote(run_id) FROM promotions
UNION ALL
SELECT 'e|' || quote(name) || quote(type) || enabled || quote(settings) FROM extensions
UNION ALL
SELECT 'k|' || quote(provider) || quote(key) || quote(value) FROM secrets
ORDER BY 1;
'@
    $text = @($rows | Select-Object -ExpandProperty line) -join "`n"
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text)))
}
