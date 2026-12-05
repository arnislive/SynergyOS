@{
    RootModule        = 'Synergy.Download.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '5d2f8a1c-7b3e-4c9a-9f61-2e8b4d0c7a15'
    Author            = 'SynergyOS'
    Description       = 'Size-limited HTTPS downloads, protected staging, contained native execution, GitHub release resolution and trusted WinGet resolution.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'New-SynergyProtectedStagingDirectory'
        'Test-SynergyProtectedStagingAcl'
        'Invoke-SynergyLimitedHttpGet'
        'Invoke-SynergyPinnedDownload'
        'Test-SynergyProtectedExecutionAcl'
        'Resolve-SynergyProtectedExecutionPath'
        'Invoke-SynergyContainedProcess'
        'Test-SynergyContainedProcessContainmentUnconfirmed'
        'Invoke-SynergyGitHubApiJson'
        'Get-SynergyLatestGitHubReleaseAsset'
        'Get-SynergyTrustedWingetPath'
        'Assert-SynergyTrustedWingetSource'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
