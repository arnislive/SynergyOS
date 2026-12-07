@{
    RootModule        = 'Synergy.Security.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '3e7a9c14-5b2d-4f86-a1c7-8d0e6b4f2a93'
    Author            = 'SynergyOS'
    Description       = 'Synergy security configuration: Windows Defender package state and its core service, documented Virtualization-Based Security and memory-integrity configuration, and the Windows TEMP permission repair.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-SynergyDefenderState'
        'Set-SynergyDefenderState'
        'Read-SynergyDefenderStateChoice'
        'Set-SynergyDefenderCoreService'
        'Test-SynergyDefenderCoreServiceRemoved'
        'Test-SynergyDefenderPackagePermanent'
        'Get-SynergyDefenderPermanentMessage'
        'Get-SynergyDefenderCoreServiceSnapshot'
        'Restore-SynergyDefenderCoreServiceSnapshot'
        'Get-SynergyVbsConfiguration'
        'Set-SynergyVbsConfiguration'
        'Test-SynergyVbsChange'
        'Repair-SynergyWindowsTempPermissions'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
