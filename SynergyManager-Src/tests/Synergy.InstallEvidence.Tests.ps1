BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:PowerShell51 = Join-Path $PSHOME 'powershell.exe'
    $broker = Join-Path $script:SynergyTestScriptsRoot 'Entry\Invoke-SynergyTrustedInstallerBroker.ps1'
    $ast = [Management.Automation.Language.Parser]::ParseFile($broker, [ref]$null, [ref]$null)
    $reader = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-SynergyInstallFailureDetail' }, $true)
    . ([scriptblock]::Create($reader.Extent.Text))
}

Describe 'Early TrustedInstaller install evidence' {
    It 'retains install-plan host output and warnings and preserves its exit code' {
        $scripts = Join-Path $TestDrive 'run\SynergyModules\Scripts'
        foreach ($directory in @('Install', 'Entry', 'Modules\Synergy.Core', 'Modules\Synergy.InstallState')) {
            New-Item -ItemType Directory -Path (Join-Path $scripts $directory) -Force | Out-Null
        }
        $entry = Join-Path $scripts 'Install\Invoke-SynergyInstallSession.ps1'
        Copy-Item (Join-Path $script:SynergyTestScriptsRoot 'Install\Invoke-SynergyInstallSession.ps1') $entry
        Copy-Item (Join-Path $script:SynergyTestScriptsRoot 'Initialize-SynergyPowerShell.ps1') $scripts
        foreach ($name in @('Synergy.Core', 'Synergy.InstallState')) {
            Set-Content (Join-Path $scripts "Modules\$name\$name.psd1") "@{ RootModule = '$name.psm1'; ModuleVersion = '1.0.0' }"
            Set-Content (Join-Path $scripts "Modules\$name\$name.psm1") 'function Assert-SynergyPrivilege { param([switch]$TrustedInstaller) }'
        }
        # The commit binds a user marker from this PC's loaded hives. This test is about
        # the plan's evidence, so the copy commits nothing.
        $session = [IO.File]::ReadAllText($entry)
        $commit = [regex]::new('(?m)^(\s*)Invoke-SynergyInstallCommit\s*$')
        $commit.Matches($session).Count | Should -Be 1
        [IO.File]::WriteAllText($entry, $commit.Replace($session, '$1Write-Output ''Synergy install state committed.'''), [Text.UTF8Encoding]::new($false))
        Set-Content (Join-Path $scripts 'Entry\Invoke-SynergyInstall.ps1') @'
param([switch]$Run)
Write-Host 'Visual C++ Runtime fixture failed with exit code 1638.'
Write-Warning 'fixture warning'
exit 37
'@
        & $script:PowerShell51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $entry -Phase Run
        $LASTEXITCODE | Should -Be 37
        $detail = Get-SynergyInstallFailureDetail -PackageRoot (Join-Path $TestDrive 'run') -Phase Run
        $detail | Should -Match 'Visual C\+\+ Runtime fixture failed with exit code 1638'
        $detail | Should -Match 'fixture warning'
        $detail | Should -Match 'Install plan exited with code 37'
    }

    It 'persists <Failure> errors without inherited output and exposes them to the broker' -TestCases @(
        @{ Failure = 'bootstrap' }
        @{ Failure = 'module' }
    ) {
        param($Failure)
        $staged = Join-Path $TestDrive $Failure
        $scripts = Join-Path $staged 'SynergyModules\Scripts'
        $install = Join-Path $scripts 'Install'
        New-Item -ItemType Directory -Path $install -Force | Out-Null
        $entry = Join-Path $install 'Invoke-SynergyInstallSession.ps1'
        Copy-Item (Join-Path $script:SynergyTestScriptsRoot 'Install\Invoke-SynergyInstallSession.ps1') $entry
        if ($Failure -eq 'module') {
            Copy-Item (Join-Path $script:SynergyTestScriptsRoot 'Initialize-SynergyPowerShell.ps1') $scripts
            $core = Join-Path $scripts 'Modules\Synergy.Core'
            New-Item -ItemType Directory -Path $core -Force | Out-Null
            Set-Content (Join-Path $core 'Synergy.Core.psd1') "@{ RootModule = 'Synergy.Core.psm1'; ModuleVersion = '1.0.0' }"
            Set-Content (Join-Path $core 'Synergy.Core.psm1') "throw 'fixture module import failed'"
        }
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $script:PowerShell51
        $start.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $entry + '" -Phase Capture'
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $process = [Diagnostics.Process]::Start($start)
        try {
            $process.WaitForExit(30000) | Should -BeTrue
            $process.ExitCode | Should -Be 1
        }
        finally { $process.Dispose() }
        $detail = Get-SynergyInstallFailureDetail -PackageRoot $staged -Phase Capture
        $detail | Should -Match 'Starting install phase Capture'
        $detail | Should -Match 'ERROR:'
        if ($Failure -eq 'module') { $detail | Should -Match 'fixture module import failed' }
        else { $detail | Should -Match 'PowerShell bootstrap is missing' }
        $detail | Should -Match 'Invoke-SynergyInstallSession.ps1'
    }

    It 'limits failure output while retaining the final exception' {
        $staged = Join-Path $TestDrive 'limited'
        $logs = Join-Path $staged 'SynergyModules\Logs'
        New-Item -ItemType Directory -Path $logs -Force | Out-Null
        $path = Join-Path $logs 'install-capture.log'
        [IO.File]::WriteAllText($path, ('x' * 20000) + 'final exception')
        $detail = Get-SynergyInstallFailureDetail -PackageRoot $staged -Phase Capture
        $detail.Length | Should -Be 16384
        $detail | Should -Match 'final exception$'
    }
}
