# Synergy Optimizer desktop integration: copies the packaged Synergy icon into the
# Windows directory and creates a public-desktop Internet shortcut to the Optimizer
# web app. The package no longer downloads or runs a Synergy Setup binary.
#
# The software phase runs as TrustedInstaller and dot-sources this file. The
# standalone launcher, Install-SynergyApp.ps1, does the same.

$script:SynergyOptimizerUrl = 'https://optimizer.arnislive.com'
$script:SynergyOptimizerShortcutName = 'Synergy Optimizer.url'

function New-SynergyOptimizerShortcut {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$DesktopPath,
        [Parameter(Mandatory = $true)][string]$IconPath
    )

    if (-not [IO.Directory]::Exists($DesktopPath)) {
        throw "The public desktop folder '$DesktopPath' is missing."
    }
    if (-not [IO.File]::Exists($IconPath)) {
        throw "The Synergy Optimizer icon '$IconPath' is missing."
    }

    $shortcut = [IO.Path]::Combine($DesktopPath, $script:SynergyOptimizerShortcutName)
    $content = @(
        '[InternetShortcut]'
        "URL=$($script:SynergyOptimizerUrl)"
        "IconFile=$IconPath"
        'IconIndex=0'
    )
    [IO.File]::WriteAllLines($shortcut, $content, [Text.Encoding]::ASCII)

    # Earlier builds left a download shortcut behind when the setup could not run.
    $legacyShortcut = [IO.Path]::Combine($DesktopPath, 'Install Synergy.url')
    if ([IO.File]::Exists($legacyShortcut)) {
        Remove-Item -LiteralPath $legacyShortcut -Force -ErrorAction SilentlyContinue
    }

    return $shortcut
}

function Install-SynergyAppPackage {
    [CmdletBinding()]
    param()

    $windir = [Environment]::GetFolderPath('Windows')
    if ([string]::IsNullOrWhiteSpace($windir) -or -not [IO.Directory]::Exists($windir)) {
        throw 'Windows did not provide the Windows directory.'
    }

    $sourceIcon = [IO.Path]::GetFullPath([IO.Path]::Combine($PSScriptRoot, '..', '..', 'synergy.ico'))
    if (-not [IO.File]::Exists($sourceIcon)) {
        throw "The packaged Synergy Optimizer icon '$sourceIcon' is missing."
    }

    $iconDirectory = [IO.Path]::Combine($windir, 'SynergyOS')
    if (-not [IO.Directory]::Exists($iconDirectory)) {
        $null = [IO.Directory]::CreateDirectory($iconDirectory)
    }
    $installedIcon = [IO.Path]::Combine($iconDirectory, 'synergy.ico')
    Copy-Item -LiteralPath $sourceIcon -Destination $installedIcon -Force

    $publicRoot = [Environment]::GetEnvironmentVariable('PUBLIC')
    $desktopPath = if (-not [string]::IsNullOrWhiteSpace($publicRoot)) {
        [IO.Path]::Combine($publicRoot, 'Desktop')
    }
    else {
        [Environment]::GetFolderPath('CommonDesktopDirectory')
    }
    $shortcut = New-SynergyOptimizerShortcut -DesktopPath $desktopPath -IconPath $installedIcon

    $iconRefresh = [IO.Path]::Combine($windir, 'System32', 'ie4uinit.exe')
    if ([IO.File]::Exists($iconRefresh)) {
        try {
            Start-Process -FilePath $iconRefresh -ArgumentList '-show' -Wait -WindowStyle Hidden -ErrorAction Stop
        }
        catch {
            Write-SynergyLog -Level Warning -Message "Could not refresh the icon cache: $($_.Exception.Message)"
        }
    }

    Write-SynergyLog -Message "Created the Synergy Optimizer shortcut at '$shortcut' with icon '$installedIcon'."
    return $true
}
