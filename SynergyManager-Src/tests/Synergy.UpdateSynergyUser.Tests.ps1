BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:PowerShell51 = Join-Path $PSHOME 'powershell.exe'
    $script:CurrentSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $script:SandboxSubKey = 'Software\SynergyRewriteTestUpdateSynergyUser'
    # What Invoke-SynergyInstallingUserSetup stamps for a reinstall of 0.6.0.
    $script:ReinstallStamp = '0.6.0+3f2504e0-4f89-41d3-9a0c-0305e82c3301'

    # Copies Update-SynergyUser.ps1 and the real bootstrap into a fixture tree with stub
    # modules that log each call. The entry's two Synergy keys are pointed at the sandbox,
    # so a run never touches this account's own Synergy markers.
    function New-UpdateUserFixture {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $scripts = Join-Path $root 'SynergyModules\Scripts'
        $sandbox = "HKCU:\$script:SandboxSubKey\$(Split-Path -Leaf $root)"
        $fixture = [pscustomobject]@{
            Entry        = Join-Path $scripts 'Entry\Update-SynergyUser.ps1'
            CallLog      = Join-Path $root 'calls.log'
            LocalAppData = Join-Path $root 'LocalAppData'
            Modules      = Join-Path $root 'SynergyModules'
            Inherited    = Join-Path $root 'inherited-modules'
            StateDocument = Join-Path $root 'state.json'
            MarkerPath   = "$sandbox\UserSetup"
            EligiblePath = "$sandbox\UpgradeUsers"
        }
        New-Item -ItemType Directory -Path (Join-Path $scripts 'Entry'), $fixture.LocalAppData -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:SynergyTestScriptsRoot 'Initialize-SynergyPowerShell.ps1') -Destination $scripts

        $entry = Get-Content -LiteralPath (Join-Path $script:SynergyTestScriptsRoot 'Entry\Update-SynergyUser.ps1') -Raw
        foreach ($pair in @(
                @("'HKCU:\SOFTWARE\SynergyOS\UserSetup'", "'$($fixture.MarkerPath)'"),
                @("'HKLM:\SOFTWARE\SynergyOS\UpgradeUsers'", "'$($fixture.EligiblePath)'"))) {
            if (-not $entry.Contains($pair[0])) { throw "Update-SynergyUser.ps1 no longer names $($pair[0])." }
            $entry = $entry.Replace($pair[0], $pair[1])
        }
        Set-Content -LiteralPath $fixture.Entry -Value $entry

        $stubs = @{
            'Synergy.Core'     = @'
Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value ('Join-Path:' + (Get-Command Join-Path).Source)
function Test-SynergySystem { $false }
function Test-SynergyAdmin { $false }
function Test-SynergyOption { param([string]$Name) $false }
function Get-SynergyContext {
    param([switch]$Refresh)
    [pscustomobject]@{ IsUpgrade = $false; IsInstallStateBacked = $true; TargetVersion = '0.6.0'; InstalledVersion = '0.5.0'; SynergyModulesPath = $env:SYNERGY_TEST_MODULES_PATH; StateDocumentPath = $env:SYNERGY_TEST_STATE_DOCUMENT }
}
'@
            'Synergy.Registry' = @'
function Initialize-SynergyRegistryIdentityContext {
    param([switch]$CurrentToken, [string]$ExpectedUserSid)
    Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value "Identity:$ExpectedUserSid"
}
'@
            'Synergy.Tweaks'   = @'
function Get-SynergyTweakManifest {
    param([string]$Path)
    Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value "Manifest:$Path"
    @{ Categories = @(@{ Name = 'privacy' }, @{ Name = 'qol' }) }
}
function Invoke-SynergyTweakCategory {
    param([string]$Name, [string]$RegistryScope, [switch]$RegistryOnly, $Context)
    Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value "Category:${Name}:$RegistryScope"
    Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value "From:${Name}:$($Context.FromVersion)"
}
'@
            'Synergy.Toggles'  = @'
function Invoke-SynergyToggleUserReapply { Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value 'ToggleReapply' }
'@
            'Synergy.Themes'   = @'
function Set-SynergyTheme { param([string]$Path) Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value "Theme:$Path" }
function Set-SynergyThemeMru { Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value 'ThemeMru' }
function Set-SynergyPersonalization { Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value 'Personalization' }
'@
            'Synergy.Shortcuts' = @'
function Remove-SynergyShortcut {
    param([string]$Path, [string]$TargetPath)
    Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value "RemoveShortcut:$Path|$TargetPath"
    return $false
}
function New-SynergyShortcut {
    param([string]$Source, [string]$Destination, [string]$Icon)
    Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value "NewShortcut:$Source|$Destination|$Icon"
}
'@
        }
        foreach ($module in $stubs.Keys) {
            $moduleRoot = Join-Path $scripts "Modules\$module"
            New-Item -ItemType Directory -Path $moduleRoot -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $moduleRoot "$module.psd1") -Value "@{ RootModule = '$module.psm1'; ModuleVersion = '1.0.0' }"
            Set-Content -LiteralPath (Join-Path $moduleRoot "$module.psm1") -Value $stubs[$module]
        }

        # A user module that exports two core cmdlet names, as an inherited logon
        # PSModulePath can carry.
        $shadowRoot = Join-Path $fixture.Inherited 'Shadow'
        New-Item -ItemType Directory -Path $shadowRoot -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $shadowRoot 'Shadow.psd1') -Value "@{ RootModule = 'Shadow.psm1'; ModuleVersion = '1.0.0'; FunctionsToExport = @('Split-Path', 'Join-Path') }"
        Set-Content -LiteralPath (Join-Path $shadowRoot 'Shadow.psm1') -Value @'
