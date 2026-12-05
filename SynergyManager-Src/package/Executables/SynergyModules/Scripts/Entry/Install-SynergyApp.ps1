[CmdletBinding()]
param([switch]$Silent)

$ErrorActionPreference = 'Stop'

# The .cmd compatibility launcher passes only its first token through a process
# environment slot. Normalise it here and clear it before any elevated child is
# created, so no caller-supplied command text reaches an elevated process.
$launcherArgument = [Environment]::GetEnvironmentVariable(
    'SynergyLauncherArgument',
    [EnvironmentVariableTarget]::Process
)
[Environment]::SetEnvironmentVariable(
    'SynergyLauncherArgument',
    $null,
    [EnvironmentVariableTarget]::Process
)
if (-not [string]::IsNullOrEmpty($launcherArgument)) {
    if (-not $launcherArgument.Equals('/silent', [StringComparison]::OrdinalIgnoreCase) -and
        -not $launcherArgument.Equals('-silent', [StringComparison]::OrdinalIgnoreCase)) {
        [Console]::Error.WriteLine("Unsupported Synergy launcher argument '$launcherArgument'.")
        exit 2
    }
    $Silent = $true
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
$isAdministrator = $principal.IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
$identity.Dispose()

if (-not $isAdministrator) {
    [Console]::Error.WriteLine('Administrator privileges are required to install Synergy.')
    exit 1
}

$scriptsRoot = [IO.Path]::GetDirectoryName($PSScriptRoot)
$trustBootstrap = [IO.Path]::Combine($scriptsRoot, 'Initialize-SynergyPowerShell.ps1')
if (-not [IO.File]::Exists($trustBootstrap)) {
    throw "The PowerShell trust bootstrap is missing at '$trustBootstrap'."
}
. $trustBootstrap

$title = 'Install Synergy Optimizer'
$coreManifest = [IO.Path]::Combine($scriptsRoot, 'Modules', 'Synergy.Core', 'Synergy.Core.psd1')
Import-Module -Name $coreManifest -ErrorAction Stop
$packageHelper = [IO.Path]::Combine($scriptsRoot, 'Operations', 'SynergyApp-Package.ps1')
$explanation = 'Downloads the latest Synergy Optimizer Setup from optimizer.arnislive.com and installs it.'
if ([IO.File]::Exists($packageHelper)) {
    . $packageHelper
}
if (-not $Silent) {
    Set-SynergyLogConsoleStyle -Style Interactive
    Write-SynergyTitle -Text $title -Explanation $explanation
}

try {
    if (-not [IO.File]::Exists($packageHelper)) {
        throw "The protected Synergy Optimizer helper is missing at '$packageHelper'."
    }
    Install-SynergyAppPackage

    if (-not $Silent) {
        Write-SynergyCompletion -Title $title
        Wait-SynergyExit
    }
    exit 0
}
catch {
    Write-SynergyLog -Level Error -Message "Installing Synergy Optimizer failed: $($_.Exception.Message)" -ErrorRecord $_ -NoConsole:(-not $Silent)
    if (-not $Silent) {
        Write-SynergyNotApplied -Title $title -Reason $_.Exception.Message -DetailsPath (Get-SynergyInstallLogPath)
        Wait-SynergyExit
    }
    exit 1
}
