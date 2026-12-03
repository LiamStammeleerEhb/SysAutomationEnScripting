function Invoke-SmartschoolCall {
    <#
    .SYNOPSIS
        Roept één Smartschool-webservicemethode aan (SOAP). Foutcodes worden exceptions. Zie docs/functions.md.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        # @{ Url; Namespace; AccessCode (string of SecureString); TimeoutSec? }
        [Parameter(Mandatory)]
        [hashtable]$Settings,

        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z][A-Za-z0-9]*$')]
        [string]$Method,

        # Parameters na accesscode, in de volgorde van de API-documentatie.
        # IDictionary i.p.v. OrderedDictionary: Pester genereert anders een ongeldige [ordered]-typebeperking. Geef [ordered] mee (volgorde telt).
        [Collections.IDictionary]$Parameters,

        # Geen foutcode-controle (nodig voor returnJsonErrorCodes zelf).
        [switch]$Raw
    )

    foreach ($key in 'Url', 'AccessCode') {
        if (-not $Settings[$key]) { throw "Smartschool-instelling '$key' ontbreekt." }
    }
    $accessCode = $Settings.AccessCode
    if ($accessCode -is [securestring]) { $accessCode = ConvertFrom-SecureString $accessCode -AsPlainText }
    $namespace = if ($Settings['Namespace']) { $Settings['Namespace'] } else { $Settings.Url }

    $allParameters = [ordered]@{ accesscode = $accessCode }
    if ($Parameters) { foreach ($key in $Parameters.Keys) { $allParameters[$key] = $Parameters[$key] } }
    $envelope = New-SmartschoolSoapEnvelope -Method $Method -Namespace $namespace -Parameters $allParameters

    Write-Verbose "Smartschool: $Method"   # Nooit parameters loggen (accesscode, wachtwoorden).
    $request = @{
        Uri         = $Settings.Url
        Method      = 'Post'
        ContentType = 'text/xml; charset=utf-8'
        Headers     = @{ SOAPAction = "$namespace#$Method" }
        Body        = $envelope
        TimeoutSec  = if ($Settings['TimeoutSec']) { $Settings['TimeoutSec'] } else { 30 }
    }
    try {
        $response = Invoke-WebRequest @request -SkipHttpErrorCheck -ErrorAction Stop
    }
    catch {
        throw "Smartschool ${Method}: verbinding mislukt ($($_.Exception.Message))."
    }

    try { [xml]$xml = $response.Content }
    catch { throw "Smartschool ${Method}: ongeldig XML-antwoord." }

    $fault = $xml.SelectSingleNode("//*[local-name()='Fault']")
    if ($fault) {
        $message = $fault.SelectSingleNode("*[local-name()='faultstring']").InnerText
        throw "Smartschool ${Method}: SOAP-fout '$message'."
    }

    $returnNode = $xml.SelectSingleNode("//*[local-name()='${Method}Response']/*[1]")
    if (-not $returnNode) { throw "Smartschool ${Method}: geen returnwaarde in antwoord." }
    $value = $returnNode.InnerText

    if (-not $Raw -and $value -match '^\d+$' -and $value -ne '0') {
        $codes = Get-SmartschoolErrorCode -Settings $Settings
        if ($codes.ContainsKey($value)) {
            throw "Smartschool ${Method}: fout $value - $($codes[$value])."
        }
    }
    $value
}
