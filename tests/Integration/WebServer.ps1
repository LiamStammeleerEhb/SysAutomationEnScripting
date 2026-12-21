# Hulpfuncties voor tests tegen de echte webserver (Pode) in een eigen proces.
function Start-WebServer([int]$Port, [string]$ConfigPath, [string]$DatabasePath, [string]$OutputPath, [string]$Log, [string[]]$Extra = @()) {
    $root = Resolve-Path "$PSScriptRoot/../.."
    $process = Start-Process pwsh -PassThru -RedirectStandardOutput $Log -RedirectStandardError "$Log.err" -ArgumentList @(
        '-NoLogo', '-NonInteractive', '-File', "`"$root/web/server.ps1`"", '-Port', $Port, '-ConfigPath', "`"$ConfigPath`"",
        '-DatabasePath', "`"$DatabasePath`"", '-OutputPath', "`"$OutputPath`"" + $Extra)
    foreach ($try in 1..60) {
        try { Invoke-WebRequest "http://127.0.0.1:$Port/login" -TimeoutSec 2 | Out-Null; return $process } catch { Start-Sleep -Milliseconds 500 }
    }
    $process.Kill()
    throw "Webinterface start niet: $(Get-Content $Log, "$Log.err" -Raw)"
}

# Maakt een gebruiker met een willekeurig wachtwoord en geeft dat wachtwoord terug.
function New-TestUser([string]$Database, [string]$Username, [string]$Role) {
    Initialize-StateDatabase -Path $Database | Out-Null
    $text = "Test-$([guid]::NewGuid())"
    $secret = [securestring]::new()
    foreach ($c in $text.ToCharArray()) { $secret.AppendChar($c) }
    New-WebUser -Database $Database -Username $Username -Role $Role -Password $secret | Out-Null
    $text
}

function Get-PageToken([string]$Html) { [regex]::Match($Html, 'name="token" value="([^"]+)"').Groups[1].Value }

# Meldt aan en geeft de WebRequestSession met het cookie terug.
function Connect-TestUser([string]$Base, [string]$Username, [string]$Password) {
    $login = Invoke-WebRequest "$Base/login" -SessionVariable session
    $response = Invoke-WebRequest "$Base/login" -Method Post -WebSession $session -Body @{ token = Get-PageToken $login.Content; gebruikersnaam = $Username; wachtwoord = $Password } -SkipHttpErrorCheck
    if ($response.StatusCode -ne 200) { throw "Aanmelden als '$Username' mislukt ($($response.StatusCode))." }
    $session
}
