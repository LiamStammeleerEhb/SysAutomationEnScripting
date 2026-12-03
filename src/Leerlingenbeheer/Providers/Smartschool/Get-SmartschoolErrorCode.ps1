function Get-SmartschoolErrorCode {
    <#
    .SYNOPSIS
        Haalt de foutcodetabel op via returnJsonErrorCodes en cachet die per URL voor de sessie.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Settings,

        [switch]$Force
    )

    if (-not (Get-Variable -Name SmartschoolErrorCodes -Scope Script -ErrorAction Ignore)) {
        $script:SmartschoolErrorCodes = @{}
    }
    $url = $Settings['Url']
    if ($Force -or -not $script:SmartschoolErrorCodes.ContainsKey($url)) {
        $json = Invoke-SmartschoolCall -Settings $Settings -Method 'returnJsonErrorCodes' -Raw
        $table = @{}
        ($json | ConvertFrom-Json -AsHashtable).GetEnumerator() | ForEach-Object { $table["$($_.Key)"] = "$($_.Value)" }
        $script:SmartschoolErrorCodes[$url] = $table
    }
    $script:SmartschoolErrorCodes[$url]
}
