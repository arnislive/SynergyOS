@{
    Name        = 'Add Theme'
    Description  = 'Sets dark mode and the Synergy wallpaper as the default for new accounts, and sets the lock screen policy on fresh installs. The theme and lock screen image need a real user session, so Initialize-NewUser applies them: for the install user during the install, and for each new account at its first sign-in.'
    OnUpgrade   = 'Skip'
    Registry    = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization'; Name = 'LockScreenOverlaysDisabled'; Type = 'DWord'; Data = 1 }
        # disable-windows-spotlight sets RotatingLockScreenEnabled, because it also runs on
        # updates; this tweak runs on fresh installs only.

        # Dark mode and the Synergy wallpaper are user settings. Seed the default-user
        # hive so every account created after this install starts dark, with the same
        # wallpaper, before its first sign-in even loads Initialize-NewUser.
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'AppsUseLightTheme'; Type = 'DWord'; Data = 0 }
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'SystemUsesLightTheme'; Type = 'DWord'; Data = 0 }
        @{ Path = 'HKU\Synergy_DefaultUser\Control Panel\Desktop'; Name = 'WallPaper'; Type = 'ExpandString'; Data = '%windir%\SynergyModules\Wallpapers\synergy-wallpaper.jpg' }
        @{ Path = 'HKU\Synergy_DefaultUser\Control Panel\Desktop'; Name = 'WallpaperStyle'; Type = 'String'; Data = '10' }
        @{ Path = 'HKU\Synergy_DefaultUser\Control Panel\Desktop'; Name = 'TileWallpaper'; Type = 'String'; Data = '0' }
        @{ Path = 'HKU\Synergy_DefaultUser\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers'; Name = 'BackgroundType'; Type = 'DWord'; Data = 0 }
        # Windows has no runtime registry equivalent of the unattend.xml DefaultThemesOff
        # flag. ThemeFile is the persisted equivalent: the dark Synergy theme is applied
        # to each new account at sign-in.
        @{ Path = 'HKU\Synergy_DefaultUser\Software\Policies\Microsoft\Windows\Personalization'; Name = 'ThemeFile'; Type = 'ExpandString'; Data = '%windir%\Resources\Themes\synergy-v0.6.x-dark.theme' }
    )
    Script      = 'synergy-theme.ps1'
}