function Split-Path { [Console]::Out.WriteLine('SHADOWED'); throw 'A shadowing Split-Path ran.' }
function Join-Path { [Console]::Out.WriteLine('SHADOWED'); throw 'A shadowing Join-Path ran.' }
'@

        $null = New-Item -Path $fixture.MarkerPath -Force
        $null = New-Item -Path $fixture.EligiblePath -Force
        return $fixture
    }

    function Invoke-UpdateUserFixture {
        param($Fixture, [string[]]$Arguments = @())
        $saved = @{ PSModulePath = $env:PSModulePath; LOCALAPPDATA = $env:LOCALAPPDATA }
        $previousPreference = $ErrorActionPreference
        try {
            $env:PSModulePath = $Fixture.Inherited
            $env:LOCALAPPDATA = $Fixture.LocalAppData
            $env:SYNERGY_TEST_CALL_LOG = $Fixture.CallLog
            $env:SYNERGY_TEST_MODULES_PATH = $Fixture.Modules
            $env:SYNERGY_TEST_STATE_DOCUMENT = $Fixture.StateDocument
            $ErrorActionPreference = 'Continue'
            $output = & $script:PowerShell51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Fixture.Entry @Arguments 2>&1
            [pscustomobject]@{
                ExitCode = $LASTEXITCODE
                Output   = ($output | Out-String)
                Calls    = @(if (Test-Path -LiteralPath $Fixture.CallLog) { Get-Content -LiteralPath $Fixture.CallLog })
            }
        }
        finally {
            $env:PSModulePath = $saved.PSModulePath
            $env:LOCALAPPDATA = $saved.LOCALAPPDATA
            Remove-Item -Path Env:\SYNERGY_TEST_CALL_LOG, Env:\SYNERGY_TEST_MODULES_PATH, Env:\SYNERGY_TEST_STATE_DOCUMENT -ErrorAction SilentlyContinue
            $ErrorActionPreference = $previousPreference
        }
    }
}

