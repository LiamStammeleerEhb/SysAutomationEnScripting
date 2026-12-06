function New-FakeProvider {
    <#
    .SYNOPSIS
        In-memory provider voor tests van de kern. State zit in $Context.Accounts (keyed op internnummer).
        -FailOn laat gekozen operaties falen om foutafhandeling te testen.
    #>
    [CmdletBinding()]
    param(
        [string]$Name = 'Fake',
        [string[]]$FailOn = @()
    )

    $context = @{
        Accounts = @{}
        FailOn   = $FailOn
        Calls    = [Collections.Generic.List[string]]::new()
    }

    New-AccountProvider -Name $Name -Context $context `
        -GetState {
            param($Context)
            $Context.Calls.Add('GetState')
            if ('GetState' -in $Context.FailOn) { throw 'GetState faalt (fake)' }
            $Context.Accounts.Values
        } `
        -NewAccount {
            param($Context, $Student, $Username, [securestring]$Password)
            $Context.Calls.Add("NewAccount:$($Student.InternalNumber)")
            if ('NewAccount' -in $Context.FailOn) { throw 'NewAccount faalt (fake)' }
            $Context.Accounts[$Student.InternalNumber] = [pscustomobject]@{
                InternalNumber = $Student.InternalNumber
                Username       = $Username
                ClassCode      = $Student.ClassCode
                Enabled        = $true
            }
        } `
        -DisableAccount {
            param($Context, $InternalNumber)
            $Context.Calls.Add("DisableAccount:$InternalNumber")
            if ('DisableAccount' -in $Context.FailOn) { throw 'DisableAccount faalt (fake)' }
            $Context.Accounts[$InternalNumber].Enabled = $false
        } `
        -MoveClass {
            param($Context, $InternalNumber, $ClassCode)
            $Context.Calls.Add("MoveClass:${InternalNumber}:$ClassCode")
            if ('MoveClass' -in $Context.FailOn) { throw 'MoveClass faalt (fake)' }
            $Context.Accounts[$InternalNumber].ClassCode = $ClassCode
        } `
        -EnsureClass {
            param($Context, $ClassCode)
            $Context.Calls.Add("EnsureClass:$ClassCode")
            if ('EnsureClass' -in $Context.FailOn) { throw 'EnsureClass faalt (fake)' }
        }
}
