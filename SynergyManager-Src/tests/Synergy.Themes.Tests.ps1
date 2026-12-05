BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $modulesRoot = Join-Path -Path $PSScriptRoot -ChildPath '..\package\Executables\SynergyModules\Scripts\Modules'
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Themes\Synergy.Themes.psd1') -Force
    $script:PackageRoot = Join-Path -Path $PSScriptRoot -ChildPath '..\package'
    $script:WallpapersRoot = Join-Path -Path $script:PackageRoot -ChildPath 'Executables\SynergyModules\Wallpapers'
    $script:ThemesRoot = Join-Path -Path $script:PackageRoot -ChildPath 'Executables\Themes'
}

Describe 'Set-SynergyThemeMru' {
    BeforeAll {
        $script:themeMruNames = @(
            'synergy-v0.6.x-dark.theme'
            'dark.theme'
        )
    }

    BeforeEach {
        # No ParameterFilter, so nothing reaches HKCU or stops a real process.
        Mock Set-ItemProperty -ModuleName Synergy.Themes
        Mock Stop-ThemeProcesses -ModuleName Synergy.Themes
    }

    It 'writes the ThemeMRU list to the CurrentVersion\Themes key' {
        $expected = -join @($script:themeMruNames | ForEach-Object { "$env:SystemRoot\resources\Themes\$_;" })

        Set-SynergyThemeMru

        Should -Invoke Set-ItemProperty -ModuleName Synergy.Themes -Times 1 -Exactly -ParameterFilter {
            $Path -ceq 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes' -and
            $Name -ceq 'ThemeMRU' -and
            $Value -ceq $expected -and
            $Type -eq 'String'
        }
        Should -Invoke Stop-ThemeProcesses -ModuleName Synergy.Themes -Times 1 -Exactly
    }

    It 'lists only Synergy themes that the Synergy package installs' {
        # Copy-SynergyPackage.ps1 copies these to Resources\Themes; the other entries are inbox themes.
        foreach ($name in @($script:themeMruNames -like 'synergy-*')) {
            Join-Path -Path $script:ThemesRoot -ChildPath $name | Should -Exist
        }
    }
}

Describe 'Set-SynergyTheme' {
    # Applying a theme goes through a native COM call that cannot be mocked and would change
    # this machine, so only the input guard is tested.
    It 'refuses <File> before applying anything' -TestCases @(
        @{ File = 'notatheme.txt'; Create = $true }
        @{ File = 'missing.theme'; Create = $false }
    ) {
        $path = Join-Path -Path $TestDrive -ChildPath $File
        if ($Create) { Set-Content -LiteralPath $path -Value 'x' -NoNewline }

        { Set-SynergyTheme -Path $path } | Should -Throw -ExpectedMessage '*not a valid path to a theme file*'
    }
}

Describe 'Synergy wallpaper and dark defaults' {
    It 'ships exactly one desktop wallpaper, the Synergy dark artwork' {
        $desktopWallpapers = @(Get-ChildItem -LiteralPath $script:WallpapersRoot -File |
                Where-Object { $_.Extension -in @('.jpg', '.jpeg', '.png') -and $_.Name -notlike 'lockscreen_*' })
        @($desktopWallpapers.Name) | Should -Be @('synergy-wallpaper.jpg')
        Join-Path -Path $script:WallpapersRoot -ChildPath 'synergy-wallpaper.jpg' | Should -Exist
    }

    It 'ships only the dark Synergy theme and points it at the wallpaper' {
        $themes = @(Get-ChildItem -LiteralPath $script:ThemesRoot -File -Filter '*.theme')
        @($themes.Name) | Should -Be @('synergy-v0.6.x-dark.theme')

        $themeText = Get-Content -LiteralPath (Join-Path $script:ThemesRoot 'synergy-v0.6.x-dark.theme') -Raw
        $themeText | Should -Match ([regex]::Escape('Wallpaper=%windir%\SynergyModules\Wallpapers\synergy-wallpaper.jpg'))
        $themeText | Should -Match 'SystemMode=Dark'
        $themeText | Should -Match 'AppMode=Dark'
    }

    It 'applies dark mode and the wallpaper in the user setup' {
        $initializeText = Get-Content -LiteralPath (Join-Path $script:PackageRoot `
                'Executables\SynergyModules\Scripts\Entry\Initialize-NewUser.ps1') -Raw
        $initializeText | Should -Match 'Set-SynergyPersonalization'
        $initializeText | Should -Not -Match 'synergy-v0\.6\.x-dark\.png'
    }

    It 'seeds dark mode and the wallpaper into the default-user hive for new accounts' {
        $tweakRoot = Join-Path $script:PackageRoot 'Executables\SynergyModules\Scripts\Tweaks\qol\appearance'
        foreach ($tweak in @('synergy-theme.psd1', 'synergy-theme-upgrade.psd1')) {
            $definition = Import-PowerShellDataFile -LiteralPath (Join-Path $tweakRoot $tweak)
            $entries = @($definition.Registry)
            @($entries | Where-Object Name -eq 'AppsUseLightTheme').Data | Should -Be @(0)
            @($entries | Where-Object Name -eq 'SystemUsesLightTheme').Data | Should -Be @(0)
            @($entries | Where-Object Name -eq 'WallPaper').Data |
                Should -Be @('%windir%\SynergyModules\Wallpapers\synergy-wallpaper.jpg')
            @($entries | Where-Object Name -eq 'ThemeFile').Data |
                Should -Be @('%windir%\Resources\Themes\synergy-v0.6.x-dark.theme')
        }
    }
}

Describe 'Set-SynergyPersonalization' {
    It 'throws when the wallpaper does not exist' {
        $missing = Join-Path -Path $TestDrive -ChildPath 'no-such-wallpaper.jpg'

        { Set-SynergyPersonalization -WallpaperPath $missing } | Should -Throw -ExpectedMessage '*not found*'
    }
}

Describe 'Set-SynergyLockscreenImage' {
    # Success calls the WinRT LockScreen API, which changes this user's lock screen.
    It 'throws when the source image path does not exist' {
        $missing = Join-Path -Path $TestDrive -ChildPath 'no-such-image.png'

        { Set-SynergyLockscreenImage -Path $missing } | Should -Throw -ExpectedMessage '*not found*'
    }
}
