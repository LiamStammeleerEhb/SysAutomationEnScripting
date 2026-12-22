function Get-SecretKey {
    <#
    .SYNOPSIS
        Sleutel voor geheimen in de database: 32 willekeurige bytes in een bestand naast de config (school.key). Nooit in de database of in git.
    #>
    [CmdletBinding()]
    [OutputType([byte[]])]
    param(
        [Parameter(Mandatory)] [string]$ConfigPath,
        # Maakt de sleutel als hij nog niet bestaat. Bij het lezen niet: een nieuwe sleutel opent oude geheimen toch niet.
        [switch]$Create
    )

    $path = [IO.Path]::ChangeExtension($PSCmdlet.GetUnresolvedProviderPathFromPSPath($ConfigPath), '.key')
    if ($Create -and -not [IO.File]::Exists($path)) {
        # CreateNew: twee processen tegelijk kunnen elkaars sleutel niet overschrijven.
        $stream = [IO.FileStream]::new($path, 'CreateNew', 'Write', 'None')
        try {
            if (-not $IsWindows) { & chmod 600 $path }
            $stream.Write([Security.Cryptography.RandomNumberGenerator]::GetBytes(32), 0, 32)
        }
        finally { $stream.Dispose() }
    }
    if (-not [IO.File]::Exists($path)) { throw "Sleutelbestand '$path' ontbreekt. Zet het terug, of vul het geheim opnieuw in op de pagina Extensies." }
    $key = [IO.File]::ReadAllBytes($path)
    if ($key.Length -ne 32) { throw "Sleutelbestand '$path' is beschadigd." }
    , $key
}
