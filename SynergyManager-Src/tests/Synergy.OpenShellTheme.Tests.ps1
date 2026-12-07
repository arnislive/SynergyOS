BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:helperPath = Join-Path $script:SynergyTestScriptsRoot 'Operations\OpenShell-ThemeTransaction.ps1'
    $script:downloadModulePath = Join-Path $script:SynergyTestModulesRoot 'Synergy.Download\Synergy.Download.psd1'
    # Install-OpenShellTheme.ps1 imports Synergy.Download and then dot-sources the
    # transaction helper into its own scope; the test loads both the same way.
    Import-Module -Name $script:downloadModulePath -Force
    . $script:helperPath
}

Describe 'Open-Shell theme transaction' {
    BeforeEach {
        Mock Test-SynergyProtectedExecutionAcl { $true }
        $caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:sourceDirectory = Join-Path $caseRoot 'source'
        $script:skinsDirectory = Join-Path $caseRoot 'skins'
        [void](New-Item -ItemType Directory -Path $script:sourceDirectory -Force)
        [void](New-Item -ItemType Directory -Path $script:skinsDirectory -Force)

        $script:expectedFiles = @()
        foreach ($definition in @(
                [pscustomobject]@{ Name = 'Theme.skin'; Bytes = [byte[]](1, 2, 3, 4) }
                [pscustomobject]@{ Name = 'Tiles.xml'; Bytes = [byte[]](5, 6, 7) }
            )) {
            $path = Join-Path $script:sourceDirectory $definition.Name
            [IO.File]::WriteAllBytes($path, $definition.Bytes)
            $script:expectedFiles += [pscustomobject]@{
                Name = $definition.Name
                Length = $definition.Bytes.Length
                Sha256 = Get-SynergyOpenShellThemeFileSha256 -Path $path
            }
        }
    }

    It 'publishes exact files and is idempotent' {
        1..2 | ForEach-Object {
            Invoke-SynergyOpenShellThemeFileTransaction `
                -SourceDirectory $sourceDirectory `
                -SkinsDirectory $skinsDirectory `
                -ExpectedFiles $expectedFiles
        }

        [IO.File]::ReadAllBytes((Join-Path $skinsDirectory 'Theme.skin')) |
            Should -Be ([byte[]](1, 2, 3, 4))
        [IO.File]::ReadAllBytes((Join-Path $skinsDirectory 'Tiles.xml')) |
            Should -Be ([byte[]](5, 6, 7))
        @(Get-ChildItem -LiteralPath $skinsDirectory -Force -Filter '*.synergy-*').Count |
            Should -Be 0
    }

    It 'atomically replaces protected existing theme files' {
        [IO.File]::WriteAllBytes((Join-Path $skinsDirectory 'Theme.skin'), [byte[]](9, 9))
        [IO.File]::WriteAllBytes((Join-Path $skinsDirectory 'Tiles.xml'), [byte[]](8, 8))

        Invoke-SynergyOpenShellThemeFileTransaction `
            -SourceDirectory $sourceDirectory `
            -SkinsDirectory $skinsDirectory `
            -ExpectedFiles $expectedFiles

        (Get-SynergyOpenShellThemeFileSha256 -Path (Join-Path $skinsDirectory 'Theme.skin')) |
            Should -BeExactly $expectedFiles[0].Sha256
        (Get-SynergyOpenShellThemeFileSha256 -Path (Join-Path $skinsDirectory 'Tiles.xml')) |
            Should -BeExactly $expectedFiles[1].Sha256
        @(Get-ChildItem -LiteralPath $skinsDirectory -Force -Filter '*.synergy-*').Count |
            Should -Be 0
    }

    It 'does not overwrite an existing file with untrusted ownership' {
        $target = Join-Path $skinsDirectory 'Theme.skin'
        $priorBytes = [byte[]](9, 8, 7)
        [IO.File]::WriteAllBytes($target, $priorBytes)
        Mock Test-SynergyProtectedExecutionAcl { $false }

        {
            Invoke-SynergyOpenShellThemeFileTransaction `
                -SourceDirectory $sourceDirectory `
                -SkinsDirectory $skinsDirectory `
                -ExpectedFiles $expectedFiles
        } | Should -Throw '*untrusted owner or writable principal*'

        [IO.File]::ReadAllBytes($target) | Should -Be $priorBytes
        (Test-Path -LiteralPath (Join-Path $skinsDirectory 'Tiles.xml')) | Should -BeFalse
        @(Get-ChildItem -LiteralPath $skinsDirectory -Force -Filter '*.synergy-*').Count |
            Should -Be 0
    }

    It 'restores earlier files when a later target cannot be published' {
        $target = Join-Path $skinsDirectory 'Theme.skin'
        $priorBytes = [byte[]](9, 8, 7, 6)
        [IO.File]::WriteAllBytes($target, $priorBytes)
        [void](New-Item -ItemType Directory -Path (Join-Path $skinsDirectory 'Tiles.xml'))

        {
            Invoke-SynergyOpenShellThemeFileTransaction `
                -SourceDirectory $sourceDirectory `
                -SkinsDirectory $skinsDirectory `
                -ExpectedFiles $expectedFiles
        } | Should -Throw '*failed and was rolled back*'

        [IO.File]::ReadAllBytes($target) | Should -Be $priorBytes
        (Test-Path -LiteralPath (Join-Path $skinsDirectory 'Tiles.xml') -PathType Container) |
            Should -BeTrue
        @(Get-ChildItem -LiteralPath $skinsDirectory -Force -Filter '*.synergy-*').Count |
            Should -Be 0
    }

    It 'rejects unexpected extracted content before publishing anything' {
        [IO.File]::WriteAllBytes(
            (Join-Path $sourceDirectory 'unexpected.bin'),
            [byte[]](1)
        )

        {
            Invoke-SynergyOpenShellThemeFileTransaction `
                -SourceDirectory $sourceDirectory `
                -SkinsDirectory $skinsDirectory `
                -ExpectedFiles $expectedFiles
        } | Should -Throw '*unexpected number of entries*'

        @(Get-ChildItem -LiteralPath $skinsDirectory -Force).Count | Should -Be 0
    }
}
