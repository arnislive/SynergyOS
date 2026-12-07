BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $modulesRoot = Join-Path -Path $PSScriptRoot -ChildPath '..\package\Executables\SynergyModules\Scripts\Modules'
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.TasksProcs\Synergy.TasksProcs.psd1') -Force

    $script:missingTask = '\SynergyRewriteTest\TaskThatDoesNotExist'
}

Describe 'Scheduled-task wrappers with a missing task' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.TasksProcs
    }

    It '<Command> warns when the task does not exist' -ForEach @(
        @{ Command = 'Disable-SynergyScheduledTask' }
        @{ Command = 'Enable-SynergyScheduledTask' }
        @{ Command = 'Remove-SynergyScheduledTask' }
    ) {
        { & $Command -Path $script:missingTask } | Should -Not -Throw

        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*was not found*'
        }
    }

    It '<Command> stays silent about a missing task with -IgnoreMissing' -ForEach @(
        @{ Command = 'Disable-SynergyScheduledTask' }
        @{ Command = 'Enable-SynergyScheduledTask' }
        @{ Command = 'Remove-SynergyScheduledTask' }
    ) {
        { & $Command -Path $script:missingTask -IgnoreMissing } | Should -Not -Throw

        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 0 -Exactly
    }
}

Describe 'Scheduled-task command failure and postcondition checks' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.TasksProcs
        Mock Get-SynergyScheduledTaskState -ModuleName Synergy.TasksProcs { 'Enabled' }
        $fake = Join-Path $TestDrive 'schtasks.cmd'
        Mock Get-SynergySchtasksPath -ModuleName Synergy.TasksProcs { $fake }
    }

    It 'does not treat exit code 1 for a present task as missing, even with IgnoreMissing' {
        Set-Content -LiteralPath $fake -Value "@echo off`r`necho Access is denied.`r`nexit /b 1"
        { Disable-SynergyScheduledTask -Path '\Synergy\Task' -IgnoreMissing } |
            Should -Throw '*exited with code 1*Access is denied*'
        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 0
    }

    It 'rejects a successful native exit when the requested state did not take effect' {
        Set-Content -LiteralPath $fake -Value "@echo off`r`nexit /b 0"
        { Disable-SynergyScheduledTask -Path '\Synergy\Task' } |
            Should -Throw "*remained 'Enabled'*expected 'Disabled'*"
    }

    It 'logs the verified state after a successful change' {
        $script:stateReads = 0
        Mock Get-SynergyScheduledTaskState -ModuleName Synergy.TasksProcs {
            $script:stateReads++
            if ($script:stateReads -eq 1) { 'Enabled' } else { 'Disabled' }
        }
        Set-Content -LiteralPath $fake -Value "@echo off`r`nexit /b 0"
        Disable-SynergyScheduledTask -Path '\Synergy\Task'
        Should -Invoke Get-SynergyScheduledTaskState -ModuleName Synergy.TasksProcs -Times 2 -Exactly
        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Message -like '*Verified scheduled task*Enabled -> Disabled*'
        }
    }

    It 'skips native changes when the task is already <State>' -ForEach @(
        @{ State = 'Disabled'; Command = 'Disable-SynergyScheduledTask' }
        @{ State = 'Enabled'; Command = 'Enable-SynergyScheduledTask' }
    ) {
        $script:desiredTaskState = $State
        Mock Get-SynergyScheduledTaskState -ModuleName Synergy.TasksProcs { $script:desiredTaskState }
        Mock Get-SynergySchtasksPath -ModuleName Synergy.TasksProcs { throw 'native command must not run' }
        & $Command -Path '\Synergy\Task'
        Should -Invoke Get-SynergySchtasksPath -ModuleName Synergy.TasksProcs -Times 0 -Exactly
        Should -Invoke Get-SynergyScheduledTaskState -ModuleName Synergy.TasksProcs -Times 1 -Exactly
    }

    It 'does not treat a failed state query as an already satisfied task' {
        Mock Get-SynergyScheduledTaskState -ModuleName Synergy.TasksProcs { throw 'scheduler unavailable' }
        { Disable-SynergyScheduledTask -Path '\Synergy\Task' } | Should -Throw '*scheduler unavailable*'
        Should -Invoke Get-SynergySchtasksPath -ModuleName Synergy.TasksProcs -Times 0 -Exactly
    }
}

