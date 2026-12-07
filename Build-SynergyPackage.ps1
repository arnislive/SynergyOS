<#
.SYNOPSIS
    Builds the SynergyOS release package from the playbook source.
.DESCRIPTION
    Packs SynergyManager-Src/package/ into dist/SynergyOS-<version>.synergypkg.
    The version comes from package/synergy.json and must be a strict three-part
    SemVer matching app/Cargo.toml and app/Cargo.lock. The archive is a ZIP
    encrypted with AES-256 under the public package password, using the same
    format Synergy Manager reads. CREDITS.txt is included. The package carries
    the Synergy Optimizer icon and creates a desktop shortcut to
    optimizer.arnislive.com; it does not bundle a SynergySetup.exe or
    Synergy.exe binary.

    The build also checks the in-place upgrade and idempotency contract: the
    front door must recognise SynergyDesktop without a version stamp, 1.x must
    upgrade in place, and the power plan must inspect powercfg /list before it
    creates its fixed scheme.
#>
#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$PackagePath,
    [string]$OutputPath
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$source = if ($PackagePath) { $PackagePath } else { Join-Path $root 'SynergyManager-Src\package' }
$output = if ($OutputPath) { $OutputPath } else { Join-Path $root 'dist' }
$manifest = Join-Path $source 'synergy.json'
$credits = Join-Path $source 'CREDITS.txt'

if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
    throw "The playbook manifest is missing at '$manifest'."
}
if (-not (Test-Path -LiteralPath $credits -PathType Leaf)) {
    throw "The package CREDITS.txt is missing at '$credits'."
}

$declared = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json
$version = [string]$declared.version
if ($version -notmatch '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$') {
    throw "The playbook version '$version' is not a strict three-part SemVer (major.minor.patch)."
}

# The app's Cargo files must agree with the package manifest. A release that
# ships two versions is rejected before the archive is written.
$appRoot = Join-Path $root 'SynergyManager-Src\app'
$cargoToml = Join-Path $appRoot 'Cargo.toml'
$cargoLock = Join-Path $appRoot 'Cargo.lock'
if (Test-Path -LiteralPath $cargoToml -PathType Leaf) {
    $cargoTomlText = Get-Content -LiteralPath $cargoToml -Raw -Encoding UTF8
    $packageVersion = [regex]::Match($cargoTomlText, '(?m)^version\s*=\s*"([^"]+)"').Groups[1].Value
    if ($packageVersion -cne $version) {
        throw "app/Cargo.toml is version '$packageVersion'; package/synergy.json is '$version'."
    }
}
if (Test-Path -LiteralPath $cargoLock -PathType Leaf) {
    $cargoLockText = Get-Content -LiteralPath $cargoLock -Raw -Encoding UTF8
    $lockVersion = [regex]::Match($cargoLockText, '(?m)^name = "SynergyManager"\r?\nversion = "([^"]+)"').Groups[1].Value
    if ($lockVersion -cne $version) {
        throw "app/Cargo.lock's SynergyManager is version '$lockVersion'; package/synergy.json is '$version'."
    }
}

# updatableFrom is an explicit compatibility list. It must not name a version
# newer than the package being built, which would promise a downgrade path.
$targetVersion = [version]$version
foreach ($sourceVersion in @($declared.updatableFrom)) {
    if ([string]::IsNullOrWhiteSpace([string]$sourceVersion)) {
        continue
    }
    if ($sourceVersion -notmatch '^\d+\.\d+\.\d+$') {
        throw "updatableFrom contains '$sourceVersion', which is not a three-part version."
    }
    if ([version]$sourceVersion -gt $targetVersion) {
        throw "updatableFrom names '$sourceVersion', which is newer than the package version '$version'."
    }
}

# In-place upgrade and idempotency contract. These are static checks so a
# future edit cannot silently remove the 1.x path or the power-plan guard.
$installState = Join-Path $source 'Executables\SynergyModules\Scripts\Modules\Synergy.InstallState\Synergy.InstallState.psm1'
$power = Join-Path $source 'Executables\SynergyModules\Scripts\Modules\Synergy.Hardware\Domain\Power.ps1'
$installPlan = Join-Path $source 'Executables\SynergyModules\Scripts\Install\Install-Plan.ps1'
$requiredChecks = @(
    @{ Path = $installState; Pattern = 'SynergyDesktop'; What = 'SynergyDesktop existing-install detection' }
    @{ Path = $installState; Pattern = "installedMajor -eq '1'"; What = '1.x in-place upgrade source policy' }
    @{ Path = $power; Pattern = 'Get-SynergyPowerSchemeInventory'; What = 'powercfg /list inventory' }
    @{ Path = $power; Pattern = '\$synergyListed'; What = 'power-plan duplicate guard' }
    @{ Path = $installPlan; Pattern = 'set-power-settings'; What = 'power-plan step' }
)
foreach ($check in $requiredChecks) {
    if (-not (Test-Path -LiteralPath $check.Path -PathType Leaf)) {
        throw "The in-place upgrade check cannot find '$($check.Path)'."
    }
    if (-not (Select-String -LiteralPath $check.Path -Pattern $check.Pattern -Quiet)) {
        throw "The in-place upgrade check is missing $($check.What) in '$($check.Path)'."
    }
}

# The Optimizer is a website, not a bundled installer. Stop a stray setup binary
# from being packed by a source tree that still carries one. The only executables
# the package needs are the inbox tools below; anything else is a release mistake.
$allowedExecutables = @(
    'Executables\SynergyModules\Tools\multichoice.exe'
    'Executables\SynergyModules\Tools\SetTimerResolution.exe'
    'Executables\SynergyModules\Tools\StoreFixer.exe'
    'Executables\SynergyDesktop\3. General Configuration\Timer Resolution\! MeasureSleep.exe'
) | ForEach-Object { [IO.Path]::GetFullPath((Join-Path $source $_)) }
$unexpectedExecutables = @(Get-ChildItem -LiteralPath $source -Recurse -File -Filter '*.exe' -ErrorAction Stop |
        Where-Object { $_.FullName -notin $allowedExecutables })
if ($unexpectedExecutables.Count -gt 0) {
    throw "The package must not bundle a Synergy Optimizer setup binary or any other unexpected executable: $($unexpectedExecutables.FullName -join ', ')."
}

[void][IO.Directory]::CreateDirectory($output)
Import-Module (Join-Path $root 'SynergyManager-Src\tools\build\SynergyBuild\SynergyBuild.psd1') -Force

$package = New-SynergyPackage `
    -PackagePath $source `
    -OutputDirectory $output `
    -FileName "SynergyOS-$version" `
    -ReplaceExisting

$size = (Get-Item -LiteralPath $package).Length
$hash = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash
Write-Host "Version checks passed for $version (package, Cargo.toml, Cargo.lock, updatableFrom, in-place guards)." -ForegroundColor Green
Write-Host "Built $package ($size bytes)" -ForegroundColor Green
Write-Host "SHA-256: $hash"
Write-Host 'Archive password: synergyos'
