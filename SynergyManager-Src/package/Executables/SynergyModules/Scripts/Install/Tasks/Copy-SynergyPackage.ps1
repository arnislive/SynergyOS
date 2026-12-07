<#
.SYNOPSIS
    Copies SynergyModules, SynergyDesktop and the themes from the extracted package into %windir%.
.DESCRIPTION
    Invoke-SynergyPackageReplacement.ps1 runs it as TrustedInstaller on every install attempt.
#>
[CmdletBinding()]
param()

$trustBootstrap = [IO.Path]::GetFullPath([IO.Path]::Combine(
        $PSScriptRoot, '..', '..', 'Initialize-SynergyPowerShell.ps1'
    ))
if (-not [IO.File]::Exists($trustBootstrap)) {
    throw "The PowerShell trust bootstrap is missing at '$trustBootstrap'."
}
. $trustBootstrap

$ErrorActionPreference = 'Stop'

$windowsPath = [Environment]::GetFolderPath('Windows')
if ([string]::IsNullOrWhiteSpace($windowsPath) -or -not (Test-Path -LiteralPath $windowsPath -PathType Container)) {
    throw "Windows directory '$windowsPath' is not available."
}

$executablesRoot = [IO.Path]::GetFullPath([IO.Path]::Combine(
        $PSScriptRoot, '..', '..', '..', '..'
    ))

foreach ($folderName in @('SynergyModules', 'SynergyDesktop')) {
    $source = Join-Path -Path $executablesRoot -ChildPath $folderName
    if (-not (Test-Path -LiteralPath $source -PathType Container)) {
        throw "Required Synergy folder '$source' is missing."
    }
    if ($folderName -cne 'SynergyModules') {
        Copy-Item -LiteralPath $source -Destination $windowsPath -Force -Recurse -ErrorAction Stop
        continue
    }

    # The staged Logs folder holds only this run's capture and session logs, still
    # being written; copied over the machine's, it would replace the logs earlier
    # installs and this one keep there with partial copies.
    $destination = Join-Path -Path $windowsPath -ChildPath $folderName
    if (-not (Test-Path -LiteralPath $destination -PathType Container)) {
        New-Item -Path $destination -ItemType Directory -Force -ErrorAction Stop | Out-Null
    }
    foreach ($item in Get-ChildItem -LiteralPath $source -Force -ErrorAction Stop) {
        if ($item.Name -eq 'Logs') { continue }
        Copy-Item -LiteralPath $item.FullName -Destination $destination -Force -Recurse -ErrorAction Stop
    }
}

$themesSourceRoot = Join-Path -Path $executablesRoot -ChildPath 'Themes'
if (-not (Test-Path -LiteralPath $themesSourceRoot -PathType Container)) {
    throw "Required Themes folder '$themesSourceRoot' is missing."
}

$themesDestination = Join-Path -Path $windowsPath -ChildPath 'Resources\Themes'
if (-not (Test-Path -LiteralPath $themesDestination -PathType Container)) {
    New-Item -Path $themesDestination -ItemType Directory -Force | Out-Null
}

Get-ChildItem -LiteralPath $themesSourceRoot -Force -ErrorAction Stop |
    ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $themesDestination -Force -Recurse -ErrorAction Stop
    }

# The three SynergyOS theme files replace the two previous Synergy theme names.
foreach ($obsoleteTheme in @('Synergy Dark.theme', 'Synergy Light.theme')) {
    $obsoletePath = Join-Path -Path $themesDestination -ChildPath $obsoleteTheme
    if (Test-Path -LiteralPath $obsoletePath -PathType Leaf) {
        Remove-Item -LiteralPath $obsoletePath -Force -ErrorAction Stop
    }
}

# The themes point at the wallpapers in Windows' own wallpaper folder, so Settings
# lists them as recent backgrounds and keeps them if the Synergy folder moves.
$wallpapersSourceRoot = Join-Path -Path $executablesRoot -ChildPath 'SynergyModules\Wallpapers'
$wallpapersDestination = Join-Path -Path $windowsPath -ChildPath 'Web\Wallpaper\SynergyOS'
if (-not (Test-Path -LiteralPath $wallpapersDestination -PathType Container)) {
    New-Item -Path $wallpapersDestination -ItemType Directory -Force | Out-Null
}
foreach ($wallpaperName in @('wallpaper.jpg', 'dark.png', 'light.png')) {
    $wallpaperSource = Join-Path -Path $wallpapersSourceRoot -ChildPath $wallpaperName
    if (-not (Test-Path -LiteralPath $wallpaperSource -PathType Leaf)) {
        throw "Required Synergy wallpaper '$wallpaperSource' is missing."
    }
    Copy-Item -LiteralPath $wallpaperSource -Destination $wallpapersDestination -Force -ErrorAction Stop
}
