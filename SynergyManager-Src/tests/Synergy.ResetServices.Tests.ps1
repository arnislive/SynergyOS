param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    # The public adapter imports Synergy.Core for Test-SynergyAdmin; load the real module
    # once so the adapter tests can mock that command.
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    $script:repoRoot = (Resolve-Path (Join-Path -Path $PSScriptRoot -ChildPath '..')).Path
    $script:scriptsRoot = Join-Path -Path $script:repoRoot `
        -ChildPath 'package\Executables\SynergyModules\Scripts'
    $script:internalResetPath = Join-Path -Path $script:scriptsRoot `
        -ChildPath 'Entry\Restore-SynergyServiceDefaults.ps1'
    $script:publicResetPath = Join-Path -Path $script:scriptsRoot `
        -ChildPath 'Entry\Invoke-SynergyResetServices.ps1'
    $script:hostExecutable = (Get-Process -Id $PID).Path

    function Invoke-SynergyTrustedInstaller {
        [CmdletBinding()]
        param(
            [string]$Operation,
            [string]$RestoreSource
        )

        $null = $Operation, $RestoreSource
    }

    function Write-TestFile {
        param(
            [Parameter(Mandatory = $true)][string]$Path,
            [Parameter(Mandatory = $true)][string]$Content
        )

        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force
        Set-Content -LiteralPath $Path -Value $Content -Encoding UTF8
    }

    function Initialize-SynergyResetFixture {
        param([Parameter(Mandatory = $true)][string]$Root)

        $synergyModules = Join-Path -Path $Root -ChildPath 'SynergyModules'
        $scripts = Join-Path -Path $synergyModules -ChildPath 'Scripts'
        $modules = Join-Path -Path $scripts -ChildPath 'Modules'
        $internal = Join-Path -Path $scripts -ChildPath 'Entry\Restore-SynergyServiceDefaults.ps1'
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $internal) -Force
        Copy-Item -LiteralPath $script:internalResetPath -Destination $internal -Force
        Copy-Item -LiteralPath (Join-Path $script:SynergyTestScriptsRoot 'Initialize-SynergyPowerShell.ps1') -Destination $scripts

        Write-TestFile -Path (Join-Path $modules 'Synergy.Core\Synergy.Core.psd1') -Content @'
@{ RootModule = 'Synergy.Core.psm1'; ModuleVersion = '1.0.0'; FunctionsToExport = @('Assert-SynergyPrivilege', 'Get-SynergyContext', 'Write-SynergyLog') }
'@
        Write-TestFile -Path (Join-Path $modules 'Synergy.Core\Synergy.Core.psm1') -Content @'
function Write-ResetEvent { param([string]$Message) Add-Content -LiteralPath $env:SYNERGY_RESET_TEST_LOG -Value $Message -Encoding UTF8 }
function Assert-SynergyPrivilege {
    [CmdletBinding()] param([switch]$TrustedInstaller)
    Write-ResetEvent "Privilege:$([bool]$TrustedInstaller)"
    if (-not $TrustedInstaller) { throw 'simulated privilege failure' }
}
function Get-SynergyContext { [pscustomobject]@{ SynergyModulesPath = $env:SYNERGY_RESET_TEST_ROOT } }
function Write-SynergyLog { param([string]$Message, [string]$Level, $ErrorRecord) Write-ResetEvent "Log:${Level}:$Message" }
Export-ModuleMember -Function Assert-SynergyPrivilege, Get-SynergyContext, Write-SynergyLog
'@
        Write-TestFile -Path (Join-Path $modules 'Synergy.Services\Synergy.Services.psd1') -Content @'
@{ RootModule = 'Synergy.Services.psm1'; ModuleVersion = '1.0.0'; FunctionsToExport = @('Restore-SynergyServicesBackup') }
'@
        Write-TestFile -Path (Join-Path $modules 'Synergy.Services\Synergy.Services.psm1') -Content @'
function Write-ResetEvent { param([string]$Message) Add-Content -LiteralPath $env:SYNERGY_RESET_TEST_LOG -Value $Message -Encoding UTF8 }
function Restore-SynergyServicesBackup {
    param([string]$FilePath)
    Write-ResetEvent "Restore:$([IO.Path]::GetFullPath($FilePath))"
}
Export-ModuleMember -Function Restore-SynergyServicesBackup
'@
        # The reset enters the module and calls this private function directly.
        Write-TestFile -Path (Join-Path $modules 'Synergy.Toggles\Synergy.Toggles.psd1') -Content @'
@{ RootModule = 'Synergy.Toggles.psm1'; ModuleVersion = '1.0.0'; FunctionsToExport = @() }
'@
        Write-TestFile -Path (Join-Path $modules 'Synergy.Toggles\Synergy.Toggles.psm1') -Content @'
function Write-ResetEvent { param([string]$Message) Add-Content -LiteralPath $env:SYNERGY_RESET_TEST_LOG -Value $Message -Encoding UTF8 }
function Invoke-SynergyServiceDefaultsReset {
    Write-ResetEvent 'ResetDefaults'
    if ($env:SYNERGY_RESET_TEST_FAIL -ceq 'ResetDefaults') { throw 'simulated service reset failure' }
}
'@

        return [pscustomobject]@{
            SynergyModules = $synergyModules
            Internal     = $internal
            Log          = Join-Path -Path $Root -ChildPath 'events.log'
        }
    }

    function Invoke-SynergyResetFixture {
        param(
            [Parameter(Mandatory = $true)]$Fixture,
            [string]$RestoreSource = 'ToggleDefaults',
            [string]$FailAt
        )

        Remove-Item -LiteralPath $Fixture.Log -Force -ErrorAction SilentlyContinue
        $oldLog = $env:SYNERGY_RESET_TEST_LOG
        $oldRoot = $env:SYNERGY_RESET_TEST_ROOT
        $oldFail = $env:SYNERGY_RESET_TEST_FAIL
        $oldErrorActionPreference = $ErrorActionPreference
        try {
            $env:SYNERGY_RESET_TEST_LOG = $Fixture.Log
            $env:SYNERGY_RESET_TEST_ROOT = $Fixture.SynergyModules
            $env:SYNERGY_RESET_TEST_FAIL = $FailAt
            # A nonzero child is the behavior under test. Windows PowerShell reports
            # redirected native stderr as an ErrorRecord when the caller prefers Stop.
            $ErrorActionPreference = 'Continue'
            $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File')
            $output = @(& $script:hostExecutable @arguments $Fixture.Internal -RestoreSource $RestoreSource 2>&1)
            $exitCode = $LASTEXITCODE
        }
        finally {
            $env:SYNERGY_RESET_TEST_LOG = $oldLog
            $env:SYNERGY_RESET_TEST_ROOT = $oldRoot
            $env:SYNERGY_RESET_TEST_FAIL = $oldFail
            $ErrorActionPreference = $oldErrorActionPreference
        }

        $events = if (Test-Path -LiteralPath $Fixture.Log -PathType Leaf) {
            @(Get-Content -LiteralPath $Fixture.Log)
        }
        else {
            @()
        }
        return [pscustomobject]@{ ExitCode = $exitCode; Events = $events; Output = $output }
    }
}

Describe 'Reset Services privileged adapter behavior' {
    BeforeEach {
        $script:fixture = Initialize-SynergyResetFixture -Root $TestDrive
    }

    It 'applies closed service defaults before restoring the fixed typed snapshot and fails stop' {
        $result = Invoke-SynergyResetFixture -Fixture $script:fixture -RestoreSource WindowsBackup
        $expectedRestore = Join-Path -Path $script:fixture.SynergyModules `
            -ChildPath 'Other\winServices.reg'

        $result.ExitCode | Should -Be 0
        $result.Events | Should -Be @('Privilege:True', 'ResetDefaults', "Restore:$expectedRestore")

        $failed = Invoke-SynergyResetFixture -Fixture $script:fixture -RestoreSource WindowsBackup -FailAt ResetDefaults
        $failed.ExitCode | Should -Be 1
        $failed.Events | Should -Be @(
            'Privilege:True', 'ResetDefaults'
            'Log:Error:Resetting services to defaults (WindowsBackup) failed: simulated service reset failure'
        )
    }
}

