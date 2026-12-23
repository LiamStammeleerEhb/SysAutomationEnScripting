function New-ProtectedFile {
    <#
    .SYNOPSIS
        Maakt een leeg bestand dat enkel de huidige gebruiker kan lezen, en geeft de open stream terug. Overschrijft nooit.
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Intern; de aanroeper beslist (preview schrijft nooit).')]
    [OutputType([IO.FileStream])]
    param([Parameter(Mandatory)] [string]$Path)

    $full = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($full))
    [IO.FileStream]::new($full, 'CreateNew', 'Write', 'None').Dispose()
    try {
        # Rechten vóór er iets in staat. Lukt dat niet, dan liever geen bestand dan een leesbaar bestand.
        if ($IsWindows) {
            $acl = [Security.AccessControl.FileSecurity]::new()
            $acl.SetAccessRuleProtection($true, $false)   # niets overnemen van de map
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.WindowsIdentity]::GetCurrent().User, 'FullControl', 'Allow'))
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($full), $acl)
        }
        else {
            & chmod 600 $full
            if ($LASTEXITCODE) { throw 'chmod mislukt.' }
        }
        [IO.FileStream]::new($full, 'Open', 'Write', 'Read')
    }
    catch {
        [IO.File]::Delete($full)
        throw "Kan '$full' niet afschermen: $($_.Exception.Message)"
    }
}
