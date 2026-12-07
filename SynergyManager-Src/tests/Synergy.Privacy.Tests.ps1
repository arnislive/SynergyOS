[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSAvoidGlobalVars',
    '',
    Justification = 'Module-scoped mock bodies cannot see test-file variables, so shared fixture state is staged as global variables.'
)]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Add-Type -AssemblyName System.ServiceProcess
    Import-Module -Name (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module -Name (Join-Path $script:SynergyTestModulesRoot 'Synergy.Privacy\Synergy.Privacy.psd1') -Force

    # Module-scoped mocks cannot see test-file functions, so the fake service
    # controller factory and the shared call log live in the global scope.
    function global:New-SynergyPrivacyTestService {
        param([string]$Name, [string]$Status)

        $service = [pscustomobject]@{
            Name   = $Name
            Status = [System.ServiceProcess.ServiceControllerStatus]$Status
        }
        $service | Add-Member -MemberType ScriptMethod -Name Refresh -Value {}
        $service | Add-Member -MemberType ScriptMethod -Name Start -Value {
            $global:SynergyPrivacyTestCalls.Add("$($this.Name):Start")
            $this.Status = [System.ServiceProcess.ServiceControllerStatus]::StartPending
        }
        $service | Add-Member -MemberType ScriptMethod -Name Stop -Value {
            $global:SynergyPrivacyTestCalls.Add("$($this.Name):Stop")
            $this.Status = [System.ServiceProcess.ServiceControllerStatus]::StopPending
        }
        $service | Add-Member -MemberType ScriptMethod -Name WaitForStatus -Value {
            param($Desired, $Timeout)
            [void]$Timeout
            $global:SynergyPrivacyTestCalls.Add("$($this.Name):Wait:$Desired")
            $this.Status = $Desired
        }
        $service | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
            $global:SynergyPrivacyTestCalls.Add("$($this.Name):Dispose")
        }
        return $service
    }
}

