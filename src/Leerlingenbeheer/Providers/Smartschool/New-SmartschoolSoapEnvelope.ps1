function New-SmartschoolSoapEnvelope {
    <#
    .SYNOPSIS
        Bouwt een SOAP 1.1 rpc-envelope voor één Smartschool-methode. Parametervolgorde = volgorde in de hashtable.
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Bouwt enkel een string.')]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$Method,

        [Parameter(Mandatory)]
        [string]$Namespace,

        [Collections.Specialized.OrderedDictionary]$Parameters = [ordered]@{}
    )

    $escape = { param($value) [Security.SecurityElement]::Escape([string]$value) }

    $body = foreach ($name in $Parameters.Keys) {
        if ($name -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') { throw "Ongeldige parameternaam '$name'." }
        $value = $Parameters[$name]
        if ($value -is [bool]) { $type, $text = 'xsd:boolean', "$value".ToLowerInvariant() }
        elseif ($value -is [int] -or $value -is [long]) { $type, $text = 'xsd:int', "$value" }
        else { $type, $text = 'xsd:string', (& $escape $value) }
        "<$name xsi:type=`"$type`">$text</$name>"
    }

    @"
<?xml version="1.0" encoding="utf-8"?>
<soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:ns="$(& $escape $Namespace)">
<soap:Body><ns:$Method>$($body -join '')</ns:$Method></soap:Body>
</soap:Envelope>
"@
}
