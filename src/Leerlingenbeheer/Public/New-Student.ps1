function New-Student {
    <#
    .SYNOPSIS
        Maakt één genormaliseerd leerlingobject. Zie docs/functions.md.
    .PARAMETER InternalNumber
        Eigen nummer van dit programma, zonder spaties. Leeg = nog te bepalen (Resolve-StudentIdentity).
    .PARAMETER FirstName
        Voornaam.
    .PARAMETER LastName
        Achternaam.
    .PARAMETER ClassCode
        Klascode (wordt uppercase, zonder spaties).
    .PARAMETER GroupCode
        Optionele groepcode (bv. 1A).
    .PARAMETER BirthDate
        Optionele geboortedatum.
    .EXAMPLE
        New-Student -InternalNumber 1001 -FirstName 'Émile' -LastName 'Dubois' -ClassCode '1aa'
    #>
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Maakt enkel een object in het geheugen.')]
    [OutputType('Leerlingenbeheer.Student')]
    param(
        [Parameter(ValueFromPipelineByPropertyName)]
        [AllowEmptyString()]
        [ValidatePattern('^\s*\S*\s*$')]
        [string]$InternalNumber,

        [Parameter(Mandatory, ValueFromPipelineByPropertyName)]
        [ValidateNotNullOrEmpty()]
        [string]$FirstName,

        [Parameter(Mandatory, ValueFromPipelineByPropertyName)]
        [ValidateNotNullOrEmpty()]
        [string]$LastName,

        [Parameter(Mandatory, ValueFromPipelineByPropertyName)]
        [ValidateNotNullOrEmpty()]
        [string]$ClassCode,

        [Parameter(ValueFromPipelineByPropertyName)]
        [AllowEmptyString()]
        [string]$GroupCode,

        [Parameter(ValueFromPipelineByPropertyName)]
        [Nullable[datetime]]$BirthDate
    )

    process {
        $first = ConvertTo-NormalizedText $FirstName
        $last = ConvertTo-NormalizedText $LastName
        if (-not $first -or -not $last) {
            throw "Leerling '$InternalNumber$(if (-not $InternalNumber) { "$FirstName $LastName".Trim() })': voornaam en naam mogen niet leeg zijn."
        }

        [pscustomobject]@{
            PSTypeName     = 'Leerlingenbeheer.Student'
            InternalNumber = $InternalNumber.Trim()
            FirstName      = $first
            LastName       = $last
            ClassCode      = (ConvertTo-NormalizedText $ClassCode).ToUpperInvariant() -replace ' ', ''
            GroupCode      = (ConvertTo-NormalizedText $GroupCode).ToUpperInvariant() -replace ' ', ''
            BirthDate      = if ($BirthDate) { $BirthDate.Date } else { $null }
        }
    }
}
