# Synergy.Themes domain: dark mode and the Synergy desktop wallpaper. Runs as the
# signed-in user, from first sign-in setup and from the per-user upgrade pass.
# Personalization belongs to HKCU, so the TrustedInstaller install seeds the
# default-user hive and these values are applied again in the user's own session.

function Set-SynergyPersonalization {
    <#
    .SYNOPSIS
        Forces the current user's Windows dark mode and the Synergy desktop wallpaper.
    .DESCRIPTION
        Writes the Personalize and Control Panel\Desktop values Windows reads for the
        user's theme, then asks the shell to redraw the desktop with the new wallpaper.
        Windows has no runtime registry equivalent of the unattend.xml DefaultThemesOff
        flag; the default-user hive carries the same dark defaults for new accounts.
    .PARAMETER WallpaperPath
        The wallpaper file; by default the Synergy wallpaper bundled with the package.
    #>
    param(
        [ValidateNotNullOrEmpty()]
        [string]$WallpaperPath = "$([Environment]::GetFolderPath('Windows'))\SynergyModules\Wallpapers\synergy-wallpaper.jpg"
    )

    if (-not (Test-Path -LiteralPath $WallpaperPath -PathType Leaf)) {
        throw "Synergy wallpaper ('$WallpaperPath') not found."
    }

    $personalizePath = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    if (-not (Test-Path -LiteralPath $personalizePath)) {
        $null = New-Item -Path $personalizePath -Force
    }
    Set-ItemProperty -Path $personalizePath -Name 'AppsUseLightTheme' -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $personalizePath -Name 'SystemUsesLightTheme' -Value 0 -Type DWord -Force

    $desktopPath = 'HKCU:\Control Panel\Desktop'
    if (-not (Test-Path -LiteralPath $desktopPath)) {
        $null = New-Item -Path $desktopPath -Force
    }
    Set-ItemProperty -Path $desktopPath -Name 'WallPaper' -Value $WallpaperPath -Type String -Force
    Set-ItemProperty -Path $desktopPath -Name 'WallpaperStyle' -Value '10' -Type String -Force
    Set-ItemProperty -Path $desktopPath -Name 'TileWallpaper' -Value '0' -Type String -Force

    # Windows 11 records the desktop background source separately from the legacy
    # Control Panel values. 0 means a plain picture, not Spotlight or a slideshow.
    $wallpapersKey = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers'
    if (-not (Test-Path -LiteralPath $wallpapersKey)) {
        $null = New-Item -Path $wallpapersKey -Force
    }
    Set-ItemProperty -Path $wallpapersKey -Name 'BackgroundType' -Value 0 -Type DWord -Force

    Initialize-SynergyNativeType
    if (-not [Synergy.Native.Wallpaper]::SystemParametersInfo(0x14, 0, $WallpaperPath, 0x03)) {
        throw 'Windows did not apply the Synergy desktop wallpaper.'
    }
}
