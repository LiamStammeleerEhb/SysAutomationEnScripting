function Resolve-StudentIdentity {
    <#
    .SYNOPSIS
        Koppelt rijen uit een lijst aan leerlingen in de state en geeft nieuwe leerlingen een eigen nummer. Wijzigt niets. Zie docs/functions.md.
    .PARAMETER Student
        Rijen uit Import-StudentList. InternalNumber is hier het nummer uit de lijst en mag leeg zijn.
    .PARAMETER Database
        Pad naar de state-database.
    .PARAMETER Answer
        Antwoorden op eerdere vragen: rijnummer -> eigen nummer van de leerling, of NIEUW.
    .PARAMETER AlwaysAsk
        Nooit automatisch koppelen op naam (formulier 'Leerling toevoegen').
    .EXAMPLE
        Resolve-StudentIdentity -Student (Import-StudentList ./in/lijst.csv) -Database $db
    #>
    [CmdletBinding()]
    [OutputType('Leerlingenbeheer.IdentityResult')]
    param(
        [Parameter(Mandatory)]
        [PSTypeName('Leerlingenbeheer.Student')]
        [object[]]$Student,

        [Parameter(Mandatory)]
        [string]$Database,

        [hashtable]$Answer = @{},

        [switch]$AlwaysAsk
    )

    $exact = { param($s) "$($s.FirstName) $($s.LastName)".ToLowerInvariant() }
    $plain = { param($s) ConvertTo-NormalizedText "$($s.FirstName)$($s.LastName)" -AsciiOnly }
    $swapped = { param($s) ConvertTo-NormalizedText "$($s.LastName)$($s.FirstName)" -AsciiOnly }
    $label = { param($row) "Rij $($row.Key) ($($row.Student.FirstName) $($row.Student.LastName))" }

    $known = @(Get-StateStudent -Database $Database)
    $byId = @{}
    $byListNumber = @{}
    $byName = @{}
    foreach ($k in $known) {
        $byId[$k.InternalNumber] = $k
        if ($k.ListNumber) { $byListNumber[$k.ListNumber] = $k }
        $name = & $exact $k
        if (-not $byName.ContainsKey($name)) { $byName[$name] = [Collections.Generic.List[object]]::new() }
        $byName[$name].Add($k)
    }
    $byUsername = @{}
    foreach ($a in Get-StateAccount -Database $Database) {
        # Zelfde gebruikersnaam bij twee leerlingen (elk op een ander platform) zegt niets.
        if ($byUsername.ContainsKey($a.Username) -and $byUsername[$a.Username] -ne $a.InternalNumber) { $byUsername[$a.Username] = $null }
        else { $byUsername[$a.Username] = $a.InternalNumber }
    }

    $warnings = [Collections.Generic.List[string]]::new()
    $errors = [Collections.Generic.List[string]]::new()
    $questions = [Collections.Generic.List[object]]::new()
    $claimed = @{}   # eigen nummer -> rij

    $index = 0
    $rows = foreach ($s in $Student) {
        $index++
        $get = { param($Field) if ($s.PSObject.Properties[$Field]) { "$($s.$Field)".Trim() } else { '' } }
        @{
            Key      = if (& $get 'RowNumber') { & $get 'RowNumber' } else { "$index" }
            Student  = $s
            Number   = "$($s.InternalNumber)".Trim()
            Username = & $get 'Username'
            Name     = & $exact $s
            Match    = $null
            How      = $null
            Done     = $false
            Skip     = $false
        }
    }

    function Add-Match($Row, $Known, $How) {
        if ($claimed.ContainsKey($Known.InternalNumber)) {
            $errors.Add("$(& $label $Row) en $(& $label $claimed[$Known.InternalNumber]) zijn aan dezelfde leerling gekoppeld ($($Known.InternalNumber)).")
        }
        $claimed[$Known.InternalNumber] = $Row
        $Row.Match, $Row.How, $Row.Done = $Known, $How, $true
    }
    # Zelfde persoon uitgesloten? Beide geboortedata gekend en verschillend, of elk een ander nummer in de lijst.
    $conflict = {
        param($Row, $Known)
        ($Row.Student.BirthDate -and $Known.BirthDate -and $Row.Student.BirthDate -ne $Known.BirthDate) -or ($Row.Number -and $Known.ListNumber -and $Row.Number -ne $Known.ListNumber)
    }
    $sameDate = { param($Row, $Known) $Row.Student.BirthDate -and $Known.BirthDate -and $Row.Student.BirthDate -eq $Known.BirthDate }

    # 1. Zeker: antwoord, eigen nummer, nummer uit de lijst, gebruikersnaam.
    foreach ($row in $rows) {
        $given = "$($Answer[$row.Key])".Trim()
        if ($given -eq 'NIEUW') { $row.Done = $true; continue }
        if ($given -and $byId.ContainsKey($given)) { Add-Match $row $byId[$given] 'Antwoord'; continue }
        if ($row.Number -and $byId.ContainsKey($row.Number)) {
            Add-Match $row $byId[$row.Number] 'Nummer'
            $row.Number = ''   # ons eigen nummer (bv. rollback-bestand) is geen lijstnummer
        }
        elseif ($row.Number -and $byListNumber.ContainsKey($row.Number)) { Add-Match $row $byListNumber[$row.Number] 'Nummer' }
        elseif ($row.Username) {
            if ($byUsername[$row.Username]) { Add-Match $row $byId[$byUsername[$row.Username]] 'Gebruikersnaam' }
            else { $warnings.Add("$(& $label $row): gebruikersnaam '$($row.Username)' is niet gekend.") }
        }
    }

    # Dezelfde rij twee keer, zonder iets om ze te onderscheiden.
    $twins = $rows | Where-Object { -not $_.Done -and -not $_.Number -and -not $_.Username } | Group-Object { "$($_.Name)|$($_.Student.ClassCode)|$($_.Student.BirthDate)" } | Where-Object Count -GT 1
    foreach ($group in $twins) {
        $extra = @($group.Group | Select-Object -Skip 1)
        if ($group.Group[0].Student.BirthDate) {
            foreach ($row in $extra) { $warnings.Add("$(& $label $row): staat dubbel in de lijst, overgeslagen."); $row.Skip = $true; $row.Done = $true }
        }
        else { $errors.Add("$(& $label $group.Group[0]) staat $($group.Count) keer in $($group.Group[0].Student.ClassCode). Verwijder de dubbele rij, of vul een geboortedatum in als het verschillende leerlingen zijn.") }
    }

    # 2. Exact dezelfde naam: enkel automatisch als er maar één mogelijkheid is.
    if (-not $AlwaysAsk) {
        foreach ($group in $rows | Where-Object { -not $_.Done -and $byName.ContainsKey($_.Name) } | Group-Object { $_.Name }) {
            $open = { @($group.Group | Where-Object { -not $_.Done }) }
            $free = { @($byName[$group.Name] | Where-Object { -not $claimed.ContainsKey($_.InternalNumber) }) }
            foreach ($rule in $sameDate, { param($Row, $Known) $Known.Status -eq 'Active' -and $Row.Student.ClassCode -eq $Known.ClassCode }) {
                foreach ($row in & $open) {
                    $hits = @(& $free | Where-Object { (& $rule $row $_) -and -not (& $conflict $row $_) })
                    if ($hits.Count -eq 1 -and @(& $open | Where-Object { (& $rule $_ $hits[0]) -and -not (& $conflict $_ $hits[0]) }).Count -eq 1) { Add-Match $row $hits[0] 'Naam' }
                }
            }
            $left = @(& $open)
            $active = @(& $free | Where-Object Status -EQ 'Active')
            if ($left.Count -eq 1 -and $active.Count -eq 1 -and -not (& $conflict $left[0] $active[0])) { Add-Match $left[0] $active[0] 'Naam' }
        }
    }

    # 3. Al de rest: vragen als iemand die nog niet gekoppeld is erop lijkt, anders een nieuwe leerling.
    $open = @($rows | Where-Object { -not $_.Done })
    if ($open) {
        $free = @($known | Where-Object { -not $claimed.ContainsKey($_.InternalNumber) } | ForEach-Object { @{ Known = $_; Name = & $exact $_; Plain = & $plain $_ } })
        foreach ($row in $open) {
            $names = @(& $plain $row.Student; & $swapped $row.Student) | Where-Object { $_ }
            $candidates = foreach ($f in $free) {
                $limit = if (& $sameDate $row $f.Known) { 2 } elseif (& $conflict $row $f.Known) { 0 } else { 1 }
                $similar = $f.Name -eq $row.Name
                foreach ($name in $names) { if (-not $similar -and $f.Plain) { $similar = Test-SimilarName -Left $name -Right $f.Plain -Limit $limit } }
                if ($similar) { $f.Known }
            }
            if ($candidates) {
                $questions.Add([pscustomobject]@{
                        PSTypeName = 'Leerlingenbeheer.IdentityQuestion'
                        Key        = $row.Key
                        Student    = $row.Student
                        Candidates = @($candidates | Sort-Object Status, LastName, FirstName, InternalNumber)
                    })
            }
        }
    }

    # 4. Eigen nummer invullen.
    $next = 0
    foreach ($id in $byId.Keys) { if ($id -match '^L(\d{1,9})$' -and [int]$Matches[1] -gt $next) { $next = [int]$Matches[1] } }
    $matched = [Collections.Generic.List[object]]::new()
    $students = foreach ($row in $rows) {
        if ($row.Skip) { continue }
        $s = $row.Student.PSObject.Copy()
        if ($row.Match) {
            $s.InternalNumber = $row.Match.InternalNumber
            if (-not $s.BirthDate) { $s.BirthDate = $row.Match.BirthDate }   # een lijst zonder datum wist ze niet
            if ($row.How -ne 'Nummer') {
                $matched.Add([pscustomobject]@{
                        PSTypeName     = 'Leerlingenbeheer.IdentityMatch'
                        Name           = "$($s.FirstName) $($s.LastName)"
                        ClassCode      = $s.ClassCode
                        InternalNumber = $s.InternalNumber
                        KnownName      = "$($row.Match.FirstName) $($row.Match.LastName)"
                        KnownClass     = $row.Match.ClassCode
                        How            = $row.How   # Naam | Gebruikersnaam | Antwoord
                    })
            }
        }
        else { $next++; $s.InternalNumber = 'L{0:D5}' -f $next }
        $s | Add-Member -NotePropertyName ListNumber -NotePropertyValue $row.Number -Force
        $s
    }

    [pscustomobject]@{
        PSTypeName = 'Leerlingenbeheer.IdentityResult'
        Students   = @($students)
        Matches    = $matched.ToArray()
        Questions  = $questions.ToArray()
        Errors     = $errors.ToArray()
        Warnings   = $warnings.ToArray()
    }
}
