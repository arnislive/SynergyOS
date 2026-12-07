# Synergy.Themes domain: the default Synergy desktop. Runs as the signed-in user,
# from first sign-in setup and from the per-user upgrade pass. Personalization
# belongs to HKCU, so the TrustedInstaller install seeds the default-user hive and
# these values are applied again in the user's own session.

function Set-SynergyPersonalization {
    <#
    .SYNOPSIS
        Applies dark mode, the default Synergy wallpaper and the pre-installed
        SynergyOS themes for the current user.
    .DESCRIPTION
        Writes the Personalize and Control Panel\Desktop values Windows reads for the
        user's theme, registers all three Synergy wallpapers as recent backgrounds,
        then asks the shell to redraw the desktop with wallpaper.jpg. The three
        SynergyOS theme presets in Settings > Personalization switch the mode and
        wallpaper together; this function establishes the default that setup applies.
    .PARAMETER WallpaperPath
        The wallpaper file; by default the default Synergy wallpaper, wallpaper.jpg.
    #>
    param(
        [ValidateNotNullOrEmpty()]
        [string]$WallpaperPath
    )

    $windowsPath = [Environment]::GetFolderPath('Windows')
    $wallpaperFolder = Join-Path -Path $windowsPath -ChildPath 'Web\Wallpaper\SynergyOS'
    if (-not $PSBoundParameters.ContainsKey('WallpaperPath')) {
        $WallpaperPath = Join-Path -Path $wallpaperFolder -ChildPath 'wallpaper.jpg'
    }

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
    # The history lists the default wallpaper first, then the wallpapers paired with
    # the SynergyOS Dark and Light themes, so all three appear when the user browses
    # recent backgrounds in Settings > Personalization > Background.
    $wallpapersKey = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers'
    if (-not (Test-Path -LiteralPath $wallpapersKey)) {
        $null = New-Item -Path $wallpapersKey -Force
    }
    Set-ItemProperty -Path $wallpapersKey -Name 'BackgroundType' -Value 0 -Type DWord -Force
    foreach ($entry in @(
            @{ Name = 'BackgroundHistoryPath0'; File = 'wallpaper.jpg' },
            @{ Name = 'BackgroundHistoryPath1'; File = 'dark.png' },
            @{ Name = 'BackgroundHistoryPath2'; File = 'light.png' }
        )) {
        $historyPath = Join-Path -Path $wallpaperFolder -ChildPath $entry.File
        Set-ItemProperty -Path $wallpapersKey -Name $entry.Name -Value $historyPath -Type ExpandString -Force
    }

    Initialize-SynergyNativeType
    if (-not [Synergy.Native.Wallpaper]::SystemParametersInfo(0x14, 0, $WallpaperPath, 0x03)) {
        throw 'Windows did not apply the Synergy desktop wallpaper.'
    }
}