AfterAll {
    Remove-Item -Path "HKCU:\$script:SandboxSubKey" -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'User upgrade entry' {
    It 'leaves the installing user''s categories to the install steps and keeps the other setup values' {
        $fixture = New-UpdateUserFixture
        Set-ItemProperty -LiteralPath $fixture.MarkerPath -Name $script:CurrentSid -Value 2 -Type DWord
        Set-ItemProperty -LiteralPath $fixture.MarkerPath -Name StartRefreshBoot -Value 'boot-stamp' -Type String

        $result = Invoke-UpdateUserFixture -Fixture $fixture -Arguments @('-ExpectedUserSid', $script:CurrentSid)

        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Calls | Should -Contain "Identity:$script:CurrentSid"
        $result.Calls | Should -Contain 'Personalization'
        $result.Calls | Should -Contain 'ThemeMru'
        @($result.Calls -like 'Theme:*') | Should -HaveCount 1
        @($result.Calls -like 'Theme:*') | Should -BeLike '*SynergyOS Default.theme'
        @($result.Calls -like 'RemoveShortcut:*') | Should -HaveCount 1
        @($result.Calls -like 'RemoveShortcut:*') | Should -BeLike '*Synergy.lnk*SynergyDesktop*'
        @($result.Calls -like 'NewShortcut:*') | Should -HaveCount 1
        @($result.Calls -like 'NewShortcut:*') | Should -BeLike '*Synergy Desktop.lnk*'
        $result.Calls | Should -Contain 'ToggleReapply'
        @($result.Calls -like 'Manifest:*') | Should -HaveCount 0
        @($result.Calls -like 'Category:*') | Should -HaveCount 0
        $marker = Get-ItemProperty -LiteralPath $fixture.MarkerPath
        $marker.UpgradeVersion | Should -BeExactly '0.6.0'
        $marker.($script:CurrentSid) | Should -Be 2
        $marker.StartRefreshBoot | Should -BeExactly 'boot-stamp'
    }

    It 'migrates every manifest category for an eligible account at logon' {
        $fixture = New-UpdateUserFixture
        Set-ItemProperty -LiteralPath $fixture.EligiblePath -Name $script:CurrentSid -Value '0.6.0' -Type String
        Set-ItemProperty -LiteralPath $fixture.MarkerPath -Name UpgradeVersion -Value '0.5.0' -Type String

        $result = Invoke-UpdateUserFixture -Fixture $fixture

        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Calls | Should -Contain "Manifest:$(Join-Path $fixture.Modules 'Scripts\Tweaks\tweaks.manifest.psd1')"
        @($result.Calls -like 'Category:*') | Should -Be @('Category:privacy:CurrentUser', 'Category:qol:CurrentUser')
        $result.Calls | Should -Contain 'Personalization'
        $result.Calls | Should -Contain 'ToggleReapply'
        (Get-ItemProperty -LiteralPath $fixture.MarkerPath).UpgradeVersion | Should -BeExactly '0.6.0'
    }

    It 'runs once at logon for a reinstall of the same version, and records its stamp' {
        $fixture = New-UpdateUserFixture
        Set-ItemProperty -LiteralPath $fixture.EligiblePath -Name $script:CurrentSid -Value $script:ReinstallStamp -Type String
        Set-ItemProperty -LiteralPath $fixture.MarkerPath -Name UpgradeVersion -Value '0.6.0' -Type String

        $result = Invoke-UpdateUserFixture -Fixture $fixture

        $result.ExitCode | Should -Be 0 -Because $result.Output
        @($result.Calls -like 'Category:*') | Should -Be @('Category:privacy:CurrentUser', 'Category:qol:CurrentUser')
        $result.Calls | Should -Contain 'ToggleReapply'
        (Get-ItemProperty -LiteralPath $fixture.MarkerPath).UpgradeVersion | Should -BeExactly $script:ReinstallStamp
    }

    It 'doesn''t run again at logon for the stamp it recorded' {
        $fixture = New-UpdateUserFixture
        Set-ItemProperty -LiteralPath $fixture.EligiblePath -Name $script:CurrentSid -Value $script:ReinstallStamp -Type String
        Set-ItemProperty -LiteralPath $fixture.MarkerPath -Name UpgradeVersion -Value $script:ReinstallStamp -Type String

        $result = Invoke-UpdateUserFixture -Fixture $fixture

        $result.ExitCode | Should -Be 0 -Because $result.Output
        @($result.Calls -like 'Category:*') | Should -HaveCount 0
        $result.Calls | Should -Not -Contain 'ToggleReapply'
    }

    It 'records the installing user''s own stamp, so its next logon doesn''t run again' {
        $fixture = New-UpdateUserFixture
        Set-ItemProperty -LiteralPath $fixture.EligiblePath -Name $script:CurrentSid -Value $script:ReinstallStamp -Type String
        Set-ItemProperty -LiteralPath $fixture.MarkerPath -Name UpgradeVersion -Value '0.6.0' -Type String

        $install = Invoke-UpdateUserFixture -Fixture $fixture -Arguments @('-ExpectedUserSid', $script:CurrentSid)
        Remove-Item -LiteralPath $fixture.CallLog
        $logon = Invoke-UpdateUserFixture -Fixture $fixture

        $install.ExitCode | Should -Be 0 -Because $install.Output
        $install.Calls | Should -Contain 'ToggleReapply'
        (Get-ItemProperty -LiteralPath $fixture.MarkerPath).UpgradeVersion | Should -BeExactly $script:ReinstallStamp
        $logon.ExitCode | Should -Be 0 -Because $logon.Output
        $logon.Calls | Should -Not -Contain 'ToggleReapply'
    }

    It 'gives the preference tweaks the version this account last had: <Case>' -ForEach @(
        @{ Case = 'its last update'; Marker = '0.5.0'; Stamp = '0.6.0'; History = @(); Expected = '0.5.0' }
        @{ Case = 'a reinstall after its update'; Marker = '0.6.0'; Stamp = '0.6.0+3f2504e0-4f89-41d3-9a0c-0305e82c3301'; History = @(); Expected = '0.6.0' }
        @{ Case = 'the PC''s version before this update'; Marker = $null; Stamp = '0.6.0'; History = @('0.4.1', '0.5.0', '0.6.0'); Expected = '0.5.0' }
        @{ Case = 'unknown'; Marker = $null; Stamp = '0.6.0'; History = @('0.6.0'); Expected = '' }
    ) {
        $fixture = New-UpdateUserFixture
        Set-ItemProperty -LiteralPath $fixture.EligiblePath -Name $script:CurrentSid -Value $Stamp -Type String
        if ($null -ne $Marker) {
            Set-ItemProperty -LiteralPath $fixture.MarkerPath -Name UpgradeVersion -Value $Marker -Type String
        }
        $document = [pscustomobject]@{ installedVersion = '0.6.0'; history = @($History | ForEach-Object { [pscustomobject]@{ version = $_; mode = 'Upgrade' } }) }
        Set-Content -LiteralPath $fixture.StateDocument -Value ($document | ConvertTo-Json -Depth 4)

        $result = Invoke-UpdateUserFixture -Fixture $fixture

        $result.ExitCode | Should -Be 0 -Because $result.Output
        @($result.Calls -like 'From:*') | Should -Be @("From:privacy:$Expected", "From:qol:$Expected")
    }

    It 'takes an eligibility value that isn''t text as the installed version' {
        $fixture = New-UpdateUserFixture
        Set-ItemProperty -LiteralPath $fixture.EligiblePath -Name $script:CurrentSid -Value 1 -Type DWord
        Set-ItemProperty -LiteralPath $fixture.MarkerPath -Name UpgradeVersion -Value '0.6.0' -Type String

        $result = Invoke-UpdateUserFixture -Fixture $fixture

        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Calls | Should -Not -Contain 'ToggleReapply'
    }

    It 'pins module resolution before a user module can shadow a core cmdlet' {
        $fixture = New-UpdateUserFixture
        $result = Invoke-UpdateUserFixture -Fixture $fixture -Arguments @('-ExpectedUserSid', $script:CurrentSid)

        $result.Output | Should -Not -Match 'SHADOWED'
        $result.Calls | Should -Contain 'Join-Path:Microsoft.PowerShell.Management'
    }
}

Describe 'SynergyUserUpgrade sign-in entry' {
    BeforeAll {
        $script:RegisterScript = Join-Path $script:SynergyTestScriptsRoot 'Tweaks\misc\register-user-upgrade.ps1'
        # Stand-ins for the install's own helpers, which the tweak engine provides.
        function Get-SynergyContext { [pscustomobject]@{ InteractiveUserSid = 'S-1-5-21-1-2-3-1001' } }
        function Set-SynergyRegistryValue { param($Path, $Name, $Type, $Data) $null = $Path, $Name, $Type, $Data }
        function Remove-SynergyRegistryValue { param($Path, $Name) $null = $Path, $Name }
        function Write-SynergyLog { param($Message) $null = $Message }
    }

    BeforeEach {
        Mock Set-SynergyRegistryValue {}
        Mock Remove-SynergyRegistryValue {}
        Mock Write-SynergyLog {}
    }

    It 'removes the entry when the installing account is the only one' {
        Mock Get-ChildItem {
            @('S-1-5-18', 'S-1-5-19', 'S-1-5-21-1-2-3-1001') | ForEach-Object { [pscustomobject]@{ PSChildName = $_ } }
        } -ParameterFilter { $LiteralPath -like '*\ProfileList' }

        & $script:RegisterScript

        Should -Invoke Remove-SynergyRegistryValue -Times 1 -Exactly -ParameterFilter {
            $Path -ceq 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -and $Name -ceq 'SynergyUserUpgrade'
        }
        Should -Invoke Set-SynergyRegistryValue -Times 0 -Exactly
    }

    It 'registers the entry when <Case> has an account too' -ForEach @(
        @{ Case = 'another local person'; Sid = 'S-1-5-21-1-2-3-1002' }
        @{ Case = 'a Microsoft Entra user'; Sid = 'S-1-12-1-4-5-6-7' }
    ) {
        Mock Get-ChildItem {
            @('S-1-5-18', 'S-1-5-21-1-2-3-1001', $Sid) | ForEach-Object { [pscustomobject]@{ PSChildName = $_ } }
        } -ParameterFilter { $LiteralPath -like '*\ProfileList' }

        & $script:RegisterScript

        Should -Invoke Set-SynergyRegistryValue -Times 1 -Exactly -ParameterFilter {
            $Name -ceq 'SynergyUserUpgrade' -and $Type -ceq 'ExpandString' -and
            $Data -like '"%windir%\System32\wscript.exe" "%windir%\SynergyModules\Scripts\Entry\Invoke-SynergyUserUpgradeHidden.vbs"'
        }
        Should -Invoke Remove-SynergyRegistryValue -Times 0 -Exactly
    }
}

Describe 'Set-SynergyUpgradeUserStamp' {
    BeforeAll {
        . (Join-Path $script:SynergyTestScriptsRoot 'Install\Tasks\Set-SynergyUpgradeUsers.ps1')
    }

    AfterAll {
        Microsoft.PowerShell.Management\Remove-Item -LiteralPath 'Function:\Set-SynergyUpgradeUserStamp' -ErrorAction SilentlyContinue
    }

    It 'stamps every person''s account in the profile list and drops the stamps an earlier install left' {
        $root = "HKCU:\$script:SandboxSubKey\Stamp-$([guid]::NewGuid().ToString('N'))"
        $profiles = "$root\ProfileList"
        foreach ($sid in 'S-1-5-18', 'S-1-5-21-1-2-3-1001', 'S-1-5-21-1-2-3-1001.bak', 'S-1-12-1-4-5-6-7') {
            New-Item -Path "$profiles\$sid" -Force | Out-Null
        }
        $eligible = "$root\UpgradeUsers"
        New-Item -Path $eligible -Force | Out-Null
        New-ItemProperty -LiteralPath $eligible -Name 'S-1-5-21-9-9-9-9' -Value '0.6.0' -PropertyType String | Out-Null

        Set-SynergyUpgradeUserStamp -Value $script:ReinstallStamp -Path $eligible -ProfileListPath $profiles

        $key = Get-Item -LiteralPath $eligible
        $names = @($key.GetValueNames())
        $names | Should -HaveCount 2
        foreach ($sid in 'S-1-5-21-1-2-3-1001', 'S-1-12-1-4-5-6-7') {
            $names | Should -Contain $sid
            $key.GetValueKind($sid) | Should -Be ([Microsoft.Win32.RegistryValueKind]::String)
            $key.GetValue($sid) | Should -BeExactly $script:ReinstallStamp
        }
    }
}

Describe 'Install-time stamps' {
    BeforeAll {
        $script:TransactionId = '3f2504e0-4f89-41d3-9a0c-0305e82c3301'

        # Copies the installing user's setup into a fixture tree whose Synergy.Core,
        # stamp helper and failure reader only log, so a run changes nothing here.
        function New-InstallingUserSetupFixture {
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $tasks = Join-Path $root 'Scripts\Install\Tasks'
            $core = Join-Path $root 'Scripts\Modules\Synergy.Core'
            $entry = Join-Path $root 'Scripts\Entry'
            New-Item -ItemType Directory -Path $tasks, $core, $entry -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $script:SynergyTestScriptsRoot 'Install\Tasks\Invoke-SynergyInstallingUserSetup.ps1') -Destination $tasks
            Set-Content -LiteralPath (Join-Path $tasks 'Get-SynergyUserFailureDetail.ps1') -Value 'function Get-SynergyUserFailureDetail { param($UserSid, $TranscriptPattern, $NotBefore) '''' }'
            Set-Content -LiteralPath (Join-Path $tasks 'Set-SynergyUpgradeUsers.ps1') -Value @'
function Set-SynergyUpgradeUserStamp {
    param([string]$Value)
    Add-Content -LiteralPath $env:SYNERGY_TEST_CALL_LOG -Value "Stamp:$Value"
}
'@
            foreach ($name in 'Update-SynergyUser.ps1', 'Initialize-NewUser.ps1') {
                Set-Content -LiteralPath (Join-Path $entry $name) -Value '# Stands in for the account setup entry.'
            }
            Set-Content -LiteralPath (Join-Path $core 'Synergy.Core.psd1') -Value "@{ RootModule = 'Synergy.Core.psm1'; ModuleVersion = '1.0.0' }"
            Set-Content -LiteralPath (Join-Path $core 'Synergy.Core.psm1') -Value @"
function Assert-SynergyPrivilege { param([switch]`$TrustedInstaller) }
function Get-SynergyContext {
    param([switch]`$Refresh)
    [pscustomobject]@{
        IsInstallStateBacked = `$true; IsUpgrade = `$env:SYNERGY_TEST_MODE -cne 'Fresh'
        Mode = `$env:SYNERGY_TEST_MODE; InteractiveUserSid = 'S-1-5-21-1000-2000-3000-1001'
        TargetVersion = '0.6.0'; TransactionId = '$script:TransactionId'
    }
}
function Invoke-SynergyAsUser {
    param(`$FilePath, `$Arguments, `$TimeoutSeconds)
    Add-Content -LiteralPath `$env:SYNERGY_TEST_CALL_LOG -Value "AsUser:`$Arguments"
    return 0
}
"@
            return [pscustomobject]@{ Script = Join-Path $tasks 'Invoke-SynergyInstallingUserSetup.ps1'; CallLog = Join-Path $root 'calls.log' }
        }

        function Invoke-InstallingUserSetupFixture {
            param($Fixture, [string]$Mode)
            $previousPreference = $ErrorActionPreference
            try {
                $env:SYNERGY_TEST_CALL_LOG = $Fixture.CallLog
                $env:SYNERGY_TEST_MODE = $Mode
                $ErrorActionPreference = 'Continue'
                $output = & $script:PowerShell51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Fixture.Script 2>&1
                [pscustomobject]@{
                    ExitCode = $LASTEXITCODE
                    Output   = ($output | Out-String)
                    Calls    = @(if (Test-Path -LiteralPath $Fixture.CallLog) { Get-Content -LiteralPath $Fixture.CallLog })
                }
            }
            finally {
                Remove-Item -Path Env:\SYNERGY_TEST_CALL_LOG, Env:\SYNERGY_TEST_MODE -ErrorAction SilentlyContinue
                $ErrorActionPreference = $previousPreference
            }
        }
    }

    It 'stamps every account with a reinstall''s version and transaction before setting the installing user up' {
        $result = Invoke-InstallingUserSetupFixture -Fixture (New-InstallingUserSetupFixture) -Mode 'Reapply'

        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Calls | Should -HaveCount 2
        $result.Calls[0] | Should -BeExactly "Stamp:0.6.0+$script:TransactionId"
        $result.Calls[1] | Should -BeLike 'AsUser:*\Entry\Update-SynergyUser.ps1*-ExpectedUserSid*'
    }

    It 'leaves the stamps to LegacyChoices on <Mode>' -ForEach @(
        @{ Mode = 'Upgrade' }
        @{ Mode = 'Rebase' }
        @{ Mode = 'Fresh' }
    ) {
        $result = Invoke-InstallingUserSetupFixture -Fixture (New-InstallingUserSetupFixture) -Mode $Mode

        $result.ExitCode | Should -Be 0 -Because $result.Output
        @($result.Calls -like 'Stamp:*') | Should -HaveCount 0
        @($result.Calls -like 'AsUser:*') | Should -HaveCount 1
    }

    It 'stamps an update with its version before LegacyChoices reads the old choices' {
        $path = Join-Path $script:SynergyTestScriptsRoot 'Install\Tasks\Import-SynergyLegacyChoices.ps1'
        $tokens = $null
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        $calls = @($ast.EndBlock.Statements | ForEach-Object {
                $_.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true)
            })
        $stamp = @($calls | Where-Object { $_.GetCommandName() -ceq 'Set-SynergyUpgradeUserStamp' })
        $import = @($calls | Where-Object { $_.GetCommandName() -ceq 'Import-SynergyLegacyChoices' })
        $helper = @($calls | Where-Object {
                $_.InvocationOperator -eq [Management.Automation.Language.TokenKind]::Dot -and $_.Extent.Text -like '*Set-SynergyUpgradeUsers.ps1*'
            })

        $stamp | Should -HaveCount 1
        $stamp[0].Extent.Text | Should -BeLike '*-Value*$context.TargetVersion*'
        $import | Should -HaveCount 1
        $stamp[0].Extent.StartOffset | Should -BeLessThan $import[0].Extent.StartOffset
        $helper | Should -HaveCount 1
        $ast.Extent.Text | Should -Not -Match 'SOFTWARE\\SynergyOS\\UpgradeUsers' -Because 'the stamp helper owns that key'
    }
}
