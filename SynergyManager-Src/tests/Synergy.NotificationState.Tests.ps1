BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:NotificationScriptPath = Join-Path -Path $script:SynergyTestScriptsRoot -ChildPath `
        'Install\Tasks\Set-NotificationState.ps1'
    $script:NotificationPolicyPath =
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\PushNotifications'

    function Get-SynergyInstallWorkRoot {
        return $script:SynergyNotificationTestWorkRoot
    }

    function Get-SynergyInstallState {
        return [pscustomobject]@{ status = 'Running' }
    }
}

AfterAll {
    Remove-Variable -Name SynergyNotificationTestWorkRoot -Scope Script -ErrorAction SilentlyContinue
    Remove-Variable -Name SynergyNotificationRegistryTestState -Scope Script -ErrorAction SilentlyContinue
}

Describe 'Temporary notification policy state' {
    BeforeEach {
        $script:SynergyNotificationTestWorkRoot = Join-Path -Path $TestDrive -ChildPath `
            ([Guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:SynergyNotificationTestWorkRoot -Force)
        $script:SynergyNotificationRegistryTestState = @{
            KeyExists   = $false
            ValueExists = $false
            Kind        = [Microsoft.Win32.RegistryValueKind]::DWord
            Value       = $null
            IgnoreWrite = $false
        }

        Mock Import-Module {}
        Mock Test-Path -ParameterFilter {
            $LiteralPath -eq $script:NotificationPolicyPath
        } -MockWith {
            return [bool]$script:SynergyNotificationRegistryTestState.KeyExists
        }
        Mock Get-Item -ParameterFilter {
            $LiteralPath -eq $script:NotificationPolicyPath
        } -MockWith {
            $key = [pscustomobject]@{}
            $key | Add-Member -MemberType ScriptMethod -Name GetValueNames -Value {
                if ($script:SynergyNotificationRegistryTestState.ValueExists) {
                    return @('NoToastApplicationNotification')
                }
                return @()
            }
            $key | Add-Member -MemberType ScriptMethod -Name GetValueKind -Value {
                return $script:SynergyNotificationRegistryTestState.Kind
            }
            $key | Add-Member -MemberType ScriptMethod -Name GetValue -Value {
                $defaultValue = $args[1]
                if (-not $script:SynergyNotificationRegistryTestState.ValueExists) {
                    return $DefaultValue
                }
                return $script:SynergyNotificationRegistryTestState.Value
            }
            return $key
        }
        Mock New-Item -ParameterFilter {
            $Path -eq $script:NotificationPolicyPath
        } -MockWith {
            $script:SynergyNotificationRegistryTestState.KeyExists = $true
        }
        Mock New-ItemProperty -ParameterFilter {
            $LiteralPath -eq $script:NotificationPolicyPath
        } -MockWith {
            if (-not $script:SynergyNotificationRegistryTestState.IgnoreWrite) {
                $script:SynergyNotificationRegistryTestState.KeyExists = $true
                $script:SynergyNotificationRegistryTestState.ValueExists = $true
                $script:SynergyNotificationRegistryTestState.Kind =
                    [Microsoft.Win32.RegistryValueKind]::DWord
                $script:SynergyNotificationRegistryTestState.Value = [int]$Value
            }
        }
        Mock Remove-ItemProperty -ParameterFilter {
            $LiteralPath -eq $script:NotificationPolicyPath
        } -MockWith {
            if (-not $script:SynergyNotificationRegistryTestState.IgnoreWrite) {
                $script:SynergyNotificationRegistryTestState.ValueExists = $false
                $script:SynergyNotificationRegistryTestState.Value = $null
            }
        }
    }

    It 'captures absence once and disables notifications' {
        . $script:NotificationScriptPath -Mode Disable

        $snapshotPath = Join-Path $script:SynergyNotificationTestWorkRoot 'notification.json'
        $snapshot = [IO.File]::ReadAllText($snapshotPath) | ConvertFrom-Json
        $snapshot.existed | Should -BeFalse
        $snapshot.value | Should -BeNullOrEmpty
        $script:SynergyNotificationRegistryTestState.Value | Should -Be 1

        $script:SynergyNotificationRegistryTestState.Value = 0
        . $script:NotificationScriptPath -Mode Disable
        $snapshot = [IO.File]::ReadAllText($snapshotPath) | ConvertFrom-Json
        $snapshot.existed | Should -BeFalse
        $script:SynergyNotificationRegistryTestState.Value | Should -Be 1
    }

    It 'restores the exact prior DWORD and removes the snapshot' {
        $script:SynergyNotificationRegistryTestState.KeyExists = $true
        $script:SynergyNotificationRegistryTestState.ValueExists = $true
        $script:SynergyNotificationRegistryTestState.Value = [int]::MinValue

        . $script:NotificationScriptPath -Mode Disable
        . $script:NotificationScriptPath -Mode Enable

        $script:SynergyNotificationRegistryTestState.ValueExists | Should -BeTrue
        $script:SynergyNotificationRegistryTestState.Value | Should -Be ([int]::MinValue)
        [IO.File]::Exists((Join-Path $script:SynergyNotificationTestWorkRoot 'notification.json')) |
            Should -BeFalse
    }

    It 'restores an absent value and tolerates a repeated restore' {
        . $script:NotificationScriptPath -Mode Disable
        . $script:NotificationScriptPath -Mode Enable
        . $script:NotificationScriptPath -Mode Enable

        $script:SynergyNotificationRegistryTestState.ValueExists | Should -BeFalse
        [IO.File]::Exists((Join-Path $script:SynergyNotificationTestWorkRoot 'notification.json')) |
            Should -BeFalse
    }

    It 'never recreates an existing policy key, which would drop its other values' {
        $script:SynergyNotificationRegistryTestState.KeyExists = $true

        . $script:NotificationScriptPath -Mode Disable
        . $script:NotificationScriptPath -Mode Enable

        Should -Invoke New-Item -Times 0 -Exactly -ParameterFilter { $Path -eq $script:NotificationPolicyPath }
    }

    It 'rejects a pre-existing non-DWORD policy without changing it' {
        $script:SynergyNotificationRegistryTestState.KeyExists = $true
        $script:SynergyNotificationRegistryTestState.ValueExists = $true
        $script:SynergyNotificationRegistryTestState.Kind =
            [Microsoft.Win32.RegistryValueKind]::String
        $script:SynergyNotificationRegistryTestState.Value = 'custom'

        { . $script:NotificationScriptPath -Mode Disable } | Should -Throw '*must be a DWORD*'
        $script:SynergyNotificationRegistryTestState.Value | Should -Be 'custom'
        [IO.File]::Exists((Join-Path $script:SynergyNotificationTestWorkRoot 'notification.json')) |
            Should -BeFalse
    }

    It 'keeps the snapshot when restoration does not verify' {
        $script:SynergyNotificationRegistryTestState.KeyExists = $true
        $script:SynergyNotificationRegistryTestState.ValueExists = $true
        $script:SynergyNotificationRegistryTestState.Value = 0
        . $script:NotificationScriptPath -Mode Disable
        $script:SynergyNotificationRegistryTestState.IgnoreWrite = $true

        { . $script:NotificationScriptPath -Mode Enable } |
            Should -Throw '*did not match the requested state*'
        [IO.File]::Exists((Join-Path $script:SynergyNotificationTestWorkRoot 'notification.json')) |
            Should -BeTrue
    }
}
