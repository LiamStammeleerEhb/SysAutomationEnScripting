@{
    RootModule           = 'Leerlingenbeheer.psm1'
    ModuleVersion        = '1.1.0'
    GUID                 = '5d0c8f3e-2b7a-4c61-9a3e-7f1d2c4b8e90'
    Author               = 'Liam Stammeleer'
    Description          = 'Leerlingaccounts synchroniseren naar AD, Smartschool en M365 via plan/apply.'
    PowerShellVersion    = '7.2'
    CompatiblePSEditions = @('Core')
    RequiredModules      = @('PSSQLite', 'ImportExcel')
    FunctionsToExport    = @(
        'Import-SchoolConfig'
        'New-Student'
        'Import-StudentList'
        'New-AccountProvider'
        'Invoke-ProviderOperation'
        'Initialize-AccountProvider'
        'New-SyncPlan'
        'New-StudentPlan'
        'New-ClassChoicePlan'
        'Invoke-SyncPlan'
        'Get-SyncReport'
        'Import-RepeaterList'
        'Export-StateSnapshot'
        'Import-ClassChoiceList'
        'Get-PromotedStudent'
        'Invoke-JaarOvergang'
        'Undo-Promotion'
        'Get-SchoolYear'
        'Get-NextEffectiveDate'
        'Import-SyncInput'
        'Get-StatePromotion'
        'Get-PendingPromotion'
        'Get-StudentOverview'
        'Get-StudentHistory'
        'Initialize-StateDatabase'
        'Get-StateStudent'
        'Get-StateAccount'
        'Get-StateRun'
        'Get-StateFingerprint'
        'New-SmartschoolProvider'
        'New-ADProvider'
        'New-GraphProvider'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
}
