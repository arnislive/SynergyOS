# Companion for the ToggleWindowsUpdates toggle: stops and disables the Windows Update
# services and tasks and sets the policies that block updates, or lifts them all. Its
# functions run in the silent TrustedInstaller broker when you choose a state from the menu
# and when an update replays the recorded state.

function Get-SynergyWindowsUpdateTaskPaths {
    return @(
        'Microsoft\Windows\WindowsUpdate\sih'
        'Microsoft\Windows\WindowsUpdate\sihboot'
        'Microsoft\Windows\UpdateOrchestrator\Schedule Scan'
        'Microsoft\Windows\UpdateOrchestrator\USO_UxBroker'
        'Microsoft\Windows\UpdateOrchestrator\Reboot'
    )
}

function Set-SynergyWindowsUpdateTaskState {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$Enabled
    )

    # The UpdateOrchestrator tasks refuse changes from Administrators and accept
    # SYSTEM, which is why this toggle runs as TrustedInstaller.
    Import-Module -Name ScheduledTasks -ErrorAction Stop
    $allTasks = @(Get-ScheduledTask -ErrorAction Stop)
    foreach ($taskPath in (Get-SynergyWindowsUpdateTaskPaths)) {
        $task = $allTasks | Where-Object {
            ([string]::Concat([string]$_.TaskPath, [string]$_.TaskName)).Trim([char]'\') -ieq $taskPath
        } | Select-Object -First 1
        if ($null -eq $task) {
            Write-Verbose "ToggleWindowsUpdates: optional scheduled task '$taskPath' is not present on this Windows build."
            continue
        }

        if ($Enabled) {
            Enable-ScheduledTask -InputObject $task -ErrorAction Stop | Out-Null
        }
        else {
            Disable-ScheduledTask -InputObject $task -ErrorAction Stop | Out-Null
        }
    }
}

function Disable-SynergyWindowsUpdates {
    param($Toggle)

    [void]$Toggle
    foreach ($serviceName in @('wuauserv', 'UsoSvc', 'WaaSMedicSvc')) {
        $service = Get-Service -Name $serviceName -ErrorAction Stop
        if ($service.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Stopped) {
            Stop-Service -Name $serviceName -Force -ErrorAction Stop
        }
        # The service manager holds the disabled startup type too (start= disabled),
        # so nothing starts the service again before Windows restarts; one it won't
        # change, such as a protected one, takes the registry's at the restart.
        Set-SynergyServiceStartup -Name $serviceName -StartupType 4
    }
    Set-SynergyWindowsUpdateTaskState -Enabled $false

    $wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    Set-SynergyRegistryValue -Path $wu -Name 'DisableWindowsUpdateAccess' -Type DWord -Data 1
    Set-SynergyRegistryValue -Path $wu -Name 'DoNotConnectToWindowsUpdateInternetLocations' -Type DWord -Data 1
    Set-SynergyRegistryValue -Path "$wu\AU" -Name 'NoAutoUpdate' -Type DWord -Data 1

    Import-SynergyModule -Name Synergy.Shell
    Set-SynergySettingsPageVisibility -Operation hide -Page windowsupdate
}

function Enable-SynergyWindowsUpdates {
    param($Toggle)

    [void]$Toggle
    # Lift the blocking policies first, so a failure later in the run can't leave
    # updates blocked, and the services start without them.
    $wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    Remove-SynergyRegistryValue -Path $wu -Name 'DisableWindowsUpdateAccess'
    Remove-SynergyRegistryValue -Path $wu -Name 'DoNotConnectToWindowsUpdateInternetLocations'
    Remove-SynergyRegistryValue -Path "$wu\AU" -Name 'NoAutoUpdate'

    Import-SynergyModule -Name Synergy.Shell
    Set-SynergySettingsPageVisibility -Operation unhide -Page windowsupdate

    foreach ($serviceName in @('wuauserv', 'UsoSvc', 'WaaSMedicSvc')) {
        # The service manager refuses to start a service it still holds as disabled
        # (error 1058) until Windows restarts, so Set-SynergyServiceStartup changes it
        # there too. A service it couldn't change is left for the restart, not
        # started; the helper's warning says so.
        $startup = Set-SynergyServiceStartup -Name $serviceName -StartupType 3 -PassThru
        $service = Get-Service -Name $serviceName -ErrorAction Stop
        if ($startup.ServiceManager -ceq 'Synced' -and $service.Status -eq [System.ServiceProcess.ServiceControllerStatus]::Stopped) {
            Start-Service -Name $serviceName -ErrorAction Stop
        }
    }
    Set-SynergyWindowsUpdateTaskState -Enabled $true
}
