BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:HelperPath = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Operations\SynergyApp-Package.ps1'
    $script:LauncherPath = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Entry\Install-SynergyApp.ps1'
    $script:IconPath = Join-Path $script:RepoRoot 'package\Executables\SynergyModules\synergy.ico'
    . $script:HelperPath

    function Get-IconFrameSize {
        param([Parameter(Mandatory = $true)][string]$Path)

        $bytes = [IO.File]::ReadAllBytes($Path)
        $count = [BitConverter]::ToUInt16($bytes, 4)
        for ($index = 0; $index -lt $count; $index++) {
            $offset = 6 + (16 * $index)
            $width = [int]$bytes[$offset]
            $height = [int]$bytes[$offset + 1]
            if ($width -eq 0) { $width = 256 }
            if ($height -eq 0) { $height = 256 }
            [pscustomobject]@{ Width = $width; Height = $height }
        }
    }
}

Describe 'Synergy Optimizer desktop shortcut' {
    It 'does not download or run a setup binary' {
        $text = Get-Content -LiteralPath $script:HelperPath -Raw
        $text | Should -Not -Match 'Invoke-WebRequest'
        $text | Should -Not -Match 'SecurityProtocol'
        $text | Should -Not -Match 'Tls12'
        $text | Should -Not -Match ([regex]::Escape("'/VERYSILENT'"))
        $text | Should -Not -Match ([regex]::Escape("'Synergy Setup.exe'"))
        $text | Should -Not -Match 'Get-SynergyOptimizerInstallerArguments'
    }

    It 'ships no Synergy.exe or SynergySetup.exe in the package' {
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'package\Executables\Synergy\Synergy.exe') -PathType Leaf |
            Should -BeFalse
        @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'package') -Recurse -File -Filter '*.exe' |
                Where-Object BaseName -Match '^Synergy(?:\s*Setup)?$') | Should -HaveCount 0
    }

    It 'writes the public-desktop Internet shortcut with the packaged icon' {
        $desktop = Join-Path $TestDrive 'desktop'
        $null = New-Item -Path $desktop -ItemType Directory -Force
        $legacy = Join-Path $desktop 'Install Synergy.url'
        [IO.File]::WriteAllText($legacy, 'legacy')
        $icon = Join-Path $TestDrive 'synergy.ico'
        Copy-Item -LiteralPath $script:IconPath -Destination $icon

        $shortcut = New-SynergyOptimizerShortcut -DesktopPath $desktop -IconPath $icon

        $shortcut | Should -BeExactly (Join-Path $desktop 'Synergy Optimizer.url')
        Test-Path -LiteralPath $shortcut -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath $legacy -PathType Leaf | Should -BeFalse
        $content = Get-Content -LiteralPath $shortcut
        $content | Should -Contain '[InternetShortcut]'
        $content | Should -Contain 'URL=https://optimizer.arnislive.com'
        $content | Should -Contain "IconFile=$icon"
        $content | Should -Contain 'IconIndex=0'
    }

    It 'copies the icon under the Windows directory and refreshes the icon cache' {
        $text = Get-Content -LiteralPath $script:HelperPath -Raw
        $text | Should -Match 'SynergyOS'
        $text | Should -Match 'synergy\.ico'
        $text | Should -Match 'ie4uinit\.exe'
        $text | Should -Match "'-show'"
        $text | Should -Match 'CommonDesktopDirectory'
        $text | Should -Match 'Synergy Optimizer\.url'
    }

    It 'is launched by the standalone installer' {
        Test-Path -LiteralPath $script:LauncherPath -PathType Leaf | Should -BeTrue
        $text = Get-Content -LiteralPath $script:LauncherPath -Raw
        $text | Should -Match 'SynergyApp-Package\.ps1'
        $text | Should -Not -Match 'Toolbox'
        $text | Should -Match 'Add Synergy Optimizer'
        $text | Should -Not -Match 'Downloads the latest'
    }
}

Describe 'Synergy Optimizer icon' {
    It 'is a multi-resolution Windows icon with every required frame' {
        Test-Path -LiteralPath $script:IconPath -PathType Leaf | Should -BeTrue
        $sizes = @(Get-IconFrameSize -Path $script:IconPath)
        foreach ($required in 16, 24, 32, 48, 64, 256) {
            @($sizes | Where-Object { $_.Width -eq $required -and $_.Height -eq $required }) |
                Should -HaveCount 1
        }
    }
}

Describe 'Build-SynergyPackage.ps1' {
    It 'rejects a stray Synergy Setup binary before packing' {
        $buildScript = Join-Path (Split-Path -Parent $script:RepoRoot) 'Build-SynergyPackage.ps1'
        Test-Path -LiteralPath $buildScript -PathType Leaf | Should -BeTrue
        $text = Get-Content -LiteralPath $buildScript -Raw
        $text | Should -Match "Filter '\*\.exe'"
        $text | Should -Match 'must not bundle a Synergy Optimizer setup binary'
    }
}
