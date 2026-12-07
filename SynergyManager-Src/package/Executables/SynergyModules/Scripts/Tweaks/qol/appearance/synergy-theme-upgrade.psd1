@{
    Name        = 'Refresh Theme On Upgrade'
    Description  = 'Keeps dark mode and the default Synergy wallpaper as the defaults for new accounts when Synergy updates. These default-user values apply at the next sign-in, without needing the user''s session during the install.'
    OnUpgrade   = 'Only'
    Registry    = @(
        # Set dark mode and the default Synergy wallpaper as the defaults for new
        # accounts (default-user hive, loaded during install).
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'AppsUseLightTheme'; Type = 'DWord'; Data = 0 }
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'SystemUsesLightTheme'; Type = 'DWord'; Data = 0 }
        @{ Path = 'HKU\Synergy_DefaultUser\Control Panel\Desktop'; Name = 'WallPaper'; Type = 'ExpandString'; Data = '%windir%\Web\Wallpaper\SynergyOS\wallpaper.jpg' }
        @{ Path = 'HKU\Synergy_DefaultUser\Control Panel\Desktop'; Name = 'WallpaperStyle'; Type = 'String'; Data = '10' }
        @{ Path = 'HKU\Synergy_DefaultUser\Control Panel\Desktop'; Name = 'TileWallpaper'; Type = 'String'; Data = '0' }
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers'; Name = 'BackgroundType'; Type = 'DWord'; Data = 0 }
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers'; Name = 'BackgroundHistoryPath0'; Type = 'ExpandString'; Data = '%windir%\Web\Wallpaper\SynergyOS\wallpaper.jpg' }
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers'; Name = 'BackgroundHistoryPath1'; Type = 'ExpandString'; Data = '%windir%\Web\Wallpaper\SynergyOS\dark.png' }
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers'; Name = 'BackgroundHistoryPath2'; Type = 'ExpandString'; Data = '%windir%\Web\Wallpaper\SynergyOS\light.png' }
        @{ Path = 'HKU\Synergy_DefaultUser\Software\Policies\Microsoft\Windows\Personalization'; Name = 'ThemeFile'; Type = 'ExpandString'; Data = '%windir%\Resources\Themes\SynergyOS Default.theme' }
    )
}
