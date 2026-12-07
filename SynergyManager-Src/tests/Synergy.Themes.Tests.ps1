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
            'SynergyOS Default.theme'
            'SynergyOS Dark.theme'
            'SynergyOS Light.theme'
            'dark.theme'
            'light.theme'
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
        foreach ($name in @($script:themeMruNames -like 'Synergy*')) {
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

Describe 'Synergy wallpapers and themes' {
    It 'ships the default, dark and light desktop wallpapers' {
        $desktopWallpapers = @(Get-ChildItem -LiteralPath $script:WallpapersRoot -File |
                Where-Object { $_.Extension -in @('.jpg', '.jpeg', '.png') -and $_.Name -notlike 'lockscreen_*' })
        @($desktopWallpapers.Name | Sort-Object) | Should -Be @('dark.png', 'light.png', 'wallpaper.jpg')
        foreach ($name in @('wallpaper.jpg', 'dark.png', 'light.png')) {
            Join-Path -Path $script:WallpapersRoot -ChildPath $name | Should -Exist
        }
    }

    It 'ships all three SynergyOS themes, each pointed at its wallpaper' {
        $themes = @(Get-ChildItem -LiteralPath $script:ThemesRoot -File -Filter '*.theme')
        @($themes.Name | Sort-Object) | Should -Be @(
            'SynergyOS Dark.theme',
            'SynergyOS Default.theme',
            'SynergyOS Light.theme'
        )

        $default = Get-Content -LiteralPath (Join-Path $script:ThemesRoot 'SynergyOS Default.theme') -Raw
        $default | Should -Match ([regex]::Escape('Wallpaper=%windir%\Web\Wallpaper\SynergyOS\wallpaper.jpg'))
        $default | Should -Match 'SystemMode=Dark'
        $default | Should -Match 'AppMode=Dark'

        $dark = Get-Content -LiteralPath (Join-Path $script:ThemesRoot 'SynergyOS Dark.theme') -Raw
        $dark | Should -Match ([regex]::Escape('Wallpaper=%windir%\Web\Wallpaper\SynergyOS\dark.png'))
        $dark | Should -Match 'SystemMode=Dark'
        $dark | Should -Match 'AppMode=Dark'

        $light = Get-Content -LiteralPath (Join-Path $script:ThemesRoot 'SynergyOS Light.theme') -Raw
        $light | Should -Match ([regex]::Escape('Wallpaper=%windir%\Web\Wallpaper\SynergyOS\light.png'))
        $light | Should -Match 'SystemMode=Light'
        $light | Should -Match 'AppMode=Light'
    }

    It 'applies the default theme and wallpaper in the user setup without asking' {
        $initializeText = Get-Content -LiteralPath (Join-Path $script:PackageRoot `
                'Executables\SynergyModules\Scripts\Entry\Initialize-NewUser.ps1') -Raw
        $initializeText | Should -Match ([regex]::Escape('SynergyOS Default.theme'))
        $initializeText | Should -Match 'Set-SynergyTheme -Path'
        $initializeText | Should -Match 'Set-SynergyPersonalization'
        $initializeText | Should -Not -Match 'Set-SynergyPersonalization -Theme'
        $initializeText | Should -Not -Match 'Test-SynergyOption -Name ''theme-'
        $initializeText | Should -Not -Match 'Synergy \$synergyTheme\.theme'
    }

    It 'seeds dark mode, the default wallpaper and all three history entries into the default-user hive' {
        $tweakRoot = Join-Path $script:PackageRoot 'Executables\SynergyModules\Scripts\Tweaks\qol\appearance'
        foreach ($tweak in @('synergy-theme.psd1', 'synergy-theme-upgrade.psd1')) {
            $definition = Import-PowerShellDataFile -LiteralPath (Join-Path $tweakRoot $tweak)
            $entries = @($definition.Registry)
            @($entries | Where-Object Name -eq 'AppsUseLightTheme').Data | Should -Be @(0)
            @($entries | Where-Object Name -eq 'SystemUsesLightTheme').Data | Should -Be @(0)
            @($entries | Where-Object Name -eq 'WallPaper').Data |
                Should -Be @('%windir%\Web\Wallpaper\SynergyOS\wallpaper.jpg')
            @($entries | Where-Object Name -eq 'BackgroundHistoryPath0').Data |
                Should -Be @('%windir%\Web\Wallpaper\SynergyOS\wallpaper.jpg')
            @($entries | Where-Object Name -eq 'BackgroundHistoryPath1').Data |
                Should -Be @('%windir%\Web\Wallpaper\SynergyOS\dark.png')
            @($entries | Where-Object Name -eq 'BackgroundHistoryPath2').Data |
                Should -Be @('%windir%\Web\Wallpaper\SynergyOS\light.png')
            @($entries | Where-Object Name -eq 'ThemeFile').Data |
                Should -Be @('%windir%\Resources\Themes\SynergyOS Default.theme')
        }
    }
}

Describe 'Set-SynergyPersonalization' {
    It 'throws when the wallpaper does not exist' {
        $missing = Join-Path -Path $TestDrive -ChildPath 'no-such-wallpaper.png'

        { Set-SynergyPersonalization -WallpaperPath $missing } | Should -Throw -ExpectedMessage '*not found*'
    }

    It 'writes dark mode, the default wallpaper and all three recent backgrounds' {
        $text = Get-Content -LiteralPath (Join-Path $script:PackageRoot `
                'Executables\SynergyModules\Scripts\Modules\Synergy.Themes\Domain\Personalization.ps1') -Raw
        $text | Should -Match 'wallpaper\.jpg'
        $text | Should -Match 'BackgroundHistoryPath0'
        $text | Should -Match 'BackgroundHistoryPath1'
        $text | Should -Match 'BackgroundHistoryPath2'
        $text | Should -Match 'AppsUseLightTheme'
        $text | Should -Match 'SystemUsesLightTheme'
        $text | Should -Match 'Web\\Wallpaper\\SynergyOS'
        $text | Should -Not -Match 'theme-light'
    }
}

Describe 'Set-SynergyLockscreenImage' {
    # Success calls the WinRT LockScreen API, which changes this user's lock screen.
    It 'throws when the source image path does not exist' {
        $missing = Join-Path -Path $TestDrive -ChildPath 'no-such-image.png'

        { Set-SynergyLockscreenImage -Path $missing } | Should -Throw -ExpectedMessage '*not found*'
    }
}
