BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Registry\Synergy.Registry.psd1') -Force
    # The companions resolve these commands after Import-SynergyModule (mocked below); load
    # the real modules once so the mocks have a command to shadow inside Synergy.Toggles.
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Appx\Synergy.Appx.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Download\Synergy.Download.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force

    $togglesRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
    $script:copilot = Get-SynergyToggleDefinition -Name Copilot -TogglesRoot $togglesRoot
    $script:widgets = Get-SynergyToggleDefinition -Name Widgets -TogglesRoot $togglesRoot

    # Companions reach Operations scripts through $Toggle.OperationsPath only.
    $script:operationsPath = Join-Path $TestDrive 'Operations'
    New-Item -Path $script:operationsPath -ItemType Directory -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $script:operationsPath 'Remove-Edge.ps1') -Value '' -Encoding Ascii

    $script:fakeWinget = Join-Path $TestDrive 'winget.exe'
    Set-Content -LiteralPath $script:fakeWinget -Value '' -Encoding Ascii

    # Builds the $Toggle context the engine hands to a companion function.
    function New-ToggleContext {
        param(
            [Parameter(Mandatory = $true)][string]$Name,
            [Parameter(Mandatory = $true)][string]$State,
            [bool]$Silent = $true
        )

        return [pscustomobject]@{
            Name              = $Name
            State             = $State
            StateValue        = $null
            Silent            = $Silent
            JustContext       = $false
            NoExplorerRestart = $false
            ResetServices     = $false
            StateRoot         = 'HKCU:\Software\SynergyRewriteTest\Services'
            LauncherPath      = $null
            WinDir            = $env:SystemRoot
            SynergyModulesPath  = $TestDrive
            ScriptsPath       = (Join-Path $TestDrive 'Scripts')
            ModulesPath       = (Join-Path $TestDrive 'Scripts\Modules')
            OperationsPath    = $script:operationsPath
            WindowsBuild      = 26100
        }
    }

    # Runs one companion function exactly as the engine does (dot-sourced into the
    # module scope under strict mode), so module-scoped mocks apply to it.
    function Invoke-CompanionFunction {
        param(
            [Parameter(Mandatory = $true)]$Definition,
            [Parameter(Mandatory = $true)][string]$FunctionName,
            [Parameter(Mandatory = $true)]$Toggle
        )

        InModuleScope Synergy.Toggles {
            Invoke-SynergyToggleFunction -Definition $d -FunctionName $f -Toggle $t -Label 'test'
        } -Parameters @{ d = $Definition; f = $FunctionName; t = $Toggle }
    }

    function Find-RegistryEntry {
        param(
            [Parameter(Mandatory = $true)]$State,
            [Parameter(Mandatory = $true)][string]$Path,
            [Parameter(Mandatory = $true)][string]$Name
        )

        # The comma keeps a single matching hashtable wrapped as an array.
        return , @($State['Registry'] | Where-Object { $_.Path -ceq $Path -and $_.Name -ceq $Name })
    }
}

