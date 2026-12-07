@{
    RootModule        = 'SynergyBuild.psm1'
    ModuleVersion     = '2.0.0'
    GUID              = 'e1b1a9c2-42f3-4c1d-9a06-7c2f8b7f7a10'
    Author            = 'SynergyOS'
    Description       = 'Build tooling for the Synergy package (.synergypkg packaging, manifest checks and test-build staging).'
    PowerShellVersion = '7.0'
    FunctionsToExport = @(
        'Resolve-SevenZip'
        'Invoke-SevenZip'
        'Get-SynergyPackagePassword'
        'Get-SynergyPackageVersion'
        'Test-SynergyManifest'
        'ConvertTo-SynergyManifestJson'
        'Get-AvailableArchiveName'
        'Get-SynergyPackageFilePath'
        'Compare-SynergyPackageFilePath'
        'New-StagedSynergyManifest'
        'Set-OemVersionStamp'
        'New-SynergyPackage'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