Describe 'A task schtasks.exe cannot find but the scheduler lists' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.TasksProcs
        # schtasks.exe prints the Windows message for ERROR_PATH_NOT_FOUND in the display language.
        $pathNotFound = (New-Object ComponentModel.Win32Exception 3).Message
        $fake = Join-Path $TestDrive 'schtasks-path-not-found.cmd'
        Set-Content -LiteralPath $fake -Value "@echo off`r`necho ERROR: $pathNotFound`r`nexit /b 1"
        Mock Get-SynergySchtasksPath -ModuleName Synergy.TasksProcs { $fake }
        $script:apiState = 'Enabled'
        Mock Get-SynergyScheduledTaskState -ModuleName Synergy.TasksProcs { $script:apiState }
        Mock Set-SynergyScheduledTaskEnabled -ModuleName Synergy.TasksProcs {
            $script:apiState = if ($Enabled) { 'Enabled' } else { 'Disabled' }
        }
    }

    It 'disables it through the Task Scheduler API and verifies the result' {
        Disable-SynergyScheduledTask -Path '\Synergy\Task'

        Should -Invoke Set-SynergyScheduledTaskEnabled -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '\Synergy\Task' -and $Enabled -eq $false
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Message -like '*Verified scheduled task*Enabled -> Disabled*'
        }
    }

    It 'enables it through the Task Scheduler API' {
        $script:apiState = 'Disabled'

        Enable-SynergyScheduledTask -Path '\Synergy\Task'

        $script:apiState | Should -BeExactly 'Enabled'
    }

    It 'fails as before when the task stays enabled' {
        Mock Set-SynergyScheduledTaskEnabled -ModuleName Synergy.TasksProcs {}

        { Disable-SynergyScheduledTask -Path '\Synergy\Task' } | Should -Throw "*remained 'Enabled'*expected 'Disabled'*"
    }

    It 'fails with both errors when the Task Scheduler API refuses' {
        Mock Set-SynergyScheduledTaskEnabled -ModuleName Synergy.TasksProcs { throw 'Access is denied.' }

        { Disable-SynergyScheduledTask -Path '\Synergy\Task' } |
            Should -Throw "*exited with code 1*The Task Scheduler API couldn't change it either: Access is denied.*"
    }

    It 'leaves other schtasks.exe failures and deletions to fail as they do' {
        Set-Content -LiteralPath $fake -Value "@echo off`r`necho ERROR: Access is denied.`r`nexit /b 1"
        { Disable-SynergyScheduledTask -Path '\Synergy\Task' } | Should -Throw '*Access is denied*'

        Set-Content -LiteralPath $fake -Value "@echo off`r`necho ERROR: $pathNotFound`r`nexit /b 1"
        { Remove-SynergyScheduledTask -Path '\Synergy\Task' } | Should -Throw '*exited with code 1*'

        Should -Invoke Set-SynergyScheduledTaskEnabled -ModuleName Synergy.TasksProcs -Times 0 -Exactly
    }

    It 'recognises the file and path not found messages only' {
        InModuleScope Synergy.TasksProcs {
            foreach ($code in @(2, 3)) {
                Test-SynergyPathNotFoundText -Text ("ERROR: " + (New-Object ComponentModel.Win32Exception $code).Message) |
                    Should -BeTrue
            }
            Test-SynergyPathNotFoundText -Text 'ERROR: Access is denied.' | Should -BeFalse
            Test-SynergyPathNotFoundText -Text '' | Should -BeFalse
        }
    }
}

