@{
    RootModule        = 'Synergy.Tweaks.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '2b60d6d6-e806-4cf0-95ad-3f133cef973e'
    Author            = 'SynergyOS'
    Description       = 'Synergy tweak engine: loads declarative tweak .psd1 data files, evaluates applicability gates and applies scoped registry, machine, exact-user, and post-user-registry refresh actions.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-SynergyTweakManifest'
        'Test-SynergyTweakManifest'
        'Test-SynergyTweakApplicable'
        'Get-SynergyToggleRegistryOwnership'
        'Get-SynergyTweakCategoryPostUserRegistryRefresh'
        'Invoke-SynergyTweak'
        'Invoke-SynergyTweakCategory'
        'Test-SynergyTweakSchema'
        'Test-SynergyTweak'
        'Test-SynergyTweakCategory'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
