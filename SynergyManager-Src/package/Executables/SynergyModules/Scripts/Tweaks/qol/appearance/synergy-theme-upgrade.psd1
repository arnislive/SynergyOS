@{
    Name        = 'Refresh Theme On Upgrade'
    Description  = 'Keeps the Synergy theme as the default for new accounts when Synergy updates. The ThemeFile policy applies it at the next sign-in, without needing the user''s session during the install.'
    OnUpgrade   = 'Only'
    Registry    = @(
        # Set the Synergy theme as the default for new accounts (default-user hive, loaded
        # during install).
        @{ Path = 'HKU\Synergy_DefaultUser\Software\Policies\Microsoft\Windows\Personalization'; Name = 'ThemeFile'; Type = 'ExpandString'; Data = '%windir%\Resources\Themes\synergy-v0.6.x-dark.theme' }
    )
}
