BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:AppPath = Join-Path $script:RepoRoot 'package\Executables\Synergy\Synergy.exe'
    $script:HelperPath = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Operations\SynergyApp-Package.ps1'
    $script:LauncherPath = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Entry\Install-SynergyApp.ps1'
    . $script:HelperPath
}

Describe 'Synergy Optimizer downloader' {
    It 'ships no Synergy.exe in the package Executables folder' {
        Test-Path -LiteralPath $script:AppPath -PathType Leaf | Should -BeFalse
    }

    It 'tries the optimizer.arnislive.com direct paths first with TLS 1.2' {
        $text = Get-Content -LiteralPath $script:HelperPath -Raw
        $text | Should -Match ([regex]::Escape('https://optimizer.arnislive.com/Synergy%20Setup.exe'))
        $text | Should -Match ([regex]::Escape('https://optimizer.arnislive.com/SynergySetup.exe'))
        $text | Should -Match ([regex]::Escape('SecurityProtocol'))
        $text | Should -Match ([regex]::Escape('Tls12'))
    }

    It 'parses the site for another .exe when the direct paths miss' {
        $text = Get-Content -LiteralPath $script:HelperPath -Raw
        $text | Should -Match 'Invoke-WebRequest'
        $text | Should -Match ([regex]::Escape('$script:SynergyOptimizerPage'))
        $text | Should -Match 'href'
        $text | Should -Match ([regex]::Escape('[Uri]::new'))
        $text | Should -Match '\.exe'
    }

    It 'downloads to the fixed temporary path and removes the setup afterwards' {
        $text = Get-Content -LiteralPath $script:HelperPath -Raw
        $text | Should -Match ([regex]::Escape("'Synergy Setup.exe'"))
        $text | Should -Match 'Remove-Item'
        $text | Should -Match 'finally'
    }

    It 'detects Inno Setup and NSIS silent switches, defaulting to /S' {
        $text = Get-Content -LiteralPath $script:HelperPath -Raw
        $text | Should -Match ([regex]::Escape("'/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-'"))
        $text | Should -Match 'Nullsoft Install System'
        $text | Should -Match ([regex]::Escape("return @('/S')"))
    }

    It 'creates a desktop Internet shortcut when the download cannot run' {
        $text = Get-Content -LiteralPath $script:HelperPath -Raw
        $text | Should -Match ([regex]::Escape("'Install Synergy.url'"))
        $text | Should -Match ([regex]::Escape('URL=https://optimizer.arnislive.com/'))
        $text | Should -Match 'CommonDesktopDirectory'
        $text | Should -Match 'Could not be downloaded'
    }

    It 'has no GitHub fallback for a Synergy executable' {
        $text = Get-Content -LiteralPath $script:HelperPath -Raw
        $text | Should -Not -Match 'github\.com/arnislive/SynergyOS/releases'
        $text | Should -Not -Match 'Synergy\.exe'
    }

    It 'is launched by the standalone installer without the old Toolbox' {
        Test-Path -LiteralPath $script:LauncherPath -PathType Leaf | Should -BeTrue
        $text = Get-Content -LiteralPath $script:LauncherPath -Raw
        $text | Should -Match 'SynergyApp-Package\.ps1'
        $text | Should -Not -Match 'Toolbox'
        $text | Should -Match 'Install Synergy Optimizer'
    }
}

Describe 'Get-SynergyOptimizerInstallerArguments' {
    It 'uses Inno Setup switches when the binary names Inno Setup' {
        $path = Join-Path $TestDrive 'inno.exe'
        [IO.File]::WriteAllText($path, ('MZ' + ('Inno Setup' * 700)), [Text.Encoding]::ASCII)
        Get-SynergyOptimizerInstallerArguments -Path $path |
            Should -Be @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-')
    }

    It 'uses /S when the binary names Nullsoft Install System' {
        $path = Join-Path $TestDrive 'nsis.exe'
        $bytes = [byte[]](0x4D, 0x5A) + [Text.Encoding]::Unicode.GetBytes('Nullsoft Install System' * 400)
        [IO.File]::WriteAllBytes($path, $bytes)
        Get-SynergyOptimizerInstallerArguments -Path $path | Should -Be @('/S')
    }

    It 'uses /S for an unrecognised installer' {
        $path = Join-Path $TestDrive 'unknown.exe'
        [IO.File]::WriteAllBytes($path, [byte[]](0x4D, 0x5A) + [byte[]]::new(8192))
        Get-SynergyOptimizerInstallerArguments -Path $path | Should -Be @('/S')
    }
}

Describe 'Get-SynergyOptimizerDownloadUrls' {
    It 'keeps the direct paths and adds the best same-site .exe links from the page' {
        Mock Invoke-WebRequest {
            [pscustomobject]@{
                Links   = @(
                    [pscustomobject]@{ href = '/downloads/SynergySetup.exe' }
                    [pscustomobject]@{ href = 'https://example.invalid/not-ours.exe' }
                    [pscustomobject]@{ href = '/downloads/unins000.exe' }
                )
                Content = '<a href="downloads/Synergy-Setup-1.2.exe">Download</a>'
            }
        }

        $urls = @(Get-SynergyOptimizerDownloadUrls)

        $urls[0] | Should -BeExactly 'https://optimizer.arnislive.com/Synergy%20Setup.exe'
        $urls[1] | Should -BeExactly 'https://optimizer.arnislive.com/SynergySetup.exe'
        $urls | Should -Contain 'https://optimizer.arnislive.com/downloads/SynergySetup.exe'
        $urls | Should -Contain 'https://optimizer.arnislive.com/downloads/Synergy-Setup-1.2.exe'
        $urls | Should -Not -Contain 'https://example.invalid/not-ours.exe'
        $urls | Should -Not -Contain 'https://optimizer.arnislive.com/downloads/unins000.exe'
    }
}
