function Set-StateStudent {
    <#
    .SYNOPSIS
        Voegt een leerling toe of werkt hem bij (upsert op internnummer). created_at blijft behouden.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Database,

        [Parameter(Mandatory, ValueFromPipeline)]
        [PSTypeName('Leerlingenbeheer.Student')]
        $Student,

        [ValidateSet('Active', 'Left')]
        [string]$Status = 'Active'
    )

    process {
        if (-not $PSCmdlet.ShouldProcess($Student.InternalNumber, "State: leerling opslaan ($Status)")) { return }

        # Nummer uit de leerlingenlijst (Import-SyncInput): bewaard naast ons eigen nummer.
        $listNumber = if ($Student.PSObject.Properties['ListNumber'] -and $Student.ListNumber) { "$($Student.ListNumber)" }
        $now = [datetime]::UtcNow.ToString('o')
        Invoke-StateQuery -Database $Database -Parameters @{
            id     = $Student.InternalNumber
            first  = $Student.FirstName
            last   = $Student.LastName
            class  = $Student.ClassCode
            group  = [string]$Student.GroupCode
            birth  = if ($Student.BirthDate) { ([datetime]$Student.BirthDate).ToString('yyyy-MM-dd') } else { $null }
            status = $Status
            now    = $now
            list   = $listNumber
        } -Query (@'
INSERT INTO students (internal_number, first_name, last_name, class_code, group_code, birth_date, status, created_at, updated_at)
VALUES (@id, @first, @last, @class, @group, @birth, @status, @now, @now)
ON CONFLICT (internal_number) DO UPDATE SET
    first_name = excluded.first_name, last_name = excluded.last_name, class_code = excluded.class_code,
    group_code = excluded.group_code, birth_date = excluded.birth_date, status = excluded.status,
    updated_at = excluded.updated_at;
'@ + $(if ($listNumber) { @'

DELETE FROM student_ids WHERE source = 'Lijst' AND (internal_number = @id OR external_id = @list);
INSERT INTO student_ids (source, external_id, internal_number, updated_at) VALUES ('Lijst', @list, @id, @now);
'@ })) | Out-Null
    }
}
