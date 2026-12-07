BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $modulesRoot = Join-Path $repoRoot 'package\Executables\SynergyModules\Scripts\Modules'

    Import-Module (Join-Path $modulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $modulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force

    $script:commandProcessor = [IO.Path]::Combine(
        [Environment]::GetFolderPath('System'),
        'cmd.exe'
    )
}

Describe 'Invoke-SynergyToggleNativeCommand' {
    It 'returns output and process details for an allowed exit code' {
        $result = Invoke-SynergyToggleNativeCommand `
            -FilePath $script:commandProcessor `
            -ArgumentList ([string[]]@('/d', '/c', 'echo synergy-native-ok')) `
            -AllowedExitCodes ([int[]]@(0)) `
            -PassThru

        $result.FilePath | Should -BeExactly $script:commandProcessor
        $result.ExitCode | Should -Be 0
        ($result.Output -join "`n").Trim() | Should -BeExactly 'synergy-native-ok'
    }

    It 'accepts an explicitly allowed nonzero exit even when stderr is written under Stop' {
        $previousPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Stop'
            $result = Invoke-SynergyToggleNativeCommand `
                -FilePath $script:commandProcessor `
                -ArgumentList ([string[]]@(
                        '/d'
                        '/c'
                        'echo expected-absence 1>&2 & exit /b 37'
                    )) `
                -AllowedExitCodes ([int[]]@(37)) `
                -PassThru
        }
        finally {
            $ErrorActionPreference = $previousPreference
        }

        $result.ExitCode | Should -Be 37
        ($result.Output -join "`n") | Should -Match 'expected-absence'
    }

    It 'throws with native diagnostics when the exit code is not allowed' {
        {
            Invoke-SynergyToggleNativeCommand `
                -FilePath $script:commandProcessor `
                -ArgumentList ([string[]]@(
                        '/d'
                        '/c'
                        'echo native-failure & exit /b 37'
                    )) `
                -AllowedExitCodes ([int[]]@(0, 1))
        } | Should -Throw '*exited with code 37*allowed exit codes: 0, 1*native-failure*'
    }

    It 'rejects unsafe paths and ambiguous exit-code contracts before invocation' {
        {
            Invoke-SynergyToggleNativeCommand `
                -FilePath 'cmd.exe' `
                -ArgumentList ([string[]]@()) `
                -AllowedExitCodes ([int[]]@(0))
        } | Should -Throw '*must be fully qualified*'

        {
            Invoke-SynergyToggleNativeCommand `
                -FilePath (Join-Path $TestDrive 'missing.exe') `
                -ArgumentList ([string[]]@()) `
                -AllowedExitCodes ([int[]]@(0))
        } | Should -Throw '*does not exist*'

        {
            Invoke-SynergyToggleNativeCommand `
                -FilePath $script:commandProcessor `
                -ArgumentList ([string[]]@()) `
                -AllowedExitCodes ([int[]]@(0, 0))
        } | Should -Throw '*duplicate exit code 0*'
    }
}

Describe 'Remove-SynergyToggleBcdValue' {
    BeforeEach {
        $script:bcdOutput = @(
            'Global Settings'
            '---------------'
            'identifier              {globalsettings}'
            'locale                  en-US'
            'advancedoptions         Yes'
            'custom:16000067         Yes'
        )
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles { $script:bcdOutput } -ParameterFilter {
            $ArgumentList[0] -eq '/enum'
        }
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles {} -ParameterFilter {
            $ArgumentList[0] -eq '/deletevalue'
        }
    }

    It 'deletes <Element> when bcdedit lists it' -ForEach @(
        @{ Element = 'advancedoptions' }
        @{ Element = 'custom:16000067' }
    ) {
        InModuleScope Synergy.Toggles {
            Remove-SynergyToggleBcdValue -WinDir 'C:\Windows' -Identifier '{globalsettings}' -Element $e
        } -Parameters @{ e = $Element }

        Should -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $ArgumentList[0] -eq '/deletevalue' -and
            ($ArgumentList -join '|') -ceq "/deletevalue|{globalsettings}|$Element" -and
            $FilePath -ceq 'C:\Windows\System32\bcdedit.exe' -and
            ($AllowedExitCodes -join ',') -ceq '0'
        }
    }

    # /deletevalue fails for an element that isn't set, and a prefix isn't the element.
    It 'leaves <Element> alone when bcdedit does not list it' -ForEach @(
        @{ Element = 'optionsedit' }
        @{ Element = 'advanced' }
        @{ Element = 'custom:16000069' }
    ) {
        InModuleScope Synergy.Toggles {
            Remove-SynergyToggleBcdValue -WinDir 'C:\Windows' -Identifier '{globalsettings}' -Element $e
        } -Parameters @{ e = $Element }

        Should -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -Times 0 -Exactly -ParameterFilter {
            $ArgumentList[0] -eq '/deletevalue'
        }
        Should -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $ArgumentList[0] -eq '/enum'
        }
    }
}
