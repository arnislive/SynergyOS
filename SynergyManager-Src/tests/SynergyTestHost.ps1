# Shared test-host setup. Every test file for Synergy's own scripts dot-sources this at
# the top of its BeforeAll so tests run the way those scripts run on users' PCs: under
# Windows PowerShell 5.1, with module resolution pinned to the inbox module root, the
# Synergy module tree and the module root that provides Pester. This mirrors
# Scripts\Initialize-SynergyPowerShell.ps1 and keeps every test file free of
# host-specific setup.
#
# Usage inside a test file:
#     BeforeAll { . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1') }

if ($PSVersionTable.PSEdition -ne 'Desktop') {
    throw "Synergy script tests run under Windows PowerShell 5.1; this host is PowerShell $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))."
}

$script:SynergyTestRepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
$script:SynergyTestScriptsRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Scripts'
$script:SynergyTestModulesRoot = Join-Path $script:SynergyTestScriptsRoot 'Modules'
$script:SynergyTestToolsHost = (Get-Command -Name pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source

$inboxModuleRoot = [IO.Path]::GetFullPath([IO.Path]::Combine($PSHOME, 'Modules'))
$pesterRoot = Split-Path -Parent (Split-Path -Parent (Get-Module -Name Pester).Path)
$env:PSModulePath = @($inboxModuleRoot, $script:SynergyTestModulesRoot, $pesterRoot) -join [IO.Path]::PathSeparator

foreach ($moduleName in @(
        'Microsoft.PowerShell.Management'
        'Microsoft.PowerShell.Utility'
        'Microsoft.PowerShell.Security'
    )) {
    Import-Module -Name ([IO.Path]::Combine($inboxModuleRoot, $moduleName, "$moduleName.psd1")) -ErrorAction Stop
}
