BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')

    # Lift Add-SynergyPath out of the task, which edits the machine PATH when it runs.
    $taskPath = Join-Path $script:SynergyTestScriptsRoot 'Install\Tasks\Initialize-SynergyPath.ps1'
    $ast = [Management.Automation.Language.Parser]::ParseFile($taskPath, [ref]$null, [ref]$null)
    $definition = $ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Add-SynergyPath'
        }, $true)
    . ([scriptblock]::Create($definition.Extent.Text))

    $script:pathSubKey = "Software\SynergyMachinePathTest\$([guid]::NewGuid().ToString('N'))"

    function Set-TestPathValue {
        param([string]$Value, [Microsoft.Win32.RegistryValueKind]$Kind)
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:pathSubKey)
        try { $key.SetValue('Path', $Value, $Kind) }
        finally { $key.Dispose() }
    }

    function Get-TestPathValue {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:pathSubKey)
        try {
            [pscustomobject]@{
                Value = $key.GetValue('Path', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                Kind  = $key.GetValueKind('Path')
            }
        }
        finally { $key.Dispose() }
    }
}

AfterAll {
    Remove-Item -LiteralPath 'HKCU:\Software\SynergyMachinePathTest' -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Machine PATH entries' {
    BeforeEach {
        $script:synergyPaths = @(
            (New-Item -Path (Join-Path $TestDrive 'SynergyModules') -ItemType Directory -Force).FullName
            (New-Item -Path (Join-Path $TestDrive 'SynergyModules\Tools') -ItemType Directory -Force).FullName
        )
    }

    It 'appends the Synergy entries and leaves every existing entry unexpanded' {
        $existing = '%SystemRoot%\system32;%SystemRoot%;C:\Windows;C:\WINDOWS;%JAVA_HOME%\bin'
        Set-TestPathValue -Value $existing -Kind ExpandString

        Add-SynergyPath -Paths $script:synergyPaths -Hive CurrentUser -SubKey $script:pathSubKey

        $path = Get-TestPathValue
        $path.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::ExpandString)
        $path.Value | Should -BeExactly ((@($existing) + $script:synergyPaths) -join ';')
    }

    It 'adds nothing an existing entry already names, and makes a REG_SZ value expandable again' {
        $env:SYNERGY_MACHINE_PATH_TEST = $TestDrive
        try {
            $existing = "%SYNERGY_MACHINE_PATH_TEST%\synergymodules\;$($script:synergyPaths[1].ToUpperInvariant())"
            Set-TestPathValue -Value $existing -Kind String

            Add-SynergyPath -Paths $script:synergyPaths -Hive CurrentUser -SubKey $script:pathSubKey

            $path = Get-TestPathValue
            $path.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::ExpandString)
            $path.Value | Should -BeExactly $existing
        }
        finally { Remove-Item -LiteralPath Env:\SYNERGY_MACHINE_PATH_TEST -ErrorAction SilentlyContinue }
    }
}
