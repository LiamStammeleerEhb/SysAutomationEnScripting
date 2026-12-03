function ConvertTo-SmartschoolDate {
    <#
    .SYNOPSIS
        Datum als 'yyyy-MM-dd' voor Smartschool (officialDate). Leeg = vandaag.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()] $Date)

    if ($Date) { ([datetime]$Date).ToString('yyyy-MM-dd') } else { (Get-Date).ToString('yyyy-MM-dd') }
}