AfterAll {
    Remove-Item -Path 'Function:\global:New-SynergyPrivacyTestService' -ErrorAction SilentlyContinue
    Remove-Variable -Name SynergyPrivacyTestCalls, SynergyPrivacyTestStatus, SynergyPrivacyTestFailing, SynergyPrivacyTestPackage `
        -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Set-SynergyLocationMachineState' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Privacy
        Mock Test-SynergyTrustedInstaller -ModuleName Synergy.Privacy { $false }
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Privacy {}
        $global:SynergyPrivacyTestCalls = New-Object 'System.Collections.Generic.List[string]'
        $global:SynergyPrivacyTestStatus = @{ lfsvc = 'Running'; MapsBroker = 'Running' }
        Mock Set-SynergyServiceStartup -ModuleName Synergy.Privacy { throw 'Location must configure SCM before a runtime transition.' }
        Mock Set-Service -ModuleName Synergy.Privacy {
            $global:SynergyPrivacyTestCalls.Add("$($Name):Start=$StartupType")
        }
        Mock Get-SynergyLocationServiceController -ModuleName Synergy.Privacy {
            New-SynergyPrivacyTestService -Name $Name -Status $global:SynergyPrivacyTestStatus[$Name]
        }
        Mock Set-SynergyRegistryValue -ModuleName Synergy.Privacy {
            $global:SynergyPrivacyTestCalls.Add("registry:$Name=$Data")
        }
        Mock Set-SynergyLocationSettingsPageVisibility -ModuleName Synergy.Privacy {
            $global:SynergyPrivacyTestCalls.Add("settings:$($Operation):$Page")
        }
    }

    It 'disables both services, locks Find My Device and hides both settings pages in order' {
        Set-SynergyLocationMachineState -State Disable

        @($global:SynergyPrivacyTestCalls) | Should -Be @(
            'lfsvc:Start=Disabled'
            'lfsvc:Stop'
            'lfsvc:Wait:Stopped'
            'lfsvc:Dispose'
            'MapsBroker:Start=Disabled'
            'MapsBroker:Stop'
            'MapsBroker:Wait:Stopped'
            'MapsBroker:Dispose'
            'registry:AllowFindMyDevice=0'
            'registry:LocationSyncEnabled=0'
            'settings:hide:privacy-location'
            'settings:hide:findmydevice'
        )
        Should -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Privacy -Times 2 -Exactly -ParameterFilter {
            $Path -eq 'HKLM:\SOFTWARE\Policies\Microsoft\FindMyDevice' -and $Type -eq 'DWord'
        }
    }

    It 'starts the location service, restores on-demand maps and reveals only the location page' {
        $global:SynergyPrivacyTestStatus = @{ lfsvc = 'Stopped'; MapsBroker = 'Stopped' }

        Set-SynergyLocationMachineState -State Enable

        @($global:SynergyPrivacyTestCalls) | Should -Be @(
            'lfsvc:Start=Manual'
            'lfsvc:Start'
            'lfsvc:Wait:Running'
            'lfsvc:Dispose'
            'MapsBroker:Start=Automatic'
            'settings:unhide:privacy-location'
        )
        Should -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Privacy -Times 0
    }

    It 'leaves a service alone when it already has the requested status' {
        $global:SynergyPrivacyTestStatus = @{ lfsvc = 'Stopped'; MapsBroker = 'Running' }

        Set-SynergyLocationMachineState -State Disable

        @($global:SynergyPrivacyTestCalls | Where-Object { $_ -like 'lfsvc:*' }) | Should -Be @(
            'lfsvc:Start=Disabled'
            'lfsvc:Dispose'
        )
        @($global:SynergyPrivacyTestCalls) | Should -Contain 'MapsBroker:Stop'
    }

    It 'stops before touching <Failing>, the registry or the settings pages when SCM rejects its <State> change' -TestCases @(
        @{ State = 'Enable'; Failing = 'lfsvc' }
        @{ State = 'Disable'; Failing = 'MapsBroker' }
    ) {
        $global:SynergyPrivacyTestFailing = $Failing
        Mock Set-Service -ModuleName Synergy.Privacy {
            if ($Name -eq $global:SynergyPrivacyTestFailing) { throw 'SCM configuration denied' }
            $global:SynergyPrivacyTestCalls.Add("$($Name):Start=$StartupType")
        }

        { Set-SynergyLocationMachineState -State $State } | Should -Throw '*SCM configuration denied*'
        Should -Invoke Set-Service -ModuleName Synergy.Privacy -Times 1 -Exactly -ParameterFilter {
            $Name -eq $global:SynergyPrivacyTestFailing -and $ErrorAction -eq 'Stop'
        }
        Should -Invoke Get-SynergyLocationServiceController -ModuleName Synergy.Privacy -Times 0 -ParameterFilter {
            $Name -eq $global:SynergyPrivacyTestFailing
        }
        Should -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Privacy -Times 0
        Should -Invoke Set-SynergyLocationSettingsPageVisibility -ModuleName Synergy.Privacy -Times 0
    }

    It 'asserts TrustedInstaller when running as TrustedInstaller and Administrator otherwise' {
        Set-SynergyLocationMachineState -State Enable
        Should -Invoke Assert-SynergyPrivilege -ModuleName Synergy.Privacy -Times 1 -Exactly -ParameterFilter { $Administrator }

        Mock Test-SynergyTrustedInstaller -ModuleName Synergy.Privacy { $true }
        Set-SynergyLocationMachineState -State Enable
        Should -Invoke Assert-SynergyPrivilege -ModuleName Synergy.Privacy -Times 1 -Exactly -ParameterFilter { $TrustedInstaller }
    }
}

Describe 'Clear-SynergyTelemetryLogFiles' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Privacy
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Privacy {}
        Mock Get-SynergyContext -ModuleName Synergy.Privacy {
            [pscustomobject]@{ IsInstallStateBacked = $true }
        }

        $script:programData = Join-Path $TestDrive 'ProgramData'
        $script:etlRoot = Join-Path $script:programData 'Microsoft\Diagnosis\ETLLogs'
        New-Item -Path (Join-Path $script:etlRoot 'AutoLogger') -ItemType Directory -Force | Out-Null
        foreach ($name in @('DiagTrack-Listener.etl', 'DiagTrack-Listener.etl.000', 'Other.etl')) {
            Set-Content -LiteralPath (Join-Path $script:etlRoot "AutoLogger\$name") -Value 'x' -Encoding ASCII
        }
    }

    It 'removes only DiagTrack files from the two fixed log directories' {
        New-Item -Path (Join-Path $script:etlRoot 'ShutdownLogger') -ItemType Directory -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:etlRoot 'ShutdownLogger\DiagTrack-Shutdown.etl') -Value 'x' -Encoding ASCII
        New-Item -Path (Join-Path $script:etlRoot 'Unrelated') -ItemType Directory -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:etlRoot 'Unrelated\DiagTrack-Keep.etl') -Value 'x' -Encoding ASCII

        Clear-SynergyTelemetryLogFiles -ProgramDataPath $script:programData

        @((Get-ChildItem -LiteralPath (Join-Path $script:etlRoot 'AutoLogger')).Name) | Should -Be @('Other.etl')
        @(Get-ChildItem -LiteralPath (Join-Path $script:etlRoot 'ShutdownLogger')).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:etlRoot 'Unrelated\DiagTrack-Keep.etl') | Should -BeTrue
        Should -Invoke Assert-SynergyPrivilege -ModuleName Synergy.Privacy -Times 1 -Exactly -ParameterFilter { $TrustedInstaller }
    }

    It 'tolerates a missing log directory' {
        Remove-Item -LiteralPath (Join-Path $script:etlRoot 'AutoLogger') -Recurse -Force

        { Clear-SynergyTelemetryLogFiles -ProgramDataPath $script:programData } | Should -Not -Throw
    }

    It 'logs an inaccessible directory and still cleans up the other log directory' {
        $shutdown = Join-Path $script:etlRoot 'ShutdownLogger'
        New-Item -Path $shutdown -ItemType Directory -Force | Out-Null
        $log = Join-Path $shutdown 'DiagTrack-Shutdown.etl'
        Set-Content -LiteralPath $log -Value 'x' -Encoding ASCII
        Mock Get-ChildItem -ModuleName Synergy.Privacy {
            Write-Error -Category PermissionDenied -Message 'Access denied' -ErrorAction Stop
        } -ParameterFilter { $LiteralPath -like '*\AutoLogger' }

        Clear-SynergyTelemetryLogFiles -ProgramDataPath $script:programData

        Test-Path -LiteralPath $log | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:etlRoot 'AutoLogger\DiagTrack-Listener.etl') | Should -BeTrue
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Privacy -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*AutoLogger*Access denied*'
        }
    }

    It 'requires active install state and a rooted common application-data directory' {
        Mock Get-SynergyContext -ModuleName Synergy.Privacy {
            [pscustomobject]@{ IsInstallStateBacked = $false }
        }
        { Clear-SynergyTelemetryLogFiles -ProgramDataPath $script:programData } |
            Should -Throw '*requires active Synergy install state*'

        Mock Get-SynergyContext -ModuleName Synergy.Privacy {
            [pscustomobject]@{ IsInstallStateBacked = $true }
        }
        { Clear-SynergyTelemetryLogFiles -ProgramDataPath 'relative\ProgramData' } |
            Should -Throw '*rooted common application-data directory*'
        Test-Path -LiteralPath (Join-Path $script:etlRoot 'AutoLogger\DiagTrack-Listener.etl') | Should -BeTrue
    }

    It 'refuses a reparse-point log directory' {
        $target = Join-Path $TestDrive 'Elsewhere'
        New-Item -Path $target -ItemType Directory -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $target 'DiagTrack-Linked.etl') -Value 'x' -Encoding ASCII
        $junction = Join-Path $script:etlRoot 'ShutdownLogger'
        try {
            New-Item -Path $junction -ItemType Junction -Value $target -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'this host cannot create a directory junction'
            return
        }

        try {
            { Clear-SynergyTelemetryLogFiles -ProgramDataPath $script:programData } |
                Should -Throw '*is a reparse point*'
            Test-Path -LiteralPath (Join-Path $target 'DiagTrack-Linked.etl') | Should -BeTrue
        }
        finally {
            [IO.Directory]::Delete($junction)
        }
    }
}

Describe 'NoTelemetry package choice and state' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Privacy
        Mock Write-SynergyNote -ModuleName Synergy.Privacy
        Mock Write-SynergyStep -ModuleName Synergy.Privacy
        Mock Write-Host -ModuleName Synergy.Privacy
        $global:SynergyPrivacyTestCalls = New-Object 'System.Collections.Generic.List[string]'
        Mock Read-SynergyChoice -ModuleName Synergy.Privacy { throw 'the menu was shown without a scripted answer' }
        Mock Invoke-SynergyTelemetryPackageOperation -ModuleName Synergy.Privacy {
            $global:SynergyPrivacyTestCalls.Add("package:${Action}:$([bool]$NoInteraction)")
        }
    }

    It 'marks the current choice and returns the other one when the package is <Presence>' -TestCases @(
        @{ Presence = 'absent'; Installed = $false; Current = 2; Choice = 1; Expected = 'Add' }
        @{ Presence = 'present'; Installed = $true; Current = 1; Choice = 2; Expected = 'Remove' }
    ) {
        $global:SynergyPrivacyTestPackage = @{ Installed = $Installed; Current = $Current; Choice = $Choice }
        Mock Get-SynergyTelemetryPackageInstalled -ModuleName Synergy.Privacy { $global:SynergyPrivacyTestPackage.Installed }
        Mock Read-SynergyChoice -ModuleName Synergy.Privacy { $global:SynergyPrivacyTestPackage.Choice } -ParameterFilter {
            $CurrentIndex -eq $global:SynergyPrivacyTestPackage.Current
        }

        Read-SynergyTelemetryPackageChoice | Should -BeExactly $Expected

        # Choosing changes nothing: the toggle applies the choice in a separate step.
        @($global:SynergyPrivacyTestCalls).Count | Should -Be 0
        Should -Invoke Read-SynergyChoice -ModuleName Synergy.Privacy -Times 1 -Exactly
    }

    It 'applies a chosen state silently without the installer restart prompt' {
        Set-SynergyTelemetryPackageState -State Installed -Silent
        Set-SynergyTelemetryPackageState -State Removed -Silent

        @($global:SynergyPrivacyTestCalls) | Should -Be @('package:Install:True', 'package:Uninstall:True')
        Should -Invoke Read-SynergyChoice -ModuleName Synergy.Privacy -Times 0 -Exactly
    }

    It 'detects the NoTelemetry package by name and wraps enumeration failures' {
        Mock Get-WindowsPackage -ModuleName Synergy.Privacy {
            @(
                [pscustomobject]@{ PackageName = 'Microsoft-Windows-Something' }
                [pscustomobject]@{ PackageName = 'Z-Atlas-NoTelemetry-Package~31bf3856ad364e35~amd64~~10.0.0.0' }
            )
        }
        InModuleScope Synergy.Privacy { Get-SynergyTelemetryPackageInstalled } | Should -BeTrue

        Mock Get-WindowsPackage -ModuleName Synergy.Privacy { @([pscustomobject]@{ PackageName = 'Other' }) }
        InModuleScope Synergy.Privacy { Get-SynergyTelemetryPackageInstalled } | Should -BeFalse

        Mock Get-WindowsPackage -ModuleName Synergy.Privacy { throw 'DISM offline' }
        { InModuleScope Synergy.Privacy { Get-SynergyTelemetryPackageInstalled } } | Should -Throw '*Failed to get packages! DISM offline*'
    }
}