Describe 'Copilot toggle' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Import-SynergyModule -ModuleName Synergy.Toggles
        Mock Invoke-SynergyAppxRemovalPlan -ModuleName Synergy.Toggles
        Mock Set-SynergyRegistryValue -ModuleName Synergy.Toggles
        Mock Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
        Mock Get-ItemPropertyValue -ModuleName Synergy.Toggles
        Mock Get-SynergyTrustedWingetPath -ModuleName Synergy.Toggles { $script:fakeWinget }
        Mock Assert-SynergyTrustedWingetSource -ModuleName Synergy.Toggles
        $script:appInstalled = $false
        Mock Get-AppxPackage -ModuleName Synergy.Toggles { if ($script:appInstalled) { [pscustomobject]@{ Status = 'Ok' } } }
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles { $script:appInstalled = $true }
    }

    It 'splits Copilot work between the machine and the user' {
        $disable = $script:copilot.States['Disable']

        $policy = @(Find-RegistryEntry -State $disable `
            -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' -Name 'RemoveMicrosoftCopilotApp')
        $policy.Count | Should -Be 1
        $policy[0].Type | Should -BeExactly 'DWord'
        $policy[0].Data | Should -Be 1

        # Without this action, disabling Copilot would stop removing the app.
        $disable['MachineAction'] | Should -BeExactly 'Remove-SynergyCopilotApp'

        # The Store install must run as the user, so Enable keeps a separate user action.
        $enable = $script:copilot.States['Enable']
        $enable['MachineAction'] | Should -BeExactly 'Enable-SynergyCopilotMachine'
        $enable['UserAction'] | Should -BeExactly 'Enable-SynergyCopilotUser'
    }

    It 'removes only the Copilot app in the machine action and leaves registry work to the declarations' {
        $context = New-ToggleContext -Name 'Copilot' -State 'Disable'

        Invoke-CompanionFunction -Definition $script:copilot -FunctionName 'Remove-SynergyCopilotApp' -Toggle $context

        Should -Invoke Import-SynergyModule -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter { $Name -ceq 'Synergy.Appx' }
        Should -Invoke Invoke-SynergyAppxRemovalPlan -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Definition.Count -eq 1 -and
                $Definition[0].Name -ceq 'Microsoft.Copilot*' -and
                -not $Definition[0].IgnoreErrors
        }
        Should -Not -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles
        Should -Not -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
    }

    It 're-shows the taskbar button only on a legacy build with an affirmative marker' {
        Mock Get-ItemPropertyValue -ModuleName Synergy.Toggles { 1 }
        $context = New-ToggleContext -Name 'Copilot' -State 'Enable'
        $context.WindowsBuild = 22631

        Invoke-CompanionFunction -Definition $script:copilot -FunctionName 'Enable-SynergyCopilotUser' -Toggle $context

        Should -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Path -ceq 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -and
                $Name -ceq 'ShowCopilotButton' -and $Type -ceq 'DWord' -and $Data -eq 1
        }
        Should -Not -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles
        Should -Not -Invoke Get-SynergyTrustedWingetPath -ModuleName Synergy.Toggles
    }

    It 'installs the Store app only through the trusted msstore source' {
        Mock Get-ItemPropertyValue -ModuleName Synergy.Toggles { 0 }
        $context = New-ToggleContext -Name 'Copilot' -State 'Enable'

        Invoke-CompanionFunction -Definition $script:copilot -FunctionName 'Enable-SynergyCopilotUser' -Toggle $context

        Should -Invoke Import-SynergyModule -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter { $Name -ceq 'Synergy.Download' }
        Should -Invoke Assert-SynergyTrustedWingetSource -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $WingetPath -ceq $script:fakeWinget -and $Name -ceq 'msstore'
        }
        Should -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $FilePath -ceq $script:fakeWinget -and
                ($ArgumentList -join '|') -ceq
                    'install|--exact|--id|9NHT9RB2F4HD|--source|msstore|--uninstall-previous|--silent|--accept-source-agreements|--accept-package-agreements|--disable-interactivity' -and
                $AllowedExitCodes.Count -eq 1 -and $AllowedExitCodes[0] -eq 0
        }
        Should -Not -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles
        Should -Not -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
    }

    It 'installs the app on a legacy build when the taskbar marker is absent' {
        $context = New-ToggleContext -Name 'Copilot' -State 'Enable'
        $context.WindowsBuild = 22631

        Invoke-CompanionFunction -Definition $script:copilot -FunctionName 'Enable-SynergyCopilotUser' -Toggle $context

        Should -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Not -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles
    }

    It 'does not accept a successful installer exit without a healthy app' {
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles {}
        $context = New-ToggleContext -Name 'Copilot' -State 'Enable'
        { Invoke-CompanionFunction -Definition $script:copilot -FunctionName 'Enable-SynergyCopilotUser' -Toggle $context } | Should -Throw '*healthy*'
    }

    It 'leaves an already healthy app installed without running winget' {
        $script:appInstalled = $true
        $context = New-ToggleContext -Name 'Copilot' -State 'Enable'
        Invoke-CompanionFunction -Definition $script:copilot -FunctionName 'Enable-SynergyCopilotUser' -Toggle $context
        Should -Not -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles
    }

    It 'propagates Store installation failure without applying a partial user state' {
        Mock Get-ItemPropertyValue -ModuleName Synergy.Toggles { 0 }
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles { throw 'simulated winget failure' }
        $context = New-ToggleContext -Name 'Copilot' -State 'Enable'

        { Invoke-CompanionFunction -Definition $script:copilot -FunctionName 'Enable-SynergyCopilotUser' -Toggle $context } |
            Should -Throw '*simulated winget failure*'

        Should -Not -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles
        Should -Not -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like "*Copilot*Enable-SynergyCopilotUser*simulated winget failure*"
        }
    }
}

Describe 'Widgets toggle' {
    BeforeEach {
        Mock Set-SynergyMachineDwordPolicy -ModuleName Synergy.Toggles
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Write-SynergyNote -ModuleName Synergy.Toggles
        Mock Write-SynergyStep -ModuleName Synergy.Toggles
        Mock Set-SynergyRegistryValue -ModuleName Synergy.Toggles
        Mock Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $true }
        Mock Start-Process -ModuleName Synergy.Toggles
        # Pin the Edge check so every host takes the branch a test asks for.
        $script:edgeInstalled = $true
        Mock Test-Path -ModuleName Synergy.Toggles { $script:edgeInstalled } -ParameterFilter {
            $LiteralPath -like '*\Microsoft\Edge\Application\msedge.exe'
        }
        $script:expectedPowerShell = [IO.Path]::Combine(
            $env:SystemRoot,
            'System32\WindowsPowerShell\v1.0\powershell.exe'
        )
        $script:expectedHelper = Join-Path $script:operationsPath 'Remove-Edge.ps1'
    }

    It 'enables Widgets through local policy and removes the supplemental restrictions' {
        $script:widgets.States['Enable']['MachineAction'] | Should -BeExactly 'Enable-SynergyWidgetsMachine'
        $context = New-ToggleContext -Name 'Widgets' -State 'Enable' -Silent $true

        Invoke-CompanionFunction -Definition $script:widgets -FunctionName 'Enable-SynergyWidgetsMachine' -Toggle $context

        Should -Invoke Set-SynergyMachineDwordPolicy -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Path -ceq 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -and
                $Name -ceq 'AllowNewsAndInterests' -and $Data -eq 1
        }
        foreach ($valueName in 'DisableWidgetsOnLockScreen', 'DisableWidgetsBoard') {
            Should -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
                $Path -ceq 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -and $Name -ceq $valueName
            }
        }
        Should -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 2 -Exactly -ParameterFilter {
            $AllowOsProtected
        }
        Should -Not -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles
        Should -Not -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles
        Should -Not -Invoke Start-Process -ModuleName Synergy.Toggles
    }

    It 'only updates WebView2 through the bundled helper when Edge is installed' {
        $context = New-ToggleContext -Name 'Widgets' -State 'Enable' -Silent $false

        Invoke-CompanionFunction -Definition $script:widgets -FunctionName 'Enable-SynergyWidgetsMachine' -Toggle $context

        # Proves the pinned check above decided the branch, not this host's Edge.
        Should -Invoke Test-Path -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $LiteralPath -like '*\Microsoft\Edge\Application\msedge.exe'
        }
        Should -Not -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles
        Should -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $FilePath -ceq $script:expectedPowerShell -and
                $ArgumentList -contains '-InstallWebView' -and
                $ArgumentList -notcontains '-InstallEdge' -and
                $ArgumentList[([array]::IndexOf($ArgumentList, '-File') + 1)] -ceq $script:expectedHelper -and
                $AllowedExitCodes.Count -eq 1 -and $AllowedExitCodes[0] -eq 0
        }
        Should -Invoke Set-SynergyMachineDwordPolicy -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 2 -Exactly
        Should -Not -Invoke Start-Process -ModuleName Synergy.Toggles
    }

    It 'installs Edge with WebView2 before the policies when Edge is missing and the user agrees' {
        $script:edgeInstalled = $false
        $context = New-ToggleContext -Name 'Widgets' -State 'Enable' -Silent $false

        Invoke-CompanionFunction -Definition $script:widgets -FunctionName 'Enable-SynergyWidgetsMachine' -Toggle $context

        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $FilePath -ceq $script:expectedPowerShell -and
                $ArgumentList -contains '-InstallWebView' -and
                $ArgumentList -contains '-InstallEdge'
        }
        Should -Invoke Set-SynergyMachineDwordPolicy -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 2 -Exactly
    }

    It 'leaves Widgets disabled when the Edge install is declined' {
        $script:edgeInstalled = $false
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $false }
        $context = New-ToggleContext -Name 'Widgets' -State 'Enable' -Silent $false

        { Invoke-CompanionFunction -Definition $script:widgets -FunctionName 'Enable-SynergyWidgetsMachine' -Toggle $context } |
            Should -Throw '*declined*'

        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Not -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles
        Should -Not -Invoke Set-SynergyMachineDwordPolicy -ModuleName Synergy.Toggles
        Should -Not -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
    }

    It 'leaves the policies untouched when the Edge helper fails' {
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles { throw 'simulated Edge helper failure' }
        $context = New-ToggleContext -Name 'Widgets' -State 'Enable' -Silent $false

        { Invoke-CompanionFunction -Definition $script:widgets -FunctionName 'Enable-SynergyWidgetsMachine' -Toggle $context } |
            Should -Throw '*simulated Edge helper failure*'

        Should -Not -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
        Should -Not -Invoke Set-SynergyMachineDwordPolicy -ModuleName Synergy.Toggles
        Should -Not -Invoke Start-Process -ModuleName Synergy.Toggles
    }
}
