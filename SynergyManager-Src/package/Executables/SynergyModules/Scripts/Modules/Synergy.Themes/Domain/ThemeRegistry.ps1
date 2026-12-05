# Synergy.Themes domain: the recent-themes list. Runs as the signed-in user, from the
# per-user setup at first sign-in.

function Set-SynergyThemeMru {
    <#
    .SYNOPSIS
        Sets the user's recently used themes to the Synergy dark theme and the inbox
        Windows dark theme.
    .DESCRIPTION
        Writes ThemeMRU, the semicolon-separated list of theme files that Settings
        offers under Personalization > Themes.
    #>
    Stop-ThemeProcesses
    Set-ItemProperty -Path "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes" -Name "ThemeMRU" -Value "$((@(
        "synergy-v0.6.x-dark.theme",
        "dark.theme"
    ) | ForEach-Object { "$env:SystemRoot\resources\Themes\$_" }) -join ';');" -Type String -Force
}
