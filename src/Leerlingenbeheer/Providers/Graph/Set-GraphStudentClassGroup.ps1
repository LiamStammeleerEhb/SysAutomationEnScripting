function Set-GraphStudentClassGroup {
    <#
    .SYNOPSIS
        Zet klasgroeplidmaatschap (ClassGroupFormat) van oude naar nieuwe klas; herstelt ook een ontbrekend lidmaatschap. Doet niets zonder ClassGroupFormat.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [hashtable]$Context,
        # Graph object-id van de gebruiker.
        [Parameter(Mandatory)] [string]$UserId,
        [string]$OldClassCode,
        [string]$NewClassCode
    )

    $format = $Context.ClassGroupFormat
    if (-not $format) { return }

    # Eerst toevoegen: ontbreekt de nieuwe groep, dan blijft de leerling in de oude.
    if ($NewClassCode -and $PSCmdlet.ShouldProcess($format -f $NewClassCode, 'Lid toevoegen')) {
        $name = $format -f $NewClassCode
        $groupId = Get-GraphGroupId -Context $Context -Name $name
        if (-not $groupId) { throw "Graph: klasgroep '$name' bestaat niet (aanmaken via jaarovergang/EnsureClass)." }
        $ref = @{ '@odata.id' = "$($Context.GraphUrl.TrimEnd('/'))/directoryObjects/$UserId" }
        $attempt = 0
        while ($true) {
            try {
                Invoke-GraphRequest -Context $Context -Method Post -Path "/groups/$groupId/members/`$ref" -Body $ref | Out-Null
                break
            }
            catch {
                $status = $_.Exception.Data['StatusCode']
                if ($status -eq 400 -and $_.Exception.Message -match 'already exist') { break }   # al lid = ok
                # Nieuw account is soms nog niet gerepliceerd (eventual consistency).
                if ($status -eq 404 -and $attempt -lt 3) { $attempt++; Start-Sleep -Seconds (2 * $attempt); continue }
                throw
            }
        }
    }

    if ($OldClassCode -and $OldClassCode -ne $NewClassCode -and $PSCmdlet.ShouldProcess($format -f $OldClassCode, 'Lid verwijderen')) {
        $groupId = Get-GraphGroupId -Context $Context -Name ($format -f $OldClassCode)
        if (-not $groupId) { Write-Warning "Graph: klasgroep '$($format -f $OldClassCode)' bestaat niet; niets te verwijderen." }
        else {
            try { Invoke-GraphRequest -Context $Context -Method Delete -Path "/groups/$groupId/members/$UserId/`$ref" | Out-Null }
            catch { if ($_.Exception.Data['StatusCode'] -ne 404) { throw } }   # geen lid meer = ok
        }
    }
}