Describe 'Stop-SynergyProcess' {
    It 'silently skips processes that are not running' {
        { Stop-SynergyProcess -Name 'SynergyRewriteTestNoSuchProcess*', 'AnotherMissingProcess*' } | Should -Not -Throw
    }

    It 'force-stops a matching process' {
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Name -eq 'msteams*' } -MockWith {
            [pscustomobject]@{ ProcessName = 'msteams'; Id = 4242 }
        }
        Mock Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs

        Stop-SynergyProcess -Name 'msteams*'

        Should -Invoke Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Process.Id -eq 4242
        }
    }

    It 'warns but does not throw when a process cannot be stopped' {
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Name -eq 'msteams*' } -MockWith {
            [pscustomobject]@{ ProcessName = 'msteams'; Id = 4242 }
        }
        Mock Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs -MockWith { throw 'Access is denied.' }
        Mock Write-SynergyLog -ModuleName Synergy.TasksProcs

        { Stop-SynergyProcess -Name 'msteams*' } | Should -Not -Throw

        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like "*msteams*"
        }
    }

    It 'stops only processes in the explicitly requested Windows session' {
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Name -eq 'explorer' } -MockWith {
            @(
                [pscustomobject]@{ ProcessName = 'explorer'; Id = 7001; SessionId = 7 }
                [pscustomobject]@{ ProcessName = 'explorer'; Id = 8001; SessionId = 8 }
            )
        }
        Mock Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs

        Stop-SynergyProcess -Name 'explorer' -SessionId 7 -StopOnError

        Should -Invoke Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs -Times 1 -Exactly `
            -ParameterFilter { $Process.Id -eq 7001 }
        Should -Invoke Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs -Times 0 -Exactly `
            -ParameterFilter { $Process.Id -eq 8001 }
    }

    It 'fails closed when a requested-session process cannot be stopped' {
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Name -eq 'explorer' } -MockWith {
            [pscustomobject]@{ ProcessName = 'explorer'; Id = 7001; SessionId = 7 }
        }
        Mock Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs -MockWith { throw 'injected stop failure' }

        { Stop-SynergyProcess -Name 'explorer' -SessionId 7 -StopOnError } |
            Should -Throw -ExpectedMessage '*injected stop failure*'
    }

    It 'tolerates the checked process exiting naturally before termination' {
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Name -eq 'explorer' } -MockWith {
            [pscustomobject]@{
                ProcessName = 'explorer'; Id = 7001; SessionId = 7; HasExited = $true
            }
        }
        Mock Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs -MockWith { throw 'process already exited' }

        { Stop-SynergyProcess -Name 'explorer' -SessionId 7 -StopOnError } |
            Should -Not -Throw
    }

    It 'requires the retained stopped process to reach a time-limited exit postcondition' {
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Name -eq 'explorer' } -MockWith {
            [pscustomobject]@{ ProcessName = 'explorer'; Id = 7001; SessionId = 7 }
        }
        Mock Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs
        Mock Wait-SynergyProcessExit -ModuleName Synergy.TasksProcs

        Stop-SynergyProcess -Name explorer -SessionId 7 -StopOnError `
            -WaitTimeoutMilliseconds 5000

        Should -Invoke Wait-SynergyProcessExit -ModuleName Synergy.TasksProcs `
            -Times 1 -Exactly -ParameterFilter {
                $Process.Id -eq 7001 -and $TimeoutMilliseconds -eq 5000
            }
    }

    It 'fails closed when a stopped process misses its time-limited exit postcondition' {
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Name -eq 'msteams*' } -MockWith {
            [pscustomobject]@{
                ProcessName = 'msteams'; Id = 7002; SessionId = 7; HasExited = $false
            }
        }
        Mock Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs
        Mock Wait-SynergyProcessExit -ModuleName Synergy.TasksProcs -MockWith { throw 'wait timed out' }

        {
            Stop-SynergyProcess -Name 'msteams*' -SessionId 7 -StopOnError `
                -WaitTimeoutMilliseconds 5000
        } | Should -Throw -ExpectedMessage '*wait timed out*'
    }

    It 'accepts Explorer only when it owns the shell window in the requested session' {
        Mock Get-SynergyShellWindowProcessId -ModuleName Synergy.TasksProcs -MockWith { 7002 }
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Id -eq 7002 } -MockWith {
            [pscustomobject]@{
                Id = 7002; ProcessName = 'explorer'; SessionId = 7; HasExited = $false
            }
        }

        $result = Wait-SynergyExplorerShellRecovery -SessionId 7 -TimeoutSeconds 1

        $result.Id | Should -Be 7002
        $result.SessionId | Should -Be 7
    }

    It 'waits past a shell-window owner from another session' {
        $script:processRead = 0
        Mock Get-SynergyShellWindowProcessId -ModuleName Synergy.TasksProcs -MockWith { 7002 }
        Mock Get-Process -ModuleName Synergy.TasksProcs -ParameterFilter { $Id -eq 7002 } -MockWith {
            $script:processRead++
            [pscustomobject]@{
                Id = 7002
                ProcessName = 'explorer'
                SessionId = if ($script:processRead -eq 1) { 8 } else { 7 }
                HasExited = $false
            }
        }
        Mock Start-Sleep -ModuleName Synergy.TasksProcs

        $result = Wait-SynergyExplorerShellRecovery -SessionId 7 -TimeoutSeconds 1

        $result.SessionId | Should -Be 7
        Should -Invoke Get-Process -ModuleName Synergy.TasksProcs -Times 2 -Exactly
    }
}

Describe 'Scheduled-task wrappers build the correct schtasks command' {
    BeforeEach {
        Mock Invoke-SynergyScheduledTaskCommand -ModuleName Synergy.TasksProcs
    }

    It '<Command> issues <Argv>' -ForEach @(
        @{ Command = 'Disable-SynergyScheduledTask'; Label = 'disable'; Argv = '/Change /TN \Microsoft\Windows\Defrag\ScheduledDefrag /DISABLE' }
        @{ Command = 'Enable-SynergyScheduledTask'; Label = 'enable'; Argv = '/Change /TN \Microsoft\Windows\Defrag\ScheduledDefrag /ENABLE' }
        @{ Command = 'Remove-SynergyScheduledTask'; Label = 'delete'; Argv = '/Delete /TN \Microsoft\Windows\Defrag\ScheduledDefrag /F' }
    ) {
        $script:expectedTaskCommand = @{ Label = $Label; Argv = $Argv }
        & $Command -Path '\Microsoft\Windows\Defrag\ScheduledDefrag'
        & $Command -Path '\Microsoft\Windows\Defrag\ScheduledDefrag' -IgnoreMissing

        foreach ($ignoreMissing in @($false, $true)) {
            $script:expectedTaskCommand.IgnoreMissing = $ignoreMissing
            Should -Invoke Invoke-SynergyScheduledTaskCommand -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
                $Path -eq '\Microsoft\Windows\Defrag\ScheduledDefrag' -and
                $OperationLabel -eq $script:expectedTaskCommand.Label -and
                ($Arguments -join ' ') -eq $script:expectedTaskCommand.Argv -and
                [bool]$IgnoreMissing -eq $script:expectedTaskCommand.IgnoreMissing
            }
        }
    }
}

Describe 'Invoke-SynergyScheduledTaskEntries' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.TasksProcs
        Mock Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs
        Mock Enable-SynergyScheduledTask -ModuleName Synergy.TasksProcs
    }

    It 'disables by default and enables on request, in declaration order' {
        Invoke-SynergyScheduledTaskEntries -Entries @(
            @{ Path = '\Microsoft\Windows\Test\First' }
            @{ Path = '\Microsoft\Windows\Test\Second'; Operation = 'Enable' }
            @{ Path = '\Microsoft\Windows\Test\Third'; Operation = 'Disable' }
        )

        Should -Invoke Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 2 -Exactly
        Should -Invoke Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '\Microsoft\Windows\Test\First' -and -not $IgnoreMissing
        }
        Should -Invoke Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '\Microsoft\Windows\Test\Third'
        }
        Should -Invoke Enable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '\Microsoft\Windows\Test\Second' -and -not $IgnoreMissing
        }
    }

    It 'rejects malformed entries before changing any task' -TestCases @(
        @{ Entry = @{ Operation = 'Disable' }; Message = '*has no Path*' }
        @{ Entry = @{ Path = ' ' }; Message = '*has no Path*' }
        @{ Entry = @{ Path = '\Some\Task'; Operation = 'Delete' }; Message = "*Unknown scheduled task operation 'Delete'*" }
    ) {
        { Invoke-SynergyScheduledTaskEntries -Entries @($Entry) } | Should -Throw $Message

        Should -Invoke Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 0 -Exactly
        Should -Invoke Enable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 0 -Exactly
    }

    It 'propagates a required change failure and stops at the failing entry' {
        Mock Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -ParameterFilter {
            $Path -ceq '\Microsoft\Windows\Test\Second'
        } -MockWith { throw 'schtasks failed for Second' }

        {
            Invoke-SynergyScheduledTaskEntries -Entries @(
                @{ Path = '\Microsoft\Windows\Test\First' }
                @{ Path = '\Microsoft\Windows\Test\Second' }
                @{ Path = '\Microsoft\Windows\Test\Third' }
            )
        } | Should -Throw '*schtasks failed for Second*'

        Should -Invoke Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '\Microsoft\Windows\Test\First'
        }
        Should -Invoke Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 0 -Exactly -ParameterFilter {
            $Path -ceq '\Microsoft\Windows\Test\Third'
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 0 -Exactly
    }

    It 'turns a failure into a warning and continues when the entry ignores errors' {
        Mock Enable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -MockWith { throw 'cannot enable' }

        Invoke-SynergyScheduledTaskEntries -Entries @(
            @{ Path = '\Microsoft\Windows\Test\First'; Operation = 'Enable'; IgnoreErrors = $true }
            @{ Operation = 'Disable'; IgnoreErrors = $true }
            @{ Path = '\Microsoft\Windows\Test\Third' }
        )

        Should -Invoke Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '\Microsoft\Windows\Test\Third'
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 2 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like 'Ignored scheduled task entry failure*'
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Message -like "*(task: '\Microsoft\Windows\Test\First')*cannot enable*"
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $Message -like "*(task: '<no path>')*has no Path*"
        }
    }

    It 'accepts an empty entry list' {
        { Invoke-SynergyScheduledTaskEntries -Entries @() } | Should -Not -Throw
        Should -Invoke Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs -Times 0 -Exactly
    }
}

Describe 'Root-scoped cleanup helpers' {
    It 'keeps TI root cleanup inside the explicitly requested Windows session' {
        Mock Get-Process -ModuleName Synergy.TasksProcs -MockWith {
            @(
                [pscustomobject]@{
                    Id = 100; Path = 'C:\Windows\SynergyModules\Tools\machine.exe'; SessionId = 0
                }
                [pscustomobject]@{
                    Id = 101; Path = 'C:\Windows\SynergyModules\Tools\user.exe'; SessionId = 7
                }
            )
        }
        Mock Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs
        Mock Wait-SynergyProcessExit -ModuleName Synergy.TasksProcs

        Stop-SynergyProcessUnderRoot -RootsLower @('c:\windows\synergymodules\') -SessionId 0

        Should -Invoke Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs -Times 1 -Exactly `
            -ParameterFilter { $Process.Id -eq 100 }
        Should -Invoke Invoke-SynergyProcessStop -ModuleName Synergy.TasksProcs -Times 0 -Exactly `
            -ParameterFilter { $Process.Id -eq 101 }
    }

    It 'stops only the scheduled tasks whose action runs under a root' {
        $synergyModules = Join-Path ([Environment]::GetFolderPath('Windows')) 'SynergyModules'
        $script:rootTasks = @(
            [pscustomobject]@{
                TaskName = 'Synergy tool'; TaskPath = '\'
                Actions  = @([pscustomobject]@{ Execute = "$synergyModules\Tools\tool.exe" })
            }
            [pscustomobject]@{
                TaskName = 'Lookalike'; TaskPath = '\Vendor\'
                Actions  = @([pscustomobject]@{ Execute = "${synergyModules}Old\tool.exe" })
            }
            [pscustomobject]@{
                TaskName = 'Elsewhere'; TaskPath = '\Vendor\'
                Actions  = @([pscustomobject]@{ Execute = 'C:\Program Files\Vendor\tool.exe' })
            }
        )
        Mock Get-ScheduledTask -ModuleName Synergy.TasksProcs -MockWith { $script:rootTasks }
        Mock Stop-ScheduledTask -ModuleName Synergy.TasksProcs
        Mock Invoke-SynergyBestEffortScheduledTaskEnd -ModuleName Synergy.TasksProcs

        Stop-SynergyScheduledTaskUnderRoot -RootsLower @("$synergyModules\".ToLowerInvariant())

        Should -Invoke Stop-ScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly
        Should -Invoke Stop-ScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $TaskName -ceq 'Synergy tool' -and $TaskPath -ceq '\'
        }
    }

    It 'stops a task whose quoted %windir% program lies under a root given in any case' {
        # Get-ScheduledTask returns the Command element of
        # SynergyModules\Other\Force Timer Resolution.xml as written, quotes included.
        Mock Get-ScheduledTask -ModuleName Synergy.TasksProcs -MockWith {
            @(
                [pscustomobject]@{
                    TaskName = 'Force Timer Resolution'; TaskPath = '\'
                    Actions  = @([pscustomobject]@{ Execute = '"%windir%\SynergyModules\Tools\SetTimerResolution.exe"' })
                }
                [pscustomobject]@{
                    TaskName = 'Elsewhere'; TaskPath = '\'
                    Actions  = @([pscustomobject]@{ Execute = '"C:\Program Files\Other\other.exe"' })
                }
            )
        }
        Mock Stop-ScheduledTask -ModuleName Synergy.TasksProcs
        Mock Invoke-SynergyBestEffortScheduledTaskEnd -ModuleName Synergy.TasksProcs

        $root = Join-Path -Path ([Environment]::GetFolderPath('Windows')) -ChildPath 'SynergyModules'
        Stop-SynergyScheduledTaskUnderRoot -RootsLower @($root.ToUpperInvariant()) -EndTaskName @()

        Should -Invoke Stop-ScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly
        Should -Invoke Stop-ScheduledTask -ModuleName Synergy.TasksProcs -Times 1 -Exactly -ParameterFilter {
            $TaskName -ceq 'Force Timer Resolution' -and $TaskPath -ceq '\'
        }
    }

    It 'skips a task whose program is a bare name, even from a current directory under the root' {
        $root = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Root')).FullName
        Mock Get-ScheduledTask -ModuleName Synergy.TasksProcs -MockWith {
            [pscustomobject]@{
                TaskName = 'Bare Name'; TaskPath = '\'
                Actions  = @([pscustomobject]@{ Execute = 'tool.exe' })
            }
        }
        Mock Stop-ScheduledTask -ModuleName Synergy.TasksProcs
        Mock Invoke-SynergyBestEffortScheduledTaskEnd -ModuleName Synergy.TasksProcs

        # Resolved against the current directory, the name would land under the root.
        $currentDirectory = [Environment]::CurrentDirectory
        try {
            [Environment]::CurrentDirectory = $root
            Stop-SynergyScheduledTaskUnderRoot -RootsLower @($root) -EndTaskName @()
        }
        finally {
            [Environment]::CurrentDirectory = $currentDirectory
        }

        Should -Invoke Stop-ScheduledTask -ModuleName Synergy.TasksProcs -Times 0 -Exactly
    }

    It 'ends a named fallback task and tolerates it disappearing first, under the engine Stop preference' {
        $argumentsLog = Join-Path $TestDrive 'schtasks-arguments.txt'
        $fakeSchtasks = Join-Path $TestDrive 'schtasks-race.cmd'
        Set-Content -LiteralPath $fakeSchtasks -Encoding Ascii -Value @(
            "@>>`"$argumentsLog`" echo %*"
            '@echo ERROR: The system cannot find the file specified. 1>&2'
            '@exit /b 1'
        )
        Mock Get-ScheduledTask -ModuleName Synergy.TasksProcs -MockWith { @() }
        Mock Get-SynergySchtasksPath -ModuleName Synergy.TasksProcs `
            -MockWith { $fakeSchtasks }

        # Native stderr becomes a terminating error under Stop unless the call guards it.
        {
            InModuleScope Synergy.TasksProcs {
                $ErrorActionPreference = 'Stop'
                Stop-SynergyScheduledTaskUnderRoot -RootsLower @('c:\windows\synergymodules\') `
                    -EndTaskName 'Force Timer Resolution'
            }
        } | Should -Not -Throw

        Get-Content -LiteralPath $argumentsLog |
            Should -BeExactly '/End /TN "Force Timer Resolution"'
    }
}