Describe 'Reset Services public adapter behavior' {
    BeforeEach {
        # The script dot-sources the Synergy bootstrap, which replaces PSModulePath for the
        # whole process.
        $script:savedModulePath = $env:PSModulePath
        Mock -CommandName Import-Module -ParameterFilter { $Name -like '*Synergy.Core*' } -MockWith {}
        Mock -CommandName Test-SynergyAdmin -MockWith { $true }
        Mock -CommandName Invoke-SynergyTrustedInstaller
        Mock -CommandName Write-SynergyLog
    }

    AfterEach {
        $env:PSModulePath = $script:savedModulePath
    }

    It 'uses the typed broker default and reports the required restart' {
        $output = & $script:publicResetPath -Silent

        $output | Should -BeExactly `
            'Synergy service defaults were restored. A restart is required to apply every change.'
        Should -Invoke -CommandName Invoke-SynergyTrustedInstaller -Times 1 -Exactly `
            -ParameterFilter { $Operation -ceq 'ResetServices' -and $RestoreSource -ceq 'ToggleDefaults' }
    }

    It 'reports a checked broker or target failure without claiming success' {
        Mock -CommandName Invoke-SynergyTrustedInstaller -MockWith {
            throw 'TrustedInstaller broker exited with disallowed code 5: target failed.'
        }
        { & $script:publicResetPath -Silent } | Should -Throw '*disallowed code 5*target failed*'
        Should -Invoke -CommandName Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Error' -and $Message -like 'Resetting services failed: *disallowed code 5*'
        }
    }
}
