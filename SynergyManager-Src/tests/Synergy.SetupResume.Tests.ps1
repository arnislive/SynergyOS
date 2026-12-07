BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:IsoRoot = Join-Path $script:SynergyTestRepoRoot 'app\resources\iso'
    $script:BuildSource = [IO.File]::ReadAllText((Join-Path $script:IsoRoot 'Build-Iso.ps1'))
    $script:SetupSource = [IO.File]::ReadAllText((Join-Path $script:IsoRoot 'Setup.ps1'))
}

Describe 'ISO setup media' {
    It 'stages the upstream setup files and leaves the removed resume flow out' {
        $script:BuildSource | Should -Match 'SynergyISO'
        foreach ($name in @('Setup.ps1', 'Desktop.ps1', 'Desktop-Policy.ps1', 'RegistryFile.ps1', 'THIRD-PARTY-NOTICES.txt', 'DriverPolicy.reg')) {
            $script:BuildSource | Should -Match ([regex]::Escape($name))
        }
        $script:BuildSource | Should -Not -Match 'Resume-Setup\.ps1'
        $script:BuildSource | Should -Not -Match 'Copy-SynergyManagerToDownloads'
        $script:BuildSource | Should -Not -Match 'Add-SynergyNetworkDriverImages'
    }

    It 'hands off through the first-logon RunOnce entry and the ready marker' {
        $script:SetupSource | Should -Match 'HKCU:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\RunOnce'
        $script:SetupSource | Should -Match "Synergy ISO setup"
        $script:SetupSource | Should -Match 'account-ready'
        $script:SetupSource | Should -Not -Match 'Copy-SynergyManagerToDownloads'
        $script:SetupSource | Should -Not -Match 'Register-SynergySetupResume'
    }
}
