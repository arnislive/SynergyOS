BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $modulesRoot = Join-Path -Path $PSScriptRoot -ChildPath '..\package\Executables\SynergyModules\Scripts\Modules'
    function New-SynergyTestNanaZipBundle {
        param(
            [Parameter(Mandatory = $true)][string]$Path,
            [string]$Name = '40174MouriNaruto.NanaZip',
            [string]$Publisher = 'CN=E310A153-74A9-4D81-800B-857A8D58408A',
            [string]$Version = '6.5.1767.0'
        )

        Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
        $file = [IO.File]::Open($Path, [IO.FileMode]::CreateNew)
        $archive = New-Object IO.Compression.ZipArchive(
            $file,
            [IO.Compression.ZipArchiveMode]::Create,
            $false
        )
        try {
            $entry = $archive.CreateEntry('AppxMetadata/AppxBundleManifest.xml')
            $entryStream = $entry.Open()
            $writer = New-Object IO.StreamWriter(
                $entryStream,
                (New-Object Text.UTF8Encoding($false))
            )
            try {
                $writer.Write(
                    '<?xml version="1.0" encoding="utf-8"?>' +
                    '<Bundle xmlns="http://schemas.microsoft.com/appx/2013/bundle">' +
                    '<Identity Name="' + $Name + '" Publisher="' + $Publisher +
                    '" Version="' + $Version + '" />' +
                    '</Bundle>'
                )
            }
            finally {
                $writer.Dispose()
                $entryStream.Dispose()
            }
        }
        finally {
            $archive.Dispose()
            $file.Dispose()
        }
    }

    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Software\Synergy.Software.psd1') -Force
    # The download failures the tests build are System.Net.Http types.
    Add-Type -AssemblyName System.Net.Http
}

Describe 'Official archive-app mirrors' {
    It 'downloads each pinned NanaZip asset from its SourceForge mirror when GitHub fails' {
        $temp = Join-Path -Path $TestDrive -ChildPath 'nanazip-pinned-mirror'
        New-Item -Path $temp -ItemType Directory | Out-Null
        InModuleScope Synergy.Software -Parameters @{ Temp = $temp } {
            param($Temp)
            $assets = @(Get-SynergyPinnedNanaZipReleaseAssets)
            $assets.Count | Should -Be 2
            $tag = [string]$assets[0].Tag
            foreach ($asset in $assets) {
                $asset.Sha256 | Should -Match '^[0-9a-f]{64}$'
                $asset.Size | Should -BeGreaterThan 0
            }
            $commands = [pscustomobject]@{
                GetProvisionedPackage = {
                    [pscustomobject]@{ DisplayName = '40174MouriNaruto.NanaZip'; Version = $tag }
                }.GetNewClosure()
                AddProvisionedPackage = { }
            }
            # Keeps the test off the network if a GitHub API lookup is reintroduced.
            Mock Invoke-SynergyGitHubApiJson { throw 'GitHub is unavailable' }
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Assert-SynergyNanaZipBundleIdentity
            Mock Write-SynergyLog
            Mock Invoke-SynergyPinnedDownload {
                if ($Uri.Host -eq 'github.com') { throw 'HTTP 403' }
                $Destination
            }

            Install-SynergyNanaZip -TempDir $Temp -Assets $assets -DismCommands $commands | Should -BeTrue

            Should -Invoke Invoke-SynergyPinnedDownload -Times 4 -Exactly
            foreach ($asset in $assets) {
                foreach ($expectedUri in @(
                        "https://github.com/M2Team/NanaZip/releases/download/$tag/$($asset.Name)"
                        "https://downloads.sourceforge.net/project/nanazip/$tag/$($asset.Name)"
                    )) {
                    Should -Invoke Invoke-SynergyPinnedDownload -Times 1 -Exactly -ParameterFilter {
                        $Uri.AbsoluteUri -ceq $expectedUri -and
                        $Sha256 -ceq $asset.Sha256 -and
                        $ExpectedBytes -eq $asset.Size
                    }
                }
            }
        }
    }
}

Describe 'Archive download failover' {
    It 'uses only GitHub when the first verified download succeeds' {
        InModuleScope Synergy.Software -Parameters @{ Destination = (Join-Path $TestDrive 'success.exe') } {
            Mock Write-SynergyLog {}
            Mock Invoke-SynergyPinnedDownload { $Destination }
            Invoke-SynergyArchiveDownload -Uris @('https://github.com/a', 'https://downloads.sourceforge.net/a') -Destination $Destination -Sha256 ('a' * 64) -ExpectedBytes 42 | Should -Be $Destination
            Should -Invoke Invoke-SynergyPinnedDownload -Times 1 -Exactly -ParameterFilter { $Uri.Host -eq 'github.com' }
        }
    }

    It 'tries the mirror with identical verification after GitHub fails' {
        InModuleScope Synergy.Software -Parameters @{ Destination = (Join-Path $TestDrive 'fallback.exe') } {
            Mock Write-SynergyLog {}
            Mock Invoke-SynergyPinnedDownload {
                if ($Uri.Host -eq 'github.com') { throw 'HTTP 403' }
                $Destination
            }
            Invoke-SynergyArchiveDownload -Uris @('https://github.com/a', 'https://downloads.sourceforge.net/a') -Destination $Destination -Sha256 ('a' * 64) -ExpectedBytes 42 | Should -Be $Destination
            Should -Invoke Invoke-SynergyPinnedDownload -Times 2 -Exactly -ParameterFilter { $Sha256 -eq ('a' * 64) -and $ExpectedBytes -eq 42 -and $MaximumSeconds -eq 60 }
            Should -Invoke Invoke-SynergyPinnedDownload -Times 1 -Exactly -ParameterFilter { $Uri.Host -eq 'downloads.sourceforge.net' }
        }
    }

    It 'reports both sources when neither passes verification' {
        InModuleScope Synergy.Software -Parameters @{ Destination = (Join-Path $TestDrive 'failure.exe') } {
            Mock Write-SynergyLog {}
            Mock Invoke-SynergyPinnedDownload { throw 'SHA-256 mismatch' }
            { Invoke-SynergyArchiveDownload -Uris @('https://github.com/a', 'https://downloads.sourceforge.net/a') -Destination $Destination -Sha256 ('a' * 64) -ExpectedBytes 42 } | Should -Throw '*github.com*sourceforge.net*'
        }
    }

    It 'gives each source a limit that grows with the asset size' {
        InModuleScope Synergy.Software -Parameters @{ Destination = (Join-Path $TestDrive 'bundle.msixbundle') } {
            Mock Write-SynergyLog {}
            Mock Invoke-SynergyPinnedDownload { $Destination }
            Invoke-SynergyArchiveDownload -Uris @('https://github.com/a') -Destination $Destination -Sha256 ('a' * 64) -ExpectedBytes 11931446 | Should -Be $Destination
            Should -Invoke Invoke-SynergyPinnedDownload -Times 1 -Exactly -ParameterFilter { $MaximumSeconds -eq 365 }
        }
    }

    It 'names the time limit when a source is too slow' {
        InModuleScope Synergy.Software -Parameters @{ Destination = (Join-Path $TestDrive 'slow.msixbundle') } {
            Mock Write-SynergyLog {}
            Mock Invoke-SynergyPinnedDownload {
                # The shape the shared HTTP reader throws when its deadline cancels a read.
                $deadline = New-Object Threading.CancellationTokenSource
                $deadline.Cancel()
                [Threading.Tasks.Task]::Delay(1000, $deadline.Token).GetAwaiter().GetResult()
            }
            { Invoke-SynergyArchiveDownload -Uris @('https://github.com/a', 'https://downloads.sourceforge.net/a') -Destination $Destination -Sha256 ('a' * 64) -ExpectedBytes 11931446 } |
                Should -Throw "*github.com/a : the download didn't finish within its 365-second limit.*sourceforge.net/a : the download didn't finish*"
        }
    }
}

Describe 'Visual C++ v14 prerequisite detection' {
    BeforeEach {
        InModuleScope Synergy.Software {
            Mock Write-SynergyLog {}
            Mock Get-Item { [pscustomobject]@{ VersionInfo = [pscustomobject]@{ ProductVersion = '14.44.35211.0' } } }
            Mock Get-ItemProperty { throw 'No runtime registration' }
        }
    }

    It 'accepts an installed equal or newer <Architecture> runtime <Version>' -TestCases @(
        @{ Architecture = 'x64'; Version = 'v14.51.36247.0' }
        @{ Architecture = 'x86'; Version = 'v14.51.36231.0' }
        @{ Architecture = 'x64'; Version = 'v14.44.35211.0' }
    ) {
        param($Architecture, $Version)
        InModuleScope Synergy.Software -Parameters @{ Architecture = $Architecture; Version = $Version } {
            Mock Get-ItemProperty { [pscustomobject]@{ Installed = 1; Version = $Version } } -ParameterFilter {
                $LiteralPath -eq "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Wow6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\$Architecture"
            }
            Test-SynergyVisualCppRuntimeCurrent -Architecture $Architecture -InstallerPath 'fixture.exe' | Should -BeTrue
        }
    }

    It 'does not skip for an older, malformed, unrelated, or uninstalled runtime (<Version>, <Installed>)' -TestCases @(
        @{ Version = 'v14.43.34808.0'; Installed = 1 }
        @{ Version = 'invalid'; Installed = 1 }
        @{ Version = 'v15.0.0.0'; Installed = 1 }
        @{ Version = 'v14.51.36247.0'; Installed = 0 }
    ) {
        param($Version, $Installed)
        InModuleScope Synergy.Software -Parameters @{ Version = $Version; Installed = $Installed } {
            Mock Get-ItemProperty { [pscustomobject]@{ Installed = $Installed; Version = $Version } }
            Test-SynergyVisualCppRuntimeCurrent -Architecture x64 -InstallerPath 'fixture.exe' | Should -BeFalse
        }
    }

    It 'does not use x64 registration to satisfy x86' {
        InModuleScope Synergy.Software {
            Mock Get-ItemProperty { [pscustomobject]@{ Installed = 1; Version = 'v14.51.36247.0' } } -ParameterFilter { $LiteralPath -like '*\x64' }
            Test-SynergyVisualCppRuntimeCurrent -Architecture x86 -InstallerPath 'fixture.exe' | Should -BeFalse
        }
    }

    It 'falls back to installation when registration is missing or unreadable' {
        InModuleScope Synergy.Software {
            Test-SynergyVisualCppRuntimeCurrent -Architecture x64 -InstallerPath 'fixture.exe' | Should -BeFalse
        }
    }

    It 'falls back to installation when package metadata cannot be parsed' {
        InModuleScope Synergy.Software {
            Mock Get-Item { [pscustomobject]@{ VersionInfo = [pscustomobject]@{ ProductVersion = '' } } }
            Test-SynergyVisualCppRuntimeCurrent -Architecture x64 -InstallerPath 'fixture.exe' | Should -BeFalse
        }
    }
}

Describe 'Select-SynergyCbsPackage' {
    It 'matches CABs by pattern and architecture' {
        InModuleScope Synergy.Software {
            $candidates = @(
                'C:\Packages\Z-Atlas-NoTelemetry-Package-arm64-1.cab'
                'C:\Packages\Z-Atlas-NoTelemetry-Package-amd64-1.cab'
                'C:\Packages\Z-Atlas-NoDefender-Package-arm64-1.cab'
                'C:\Packages\Z-Atlas-NoDefender-Package-amd64-1.cab'
            )
            $patterns = @('*Z-Atlas-NoDefender-Package*', '*Z-Atlas-NoTelemetry-Package*')

            $result = Select-SynergyCbsPackage -Candidates $candidates -Patterns $patterns -Architecture 'amd64' -SingleUsePatterns

            $result.Matched | Should -Be @(
                'C:\Packages\Z-Atlas-NoTelemetry-Package-amd64-1.cab'
                'C:\Packages\Z-Atlas-NoDefender-Package-amd64-1.cab'
            )
            @($result.UnmatchedPatterns).Count | Should -Be 0
        }
    }

    It 'reports patterns that matched nothing for <Architecture>' -TestCases @(
        @{ Architecture = 'arm64'; Matched = @('C:\Packages\Z-Atlas-NoDefender-Package-arm64-1.cab'); Unmatched = @('*Z-Atlas-NoTelemetry-Package*') }
        @{ Architecture = 'amd64'; Matched = @(); Unmatched = @('*Z-Atlas-NoDefender-Package*', '*Z-Atlas-NoTelemetry-Package*') }
    ) {
        $result = InModuleScope Synergy.Software -Parameters @{ Architecture = $Architecture } {
            Select-SynergyCbsPackage -Candidates @('C:\Packages\Z-Atlas-NoDefender-Package-arm64-1.cab') `
                -Patterns @('*Z-Atlas-NoDefender-Package*', '*Z-Atlas-NoTelemetry-Package*') `
                -Architecture $Architecture -SingleUsePatterns
        }

        @($result.Matched) -join ',' | Should -BeExactly ($Matched -join ',')
        @($result.UnmatchedPatterns) -join ',' | Should -BeExactly ($Unmatched -join ',')
    }

    It 'consumes each pattern on its first match with -SingleUsePatterns (CAB install semantics)' {
        InModuleScope Synergy.Software {
            $candidates = @(
                'C:\Packages\Z-Atlas-NoDefender-Package-amd64-2.cab'
                'C:\Packages\Z-Atlas-NoDefender-Package-amd64-1.cab'
            )

            $result = Select-SynergyCbsPackage -Candidates $candidates -Patterns @('*Z-Atlas-NoDefender-Package*') -Architecture 'amd64' -SingleUsePatterns

            $result.Matched | Should -Be @('C:\Packages\Z-Atlas-NoDefender-Package-amd64-2.cab')
        }
    }

    It 'lets one pattern match multiple candidates without -SingleUsePatterns (uninstall semantics)' {
        InModuleScope Synergy.Software {
            $candidates = @(
                'Z-Atlas-NoDefender-Package~amd64~~1.0.0.0'
                'Z-Atlas-NoDefender-Package~amd64~~2.0.0.0'
            )

            $result = Select-SynergyCbsPackage -Candidates $candidates -Patterns @('*Z-Atlas-NoDefender-Package*') -Architecture 'amd64'

            @($result.Matched).Count | Should -Be 2
            @($result.UnmatchedPatterns).Count | Should -Be 0
        }
    }
}

Describe 'Get-SynergySoftwareComponentMap' {
    It 'maps every Install-SynergySoftware component to an existing installer function' {
        InModuleScope Synergy.Software {
            $map = Get-SynergySoftwareComponentMap
            $components = (Get-Command -Name Install-SynergySoftware).Parameters['Component'].Attributes |
                Where-Object { $_ -is [Management.Automation.ValidateSetAttribute] } |
                ForEach-Object { $_.ValidValues }

            @($map.Keys | Sort-Object) | Should -Be @($components | Sort-Object)
            foreach ($function in $map.Values) {
                Get-Command -Name $function -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
            }
        }
    }
}

Describe 'Test-SynergySoftwareArm64' {
    It 'recognizes exactly one native <SystemType> computer-system result' -TestCases @(
        @{ SystemType = 'ARM64-based PC'; Expected = $true }
        @{ SystemType = 'x64-based PC'; Expected = $false }
    ) {
        InModuleScope Synergy.Software -Parameters @{ SystemType = $SystemType; Expected = $Expected } {
            Mock Get-CimInstance {
                [pscustomobject]@{ SystemType = $SystemType }
            }

            Test-SynergySoftwareArm64 | Should -Be $Expected
            Should -Invoke Get-CimInstance -Times 1 -Exactly -ParameterFilter {
                $ClassName -ceq 'Win32_ComputerSystem' -and $ErrorAction -eq 'Stop'
            }
        }
    }

    It 'fails closed for an unknown or empty native architecture value' {
        InModuleScope Synergy.Software {
            Mock Get-CimInstance {
                [pscustomobject]@{ SystemType = 'Unknown' }
            }
            { Test-SynergySoftwareArm64 } | Should -Throw -ExpectedMessage '*Unsupported or unreadable*'

            Mock Get-CimInstance {
                [pscustomobject]@{ SystemType = $null }
            }
            { Test-SynergySoftwareArm64 } | Should -Throw -ExpectedMessage '*Unsupported or unreadable*'
        }
    }
}

Describe 'Get-SynergyCbsArchitecture' {
    It 'uses the exact module architecture authority for <Expected> CBS packages' -TestCases @(
        @{ IsArm64 = $true; Expected = 'arm64' }
        @{ IsArm64 = $false; Expected = 'amd64' }
    ) {
        InModuleScope Synergy.Software -Parameters @{ IsArm64 = $IsArm64; Expected = $Expected } {
            Mock Test-SynergySoftwareArm64 { $IsArm64 }

            Get-SynergyCbsArchitecture | Should -BeExactly $Expected
            Should -Invoke Test-SynergySoftwareArm64 -Times 1 -Exactly
        }
    }
}

Describe 'Install-SynergySoftware' {
    It 'returns false when protected staging cleanup fails instead of reporting success' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $stage = Join-Path -Path $Root -ChildPath 'cleanup-failure'
            New-Item -Path $stage -ItemType Directory | Out-Null
            Mock Assert-SynergyPrivilege
            Mock New-SynergyProtectedStagingDirectory { $stage }
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Install-SynergyBraveBrowser
            Mock Remove-Item -ParameterFilter { $LiteralPath -eq $stage } -MockWith {
                throw 'simulated cleanup failure'
            }
            Mock Write-SynergyLog

            Install-SynergySoftware -Component Brave | Should -BeFalse
            Test-Path -LiteralPath $stage | Should -BeTrue
            Should -Invoke Write-SynergyLog -Times 1 -ParameterFilter {
                $Level -eq 'Warning' -and $Message -like '*staging cleanup failed*'
            }
        }
    }

    It 'retains staging when installer process-tree containment is unconfirmed' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $stage = Join-Path -Path $Root -ChildPath 'unconfirmed-containment'
            New-Item -Path $stage -ItemType Directory | Out-Null
            Mock Assert-SynergyPrivilege
            Mock New-SynergyProtectedStagingDirectory { $stage }
            Mock Install-SynergyBraveBrowser { throw 'simulated containment failure' }
            Mock Test-SynergyContainedProcessContainmentUnconfirmed { $true }
            Mock Remove-Item
            Mock Write-SynergyLog

            Install-SynergySoftware -Component Brave | Should -BeFalse
            Test-Path -LiteralPath $stage | Should -BeTrue
            Should -Invoke Remove-Item -Times 0 -ParameterFilter { $LiteralPath -eq $stage }
            Should -Invoke Write-SynergyLog -Times 1 -ParameterFilter {
                $Level -eq 'Warning' -and $Message -like '*staging was retained*'
            }
        }
    }

    It 'returns exactly one Boolean even when a component writes pipeline output' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $stage = Join-Path -Path $Root -ChildPath 'single-boolean-outcome'
            New-Item -Path $stage -ItemType Directory | Out-Null
            Mock Assert-SynergyPrivilege
            Mock New-SynergyProtectedStagingDirectory { $stage }
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Install-SynergyBraveBrowser { 'component diagnostic output' }
            Mock Write-SynergyLog

            $result = @(Install-SynergySoftware -Component Brave)

            $result.Count | Should -Be 1
            $result[0].GetType().FullName | Should -BeExactly 'System.Boolean'
            $result[0] | Should -BeTrue
        }
    }
}

Describe 'Assert-SynergyFileHash' {
    It 'passes when the file hash matches the expected SHA256' {
        $file = Join-Path -Path $TestDrive -ChildPath 'download.bin'
        Set-Content -LiteralPath $file -Value 'synergy test payload' -NoNewline
        $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash

        InModuleScope Synergy.Software -Parameters @{ Path = $file; Hash = $hash } {
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            { Assert-SynergyFileHash -Path $Path -ExpectedSha256 $Hash -Description 'test file' } | Should -Not -Throw
        }
    }

    It 'throws a refusal when the file hash does not match' {
        $file = Join-Path -Path $TestDrive -ChildPath 'download.bin'
        Set-Content -LiteralPath $file -Value 'synergy test payload' -NoNewline

        InModuleScope Synergy.Software -Parameters @{ Path = $file } {
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            $wrongHash = 'deadbeef' * 8
            { Assert-SynergyFileHash -Path $Path -ExpectedSha256 $wrongHash -Description 'test file' } |
                Should -Throw -ExpectedMessage '*Refusing*'
        }
    }
}

Describe 'Assert-SynergyFileSignature' {
    It 'passes for a valid signature whose quoted subject CN matches the expected publisher' {
        InModuleScope Synergy.Software {
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Get-AuthenticodeSignature {
                [pscustomobject]@{
                    Status            = [System.Management.Automation.SignatureStatus]::Valid
                    SignerCertificate = [pscustomobject]@{ Subject = 'CN="Brave Software, Inc.", O="Brave Software, Inc.", L=San Francisco, S=California, C=US' }
                }
            }

            { Assert-SynergyFileSignature -Path 'C:\fake\installer.exe' -ExpectedSubjectCn 'Brave Software, Inc.' -Description 'Brave' } | Should -Not -Throw
        }
    }

    It 'throws a refusal when the signature status is not valid' {
        InModuleScope Synergy.Software {
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Get-AuthenticodeSignature {
                [pscustomobject]@{
                    Status            = [System.Management.Automation.SignatureStatus]::HashMismatch
                    SignerCertificate = [pscustomobject]@{ Subject = 'CN="Brave Software, Inc.", O="Brave Software, Inc.", L=San Francisco, S=California, C=US' }
                }
            }

            { Assert-SynergyFileSignature -Path 'C:\fake\installer.exe' -ExpectedSubjectCn 'Brave Software, Inc.' -Description 'Brave' } |
                Should -Throw -ExpectedMessage '*Refusing*'
        }
    }

    It 'throws a refusal when the signature is valid but signed by another publisher' {
        InModuleScope Synergy.Software {
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Get-AuthenticodeSignature {
                [pscustomobject]@{
                    Status            = [System.Management.Automation.SignatureStatus]::Valid
                    SignerCertificate = [pscustomobject]@{ Subject = 'CN=Evil Corp, O=Evil Corp, C=US' }
                }
            }

            { Assert-SynergyFileSignature -Path 'C:\fake\installer.exe' -ExpectedSubjectCn 'Brave Software, Inc.' -Description 'Brave' } |
                Should -Throw -ExpectedMessage '*Refusing*'
        }
    }

}

Describe 'Get-SynergySoftwarePickerItem' {
    It 'offers <Offered> on build <Build>' -TestCases @(
        @{ Build = 22631; Offered = 'StartIsBack.StartAllBack'; Hidden = 'StartIsBack.StartIsBack' }
        @{ Build = 19045; Offered = 'StartIsBack.StartIsBack'; Hidden = 'StartIsBack.StartAllBack' }
    ) {
        $items = InModuleScope Synergy.Software -Parameters @{ Build = $Build } {
            Get-SynergySoftwarePickerItem -WindowsBuild $Build
        }

        @($items | Where-Object { $_.Package -eq $Offered }).Count | Should -Be 1
        @($items | Where-Object { $_.Package -eq $Hidden }).Count | Should -Be 0
    }

    It 'gives every build <Build> entry a name and a unique id and source that the installer accepts' -TestCases @(
        @{ Build = 22631 }
        @{ Build = 19045 }
    ) {
        InModuleScope Synergy.Software -Parameters @{ Build = $Build } {
            param($Build)
            $items = @(Get-SynergySoftwarePickerItem -WindowsBuild $Build)
            # Check against the install boundary's own parameter validation.
            $parameters = (Get-Command -Name Invoke-SynergySoftwarePickerPackageInstall).Parameters
            $pattern = @($parameters['PackageId'].Attributes |
                    Where-Object { $_ -is [Management.Automation.ValidatePatternAttribute] })
            $sources = @($parameters['Source'].Attributes |
                    Where-Object { $_ -is [Management.Automation.ValidateSetAttribute] })
            $pattern.Count | Should -Be 1
            $sources.Count | Should -Be 1

            $items.Count | Should -BeGreaterThan 0
            foreach ($item in $items) {
                $item.Text | Should -Not -BeNullOrEmpty
                [regex]::IsMatch($item.Package, $pattern[0].RegexPattern, $pattern[0].Options) |
                    Should -BeTrue -Because "'$($item.Package)' must pass the PackageId validation"
                $item.Source -cin $sources[0].ValidValues |
                    Should -BeTrue -Because "'$($item.Package)' must use an accepted source"
            }
            @($items.Package | Sort-Object -Unique).Count | Should -Be $items.Count
        }
    }
}

Describe 'Invoke-SynergySoftwarePickerPackageBatch' {
    It 'attempts every selected package and returns an aggregate failure record' {
        InModuleScope Synergy.Software {
            Mock Invoke-SynergySoftwarePickerPackageInstall {
                if ($PackageId -ceq 'Vendor.Broken') {
                    throw 'fixture install failed'
                }
            }
            Mock Write-SynergyWarning
            $catalog = @(
                [pscustomobject]@{ Package = 'Vendor.First'; Source = 'winget' }
                [pscustomobject]@{ Package = 'Vendor.Broken'; Source = 'winget' }
                [pscustomobject]@{ Package = 'Vendor.Last'; Source = 'msstore' }
            )

            $failures = @(Invoke-SynergySoftwarePickerPackageBatch `
                    -PackageId @('Vendor.First', 'Vendor.Broken', 'Vendor.Last') `
                    -Catalog $catalog)

            Should -Invoke Invoke-SynergySoftwarePickerPackageInstall -Times 3 -Exactly
            Should -Invoke Write-SynergyWarning -Times 1 -Exactly
            $failures.Count | Should -Be 1
            $failures[0].PackageId | Should -BeExactly 'Vendor.Broken'
            $failures[0].Message | Should -BeExactly 'fixture install failed'
        }
    }

    It 'reports missing catalog entries without skipping later packages' {
        InModuleScope Synergy.Software {
            Mock Invoke-SynergySoftwarePickerPackageInstall
            Mock Write-SynergyWarning
            $catalog = @(
                [pscustomobject]@{ Package = 'Vendor.Present'; Source = 'winget' }
            )

            $failures = @(Invoke-SynergySoftwarePickerPackageBatch `
                    -PackageId @('Vendor.Missing', 'Vendor.Present') `
                    -Catalog $catalog)

            Should -Invoke Invoke-SynergySoftwarePickerPackageInstall -Times 1 -Exactly `
                -ParameterFilter { $PackageId -ceq 'Vendor.Present' }
            $failures.Count | Should -Be 1
            $failures[0].PackageId | Should -BeExactly 'Vendor.Missing'
        }
    }
}

Describe 'Invoke-SynergySoftwarePickerPackageInstall' {
    BeforeEach {
        $script:fakeWinget = Join-Path -Path $TestDrive -ChildPath 'winget.cmd'
        Mock Get-SynergyTrustedWingetPath -ModuleName Synergy.Software { $script:fakeWinget }
        Mock Assert-SynergyTrustedWingetSource -ModuleName Synergy.Software
        Mock Write-SynergyNote -ModuleName Synergy.Software
    }

    It 'accepts an installed package that has no applicable upgrade and keeps WinGet output off the pipeline' {
        Set-Content -LiteralPath $script:fakeWinget -Encoding Ascii -Value @(
            '@echo No available upgrade found.'
            '@exit /b -1978335189'
        )

        $output = @(InModuleScope Synergy.Software {
                Invoke-SynergySoftwarePickerPackageInstall -PackageId 'Notepad++.Notepad++' -Source winget
            })

        $output.Count | Should -Be 0
        Should -Invoke Write-SynergyNote -ModuleName Synergy.Software -Times 1 -Exactly -ParameterFilter {
            $Text -like "'Notepad++.Notepad++' is already installed*"
        }
    }

    It 'reports any other WinGet exit code in hexadecimal' {
        Set-Content -LiteralPath $script:fakeWinget -Encoding Ascii -Value '@exit /b -1978335212'

        InModuleScope Synergy.Software {
            { Invoke-SynergySoftwarePickerPackageInstall -PackageId 'Valve.Steam' -Source winget } |
                Should -Throw "*'Valve.Steam' from 'winget' with exit code 0x8A150014."
        }
        Should -Invoke Write-SynergyNote -ModuleName Synergy.Software -Times 0
    }
}

Describe 'CBS Safe Mode retry fallback' {
    It 'arms the compact retry with the verified package paths' {
        InModuleScope Synergy.Software {
            Mock Enable-SynergyCbsRetry {}
            Register-SynergyCbsFailureFallback -RetryPackages @(
                [pscustomobject]@{ Path = 'C:\Packages\one.cab'; Sha256 = ('A' * 64) }
                [pscustomobject]@{ Path = 'C:\Packages\two.cab'; Sha256 = ('B' * 64) }
            )
            Should -Invoke Enable-SynergyCbsRetry -Times 1 -Exactly -ParameterFilter {
                @($Packages).Count -eq 2 -and
                $Packages[0] -ceq 'C:\Packages\one.cab' -and
                $Packages[1] -ceq 'C:\Packages\two.cab'
            }
        }
    }

    It 'tells the user that the Safe Mode retry is armed and how to run it' {
        InModuleScope Synergy.Software {
            Mock Assert-SynergyPrivilege {}
            Mock Initialize-SynergyCbsEnvironment {}
            Mock Write-Host {}
            Mock Enable-SynergyCbsRetry {}
            Mock Install-SynergyCbsCab {
                [pscustomobject]@{
                    Path = $CabPath; Success = $false; RetryEligible = $true
                    Sha256 = ('A' * 64); FailureKind = 'Servicing'
                }
            }
            { Install-SynergyCbsPackage -Packages @('C:\Packages\one.cab') -PackagesPath 'C:\Packages' `
                    -LiteralPaths -NonInteractive } |
                Should -Throw '*one.cab.*Safe Mode with Command Prompt*Invoke-SynergyCbsRetry.cmd*'
            Should -Invoke Enable-SynergyCbsRetry -Times 1 -Exactly
        }
    }

    It 'arms no retry when servicing refuses a signature, and says what to do instead' {
        InModuleScope Synergy.Software {
            Mock Assert-SynergyPrivilege {}
            Mock Initialize-SynergyCbsEnvironment {}
            Mock Write-Host {}
            Mock Enable-SynergyCbsRetry {}
            Mock Install-SynergyCbsCab {
                if ($CabPath -like '*one.cab') {
                    return [pscustomobject]@{
                        Path = $CabPath; Success = $false; RetryEligible = $false
                        Sha256 = ('A' * 64); FailureKind = 'Trust'; HResult = 0x80092004
                    }
                }
                [pscustomobject]@{
                    Path = $CabPath; Success = $false; RetryEligible = $true
                    Sha256 = ('B' * 64); FailureKind = 'Servicing'; HResult = 0x800F0922
                }
            }
            { Install-SynergyCbsPackage -Packages @('C:\Packages\one.cab', 'C:\Packages\two.cab') `
                    -PackagesPath 'C:\Packages' -LiteralPaths -NonInteractive } |
                Should -Throw "*one.cab (0x80092004).*doesn't change that*RestoreHealth*repair-install Windows*"
            Should -Invoke Enable-SynergyCbsRetry -Times 0 -Exactly
        }
    }

    It 'reports a refused signature to the interactive installer with no retry to offer' {
        InModuleScope Synergy.Software {
            Mock Assert-SynergyPrivilege {}
            Mock Initialize-SynergyCbsEnvironment {}
            Mock Write-Host {}
            Mock Enable-SynergyCbsRetry {}
            Mock Install-SynergyCbsCab {
                [pscustomobject]@{
                    Path = $CabPath; Success = $false; RetryEligible = $false
                    Sha256 = ('A' * 64); FailureKind = 'Trust'; HResult = 0x800B0109
                }
            }
            $result = Install-SynergyCbsPackage -Packages @('C:\Packages\one.cab') -PackagesPath 'C:\Packages' -LiteralPaths
            @($result.FailedPackages) | Should -Be @('C:\Packages\one.cab')
            @($result.RetryPackages).Count | Should -Be 0
            $result.TrustInstruction | Should -BeLike '*one.cab (0x800B0109)*'
            Should -Invoke Enable-SynergyCbsRetry -Times 0 -Exactly
        }
    }
}

Describe 'CBS servicing failures' {
    It 'treats <Code> as a refused signature: <Trust>' -TestCases @(
        @{ Code = '0x80092004'; Trust = $true }
        @{ Code = '0x800B0100'; Trust = $true }
        @{ Code = '0x800B0109'; Trust = $true }
        @{ Code = '0x800B0111'; Trust = $true }
        @{ Code = '0x800B0004'; Trust = $true }
        @{ Code = '0x80096010'; Trust = $true }
        @{ Code = '0x800F0922'; Trust = $false }
        @{ Code = '0x80070005'; Trust = $false }
        @{ Code = '0x800B0200'; Trust = $false }
        @{ Code = '0x00000000'; Trust = $false }
    ) {
        InModuleScope Synergy.Software -Parameters @{ Code = $Code; Trust = $Trust } {
            Test-SynergyCbsTrustFailure -HResult ([Convert]::ToInt32($Code.Substring(2), 16)) | Should -Be $Trust
        }
    }

    It 'reads the HRESULT from the COMException the DISM cmdlets throw' {
        InModuleScope Synergy.Software {
            $record = try {
                throw [Runtime.InteropServices.COMException]::new('A permanent package cannot be uninstalled.', 0x800F0825)
            }
            catch { $_ }
            Get-SynergyCbsFailureHResult -ErrorRecord $record | Should -Be 0x800F0825
        }
    }

    It 'reads the HRESULT from a localised message when no COMException carries it' {
        InModuleScope Synergy.Software {
            $record = try { throw 'Fehler bei Add-WindowsPackage. Fehlercode = 0x80092004' } catch { $_ }
            Get-SynergyCbsFailureHResult -ErrorRecord $record | Should -Be 0x80092004
            $none = try { throw 'Something else failed.' } catch { $_ }
            Get-SynergyCbsFailureHResult -ErrorRecord $none | Should -Be 0
        }
    }

    It 'classifies a refused signature as <Kind> and logs the test root key and CBS.log' -TestCases @(
        @{ Code = 0x80092004; Kind = 'Trust'; Retry = $false }
        @{ Code = 0x800F0922; Kind = 'Servicing'; Retry = $true }
    ) {
        InModuleScope Synergy.Software -Parameters @{ Code = $Code; Kind = $Kind; Retry = $Retry } {
            Mock Write-Host {}
            Mock Write-SynergyLog {}
            Mock Assert-SynergyCbsHash { 'A' * 64 }
            Mock Assert-SynergyCbsCertificate {}
            Mock Get-SynergyCbsTestRootState { 'present, with no values' }
            Mock Get-SynergyCbsLogTail { @('2026-11-24 03:12:11, Error CBS Failed to add the package [HRESULT = 0x80092004]') }
            Mock Add-WindowsPackage { throw [Runtime.InteropServices.COMException]::new('Add-WindowsPackage failed.', $Code) }

            $result = Install-SynergyCbsCab -CabPath 'C:\Packages\one.cab'

            $result.Success | Should -BeFalse
            $result.FailureKind | Should -BeExactly $Kind
            $result.RetryEligible | Should -Be $Retry
            $result.HResult | Should -Be $Code
            Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
                $Message -like 'Adding one.cab; the test root key servicing reads is present, with no values.'
            }
            Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
                $Message -like 'CBS.log: *HRESULT = 0x80092004*'
            }
        }
    }

    It 'reports a removal servicing refuses as permanent (<Code>: <Permanent>)' -TestCases @(
        @{ Code = 0x800F0825; Permanent = $true }
        @{ Code = 0x800F0922; Permanent = $false }
    ) {
        InModuleScope Synergy.Software -Parameters @{ Code = $Code; Permanent = $Permanent } {
            $package = 'Z-Atlas-NoDefender-Package~31bf3856ad364e35~amd64~~5.0.0.0'
            Mock Assert-SynergyPrivilege {}
            Mock Initialize-SynergyCbsEnvironment {}
            Mock Get-SynergyCbsArchitecture { 'amd64' }
            Mock Write-Host {}
            Mock Write-SynergyLog {}
            Mock Write-SynergyCbsLogTail {}
            Mock Get-WindowsPackage { [pscustomobject]@{ PackageName = $package } }
            Mock Remove-WindowsPackage {
                throw [Runtime.InteropServices.COMException]::new('A permanent package cannot be uninstalled.', $Code)
            }

            $result = Uninstall-SynergyCbsPackage -Packages @('*Z-Atlas-NoDefender-Package*')

            @($result.FailedPackages) | Should -Be @($package)
            (@($result.PermanentPackages).Count -eq 1) | Should -Be $Permanent
            Should -Invoke Write-SynergyCbsLogTail -Times 1 -Exactly
        }
    }

    It 'describes the test root key servicing reads' {
        InModuleScope Synergy.Software {
            $scratchPath = 'Software\SynergyRewriteTest\CbsTestRoot'
            [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($scratchPath, $false)
            $scratch = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($scratchPath)
            try {
                Get-SynergyCbsTestRootState -BaseKey $scratch | Should -BeExactly 'missing'
                $root = $scratch.CreateSubKey($script:SynergyCbsTestRootKey)
                Get-SynergyCbsTestRootState -BaseKey $scratch | Should -BeExactly 'present, with no values'
                $root.SetValue('Blob', [byte[]]@(1), [Microsoft.Win32.RegistryValueKind]::Binary)
                $root.Dispose()
                Get-SynergyCbsTestRootState -BaseKey $scratch | Should -BeExactly 'present, with values Blob'
            }
            finally {
                $scratch.Dispose()
                [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\SynergyRewriteTest', $false)
            }
        }
    }

    It 'keeps the errors at the end of CBS.log, or its last lines when it names none' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $log = Join-Path $Root 'CBS.log'
            Set-Content -LiteralPath $log -Encoding UTF8 -Value @(
                '2026-11-24 03:12:10, Info                  CBS    Session initialized'
                '2026-11-24 03:12:11, Error                 CBS    Failed to stage the package [HRESULT = 0x80092004 - CRYPT_E_NOT_FOUND]'
                '2026-11-24 03:12:12, Info                  CBS    Starting the store check'
            )
            @(Get-SynergyCbsLogTail -Path $log) | Should -Be @(
                '2026-11-24 03:12:11, Error                 CBS    Failed to stage the package [HRESULT = 0x80092004 - CRYPT_E_NOT_FOUND]'
            )
            Set-Content -LiteralPath $log -Encoding UTF8 -Value @('one', 'two', 'three')
            @(Get-SynergyCbsLogTail -Path $log -MaximumLines 2) | Should -Be @('two', 'three')
            @(Get-SynergyCbsLogTail -Path (Join-Path $Root 'missing.log')).Count | Should -Be 0
        }
    }
}

Describe 'Start-SynergySoftwareInstaller' {
    It 'runs the installer hidden/waited and returns quietly on a success exit code (0)' {
        InModuleScope Synergy.Software {
            Mock Invoke-SynergyContainedProcess {
                [pscustomobject]@{
                    ExitCodeUInt32 = [uint32]0
                }
            }

            { Start-SynergySoftwareInstaller -FilePath 'C:\fake\setup.exe' -ArgumentList @('/S', '/AllUsers') -Description 'Test' -TimeoutSeconds 123 } |
                Should -Not -Throw

            Should -Invoke Invoke-SynergyContainedProcess -Times 1 -Exactly -ParameterFilter {
                $FilePath -eq 'C:\fake\setup.exe' -and
                @($ArgumentList).Count -eq 2 -and
                $ArgumentList[0] -ceq '/S' -and
                $ArgumentList[1] -ceq '/AllUsers' -and
                $WorkingDirectory -eq 'C:\fake' -and
                $TimeoutSeconds -eq 123 -and
                $Hidden -and $NoWindow
            }
        }
    }

    It 'gives the installer''s exit code with its failure' {
        InModuleScope Synergy.Software {
            Mock Invoke-SynergyContainedProcess { [pscustomobject]@{ ExitCodeUInt32 = [uint32]1603 } }
            $failure = try { Start-SynergySoftwareInstaller -FilePath 'C:\fake\setup.exe' -Description 'Test'; $null } catch { $_ }
            $failure.Exception.Message | Should -BeExactly 'Installing Test failed with exit code 1603.'
            $failure.Exception.Data['SynergyInstallerExitCode'] | Should -Be 1603
        }
    }

    It 'judges exit code <ExitCode> with <Codes> success codes' -TestCases @(
        @{ ExitCode = 1; Codes = 'the default'; SuccessExitCode = $null; Failure = '*failed with exit code 1*' }
        # 1638 (another version installed) is only a success where a caller says so.
        @{ ExitCode = 1638; Codes = 'caller-supplied 0 and 3010'; SuccessExitCode = @(0, 3010); Failure = '*exit code 1638*' }
        @{ ExitCode = 1638; Codes = 'the legacy runtime codes'; SuccessExitCode = @(0, 3010, 1638); Failure = $null }
        @{ ExitCode = 3010; Codes = 'caller-supplied 0 and 3010'; SuccessExitCode = @(0, 3010); Failure = $null }
    ) {
        InModuleScope Synergy.Software -Parameters @{ ExitCode = $ExitCode; SuccessExitCode = $SuccessExitCode; Failure = $Failure } {
            Mock Invoke-SynergyContainedProcess { [pscustomobject]@{ ExitCodeUInt32 = [uint32]$ExitCode } }
            $codes = @{}
            if ($null -ne $SuccessExitCode) { $codes.SuccessExitCode = $SuccessExitCode }
            $install = {
                Start-SynergySoftwareInstaller -FilePath 'C:\fake\setup.exe' -ArgumentList '/S' -Description 'Test' @codes
            }

            if ($Failure) { $install | Should -Throw -ExpectedMessage $Failure }
            else { $install | Should -Not -Throw }
        }
    }
}

Describe 'Start-SynergySoftwareOptionalInstaller' {
    It 'returns <Expected> with <Warnings> warning(s) so its caller can aggregate failure' -TestCases @(
        @{ Fails = $true; Expected = $false; Warnings = 1 }
        @{ Fails = $false; Expected = $true; Warnings = 0 }
    ) {
        InModuleScope Synergy.Software -Parameters @{ Fails = $Fails; Expected = $Expected; Warnings = $Warnings } {
            Mock Start-SynergySoftwareInstaller { if ($Fails) { throw 'failed with exit code 1' } }
            Mock Test-SynergyContainedProcessContainmentUnconfirmed { $false }
            Mock Write-SynergyLog

            Start-SynergySoftwareOptionalInstaller -FilePath 'C:\fake\setup.exe' -ArgumentList '/S' -Description 'Optional thing' |
                Should -Be $Expected

            Should -Invoke Write-SynergyLog -Times $Warnings -Exactly -ParameterFilter {
                $Level -eq 'Warning' -and $Message -like '*failed with exit code 1*'
            }
        }
    }

    It 'rethrows an unconfirmed-containment failure instead of starting a fallback concurrently' {
        InModuleScope Synergy.Software {
            Mock Start-SynergySoftwareInstaller { throw 'containment unknown' }
            Mock Test-SynergyContainedProcessContainmentUnconfirmed { $true }
            Mock Write-SynergyLog

            { Start-SynergySoftwareOptionalInstaller -FilePath 'C:\fake\setup.exe' -Description 'Optional thing' } |
                Should -Throw -ExpectedMessage '*containment unknown*'
            Should -Invoke Write-SynergyLog -Times 0
        }
    }
}

Describe 'Invoke-SynergySoftwareDownload' {
    It 'streams HTTPS into the protected destination through the shared size-limited reader' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $destination = Join-Path -Path $Root -ChildPath 'installer.exe'
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Invoke-SynergyLimitedHttpGet {
                $bytes = [Text.Encoding]::UTF8.GetBytes('signed fixture')
                $OutputStream.Write($bytes, 0, $bytes.Length)
                return $bytes.Length
            }

            Invoke-SynergySoftwareDownload `
                -Uri 'https://downloads.example.test/setup.exe' `
                -Destination $destination `
                -Description 'fixture' `
                -MaximumBytes 4096 `
                -MaximumSeconds 45 | Should -Be $destination

            Get-Content -LiteralPath $destination -Raw | Should -BeExactly 'signed fixture'
            Should -Invoke Invoke-SynergyLimitedHttpGet -Times 1 -Exactly -ParameterFilter {
                $Uri.AbsoluteUri -ceq 'https://downloads.example.test/setup.exe' -and
                $MaximumBytes -eq 4096 -and
                $MaximumSeconds -eq 45 -and
                $AllowRedirect
            }
        }
    }

    It 'rejects HTTP before creating a destination' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            Mock Invoke-SynergyLimitedHttpGet
            $destination = Join-Path $Root 'setup.exe'

            { Invoke-SynergySoftwareDownload -Uri 'http://example.test/setup.exe' `
                    -Destination $destination -Description 'fixture' } |
                Should -Throw -ExpectedMessage '*Only HTTPS*'
            Test-Path -LiteralPath $destination | Should -BeFalse
            Should -Invoke Invoke-SynergyLimitedHttpGet -Times 0
        }
    }

    It 'tries a connection failure again and returns the download that then succeeds' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $destination = Join-Path -Path $Root -ChildPath 'retried.exe'
            $script:downloadAttempts = 0
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Start-Sleep {}
            Mock Write-SynergyLog {}
            Mock Invoke-SynergyLimitedHttpGet {
                $script:downloadAttempts++
                if ($script:downloadAttempts -eq 1) {
                    $cause = [Net.Http.HttpRequestException]::new('An error occurred while sending the request.',
                        [Net.WebException]::new('The remote name could not be resolved.'))
                    throw [InvalidOperationException]::new("Downloading '$Uri' failed: $($cause.Message)", $cause)
                }
                $bytes = [Text.Encoding]::UTF8.GetBytes('signed fixture')
                $OutputStream.Write($bytes, 0, $bytes.Length)
                return $bytes.Length
            }

            Invoke-SynergySoftwareDownload -Uri 'https://downloads.example.test/setup.exe' `
                -Destination $destination -Description 'fixture' | Should -Be $destination

            Get-Content -LiteralPath $destination -Raw | Should -BeExactly 'signed fixture'
            Should -Invoke Invoke-SynergyLimitedHttpGet -Times 2 -Exactly
            Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 5 }
            Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
                $Level -eq 'Warning' -and $Message -like 'Downloading fixture failed (attempt 1 of 3)*sending the request*Trying again in 5 seconds.'
            }
        }
    }

    It 'gives up after three attempts at a download that keeps failing, naming the cause' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $destination = Join-Path -Path $Root -ChildPath 'unreachable.exe'
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Start-Sleep {}
            Mock Write-SynergyLog {}
            Mock Invoke-SynergyLimitedHttpGet {
                $cause = [Net.Http.HttpRequestException]::new('An error occurred while sending the request.',
                    [Net.Sockets.SocketException]::new(10060))
                throw [InvalidOperationException]::new("Downloading '$Uri' failed: $($cause.Message)", $cause)
            }

            { Invoke-SynergySoftwareDownload -Uri 'https://downloads.example.test/setup.exe' `
                    -Destination $destination -Description 'fixture' } |
                Should -Throw -ExpectedMessage 'Downloading fixture failed after 3 attempts: *sending the request*'
            Should -Invoke Invoke-SynergyLimitedHttpGet -Times 3 -Exactly
            Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 5 }
            Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Seconds -eq 15 }
            Test-Path -LiteralPath $destination | Should -BeFalse
        }
    }

    It 'tries again only when the failure can pass: <Case>' -TestCases @(
        @{ Case = 'HTTP 503'; Status = 503; Inner = $null; Expected = $true }
        @{ Case = 'HTTP 429'; Status = 429; Inner = $null; Expected = $true }
        @{ Case = 'HTTP 404'; Status = 404; Inner = $null; Expected = $false }
        @{ Case = 'the time limit'; Status = $null; Inner = 'timeout'; Expected = $false }
        @{ Case = 'a refused connection'; Status = $null; Inner = 'socket'; Expected = $true }
        @{ Case = 'a local write failure'; Status = $null; Inner = 'disk'; Expected = $false }
    ) {
        InModuleScope Synergy.Software -Parameters @{ Status = $Status; Inner = $Inner; Expected = $Expected } {
            $exception = if ($null -ne $Status) {
                $statusFailure = [Net.Http.HttpRequestException]::new("failed with HTTP status $Status.")
                $statusFailure.Data['SynergyHttpStatus'] = $Status
                $statusFailure
            }
            else {
                $cause = switch ($Inner) {
                    'timeout' { [Threading.Tasks.TaskCanceledException]::new('A task was canceled.') }
                    'socket' { [Net.Http.HttpRequestException]::new('sending failed', [Net.Sockets.SocketException]::new(10061)) }
                    'disk' { [IO.IOException]::new('There is not enough space on the disk.') }
                }
                [InvalidOperationException]::new('Downloading failed.', $cause)
            }
            Test-SynergySoftwareDownloadRetryable -Exception $exception | Should -Be $Expected
        }
    }

    It 'does not try a refused status again' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $destination = Join-Path -Path $Root -ChildPath 'missing.exe'
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Start-Sleep {}
            Mock Invoke-SynergyLimitedHttpGet {
                $statusFailure = [Net.Http.HttpRequestException]::new("Downloading '$Uri' failed with HTTP status 404.")
                $statusFailure.Data['SynergyHttpStatus'] = 404
                throw $statusFailure
            }

            { Invoke-SynergySoftwareDownload -Uri 'https://downloads.example.test/setup.exe' `
                    -Destination $destination -Description 'fixture' } |
                Should -Throw -ExpectedMessage "Downloading 'https://downloads.example.test/setup.exe' failed with HTTP status 404."
            Should -Invoke Invoke-SynergyLimitedHttpGet -Times 1 -Exactly
            Should -Invoke Start-Sleep -Times 0 -Exactly
        }
    }

    It 'removes a partial file when size-limited streaming fails' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            $destination = Join-Path -Path $Root -ChildPath 'partial.exe'
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Invoke-SynergyLimitedHttpGet {
                $bytes = [Text.Encoding]::UTF8.GetBytes('partial')
                $OutputStream.Write($bytes, 0, $bytes.Length)
                throw 'network failed'
            }

            { Invoke-SynergySoftwareDownload -Uri 'https://example.test/setup.exe' `
                    -Destination $destination -Description 'fixture' } |
                Should -Throw -ExpectedMessage '*network failed*'
            Test-Path -LiteralPath $destination | Should -BeFalse
        }
    }
}

Describe 'Download failure detail' {
    It 'names every cause under a failed request once' {
        InModuleScope Synergy.Download {
            $exception = [InvalidOperationException]::new('An error occurred while sending the request.',
                [Net.Http.HttpRequestException]::new('An error occurred while sending the request.',
                    [Net.WebException]::new("The remote name could not be resolved: 'laptop-updates.brave.com'")))

            Get-SynergyDownloadFailureDetail -Exception $exception |
                Should -BeExactly "An error occurred while sending the request. -> The remote name could not be resolved: 'laptop-updates.brave.com'"
        }
    }
}

Describe 'Visual C++ runtime installation' {
    It 'installs every other runtime when one can''t be downloaded, then fails naming it' {
        InModuleScope Synergy.Software -Parameters @{ Root = $TestDrive } {
            Mock Write-SynergyLog {}
            Mock Invoke-SynergySoftwareDownload {
                if ($Description -like '*2008-x64') { throw "Downloading Visual C++ Runtime 2008-x64 failed after 3 attempts: unreachable" }
                $Destination
            }
            Mock Assert-SynergyFileSignature {}
            Mock Test-SynergyVisualCppRuntimeCurrent { $false }
            Mock Start-SynergySoftwareOptionalInstaller { $true }
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Get-ChildItem { [pscustomobject]@{ FullName = (Join-Path $LiteralPath 'vcredist.msi'); BaseName = 'vcredist' } }

            { Install-SynergyVisualCppRuntimes -TempDir $Root -LogRoot (Join-Path $Root 'logs') } |
                Should -Throw -ExpectedMessage 'One or more Visual C++ runtime installers failed: 2008-x64 download.'

            # The eleven other runtimes: the two 2005 extractors and their MSIs, and nine more.
            Should -Invoke Invoke-SynergySoftwareDownload -Times 12 -Exactly
            Should -Invoke Start-SynergySoftwareOptionalInstaller -Times 13 -Exactly
            Should -Invoke Start-SynergySoftwareOptionalInstaller -Times 0 -Exactly -ParameterFilter { $Description -like '*2008-x64*' }
            Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
                $Level -eq 'Warning' -and $Message -like "Visual C++ Runtime 2008-x64 wasn't installed: *unreachable"
            }
        }
    }
}

Describe 'Google Chrome over an existing install' {
    BeforeEach {
        InModuleScope Synergy.Software {
            Mock Test-SynergySoftwareArm64 { $false }
            Mock Invoke-SynergySoftwareDownload { $Destination }
            Mock Assert-SynergyFileSignature {}
            Mock Write-SynergyLog {}
            Mock Get-SynergyChromeMsiVersion { [version]'131.0.6778.86' }
            Mock Get-SynergyChromeRegistryRecord {}
            Mock Get-SynergyInstalledChrome {}
            Mock Start-SynergySoftwareInstaller {
                $failure = [InvalidOperationException]::new('Installing Google Chrome failed with exit code 1603.')
                $failure.Data['SynergyInstallerExitCode'] = [uint32]1603
                throw $failure
            }
        }
    }

    It 'keeps a Google-signed Chrome at least as new as the installer that refused with 1603: <Installed>' -TestCases @(
        @{ Installed = '131.0.6778.86' }
        @{ Installed = '132.0.6834.6' }
    ) {
        InModuleScope Synergy.Software -Parameters @{ Installed = $Installed } {
            Mock Get-SynergyInstalledChrome {
                [pscustomobject]@{ Path = 'C:\Program Files\Google\Chrome\Application\chrome.exe'; Version = [version]$Installed }
            }

            { Install-SynergyChromeBrowser -TempDir 'C:\Staging' } | Should -Not -Throw

            Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
                $Message -like "Google Chrome $Installed is already installed at 'C:\Program Files\Google\Chrome\Application\chrome.exe'*131.0.6778.86*keeps the installed Chrome."
            }
        }
    }

    It 'stops naming the leftover records when only the registry records a Chrome that new' {
        InModuleScope Synergy.Software {
            Mock Get-SynergyChromeRegistryRecord {
                [pscustomobject]@{ Key = 'HKLM\SOFTWARE\WOW6432Node\Google\Update\Clients\{8A69D345-D564-463c-AFF1-A69D9E530F96}'; Version = [version]'133.0.1.2' }
                [pscustomobject]@{ Key = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Google Chrome'; Version = [version]'120.0.1.2' }
            }

            { Install-SynergyChromeBrowser -TempDir 'C:\Staging' } |
                Should -Throw -ExpectedMessage "Google Chrome 131.0.6778.86 couldn't be installed*'HKLM\SOFTWARE\WOW6432Node\Google\Update\Clients\{8A69D345-D564-463c-AFF1-A69D9E530F96}' (133.0.1.2). There's no Google Chrome program in Program Files, so those records are left over.*"
        }
    }

    It 'keeps the installer''s failure when <Case>' -TestCases @(
        @{ Case = 'the installed Chrome is older and nothing records a newer one'; Installed = '120.0.1.2'; MsiVersion = '131.0.6778.86' }
        @{ Case = 'the installer''s version can''t be read'; Installed = '132.0.6834.6'; MsiVersion = $null }
    ) {
        InModuleScope Synergy.Software -Parameters @{ Installed = $Installed; MsiVersion = $MsiVersion } {
            Mock Get-SynergyInstalledChrome {
                [pscustomobject]@{ Path = 'C:\Program Files\Google\Chrome\Application\chrome.exe'; Version = [version]$Installed }
            }
            Mock Get-SynergyChromeMsiVersion { if ($MsiVersion) { [version]$MsiVersion } }

            { Install-SynergyChromeBrowser -TempDir 'C:\Staging' } |
                Should -Throw -ExpectedMessage 'Installing Google Chrome failed with exit code 1603.'
        }
    }

    It 'leaves any other installer failure as it is' {
        InModuleScope Synergy.Software {
            Mock Start-SynergySoftwareInstaller {
                $failure = [InvalidOperationException]::new('Installing Google Chrome failed with exit code 1618.')
                $failure.Data['SynergyInstallerExitCode'] = [uint32]1618
                throw $failure
            }

            { Install-SynergyChromeBrowser -TempDir 'C:\Staging' } |
                Should -Throw -ExpectedMessage 'Installing Google Chrome failed with exit code 1618.'
            Should -Invoke Get-SynergyChromeMsiVersion -Times 0 -Exactly
        }
    }
}

Describe 'LibreWolf latest-release identity and publisher boundary' {
    BeforeEach {
        $script:LibreWolfRelease = [pscustomobject]@{
            tag_name   = '152.0.5-1'
            draft      = $false
            prerelease = $false
            assets     = @(
                [pscustomobject]@{
                    name                 = 'librewolf-152.0.5-1-windows-x86_64-setup.exe'
                    browser_download_url = 'https://dl.librewolf.net/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-x86_64-setup.exe'
                }
                [pscustomobject]@{
                    name                 = 'librewolf-152.0.5-1-windows-arm64-setup.exe'
                    browser_download_url = 'https://dl.librewolf.net/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-arm64-setup.exe'
                }
            )
        }
        $script:LibreWolfWingetManifestText = @'
PackageIdentifier: LibreWolf.LibreWolf
PackageVersion: 152.0.5-1
InstallerType: nullsoft
Scope: machine
Installers:
- InstallerSha256: 227F69A02C286F90E82B6155F7CBFD01EACC63DDAE7CA73594EC32C5F4BC84F6
  InstallerUrl: https://dl.librewolf.net/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-x86_64-setup.exe
  Architecture: x64
  ProductCode: ignored-extra-field
- Architecture: arm64
  InstallerUrl: https://dl.librewolf.net/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-arm64-setup.exe
  InstallerSha256: 03B5E2E68A4B17551CC0798C015EBA3DF528C5CA5F27EC9D53065A8FDC90123E
ManifestType: installer
'@
        $manifestBytes = (New-Object Text.UTF8Encoding($false)).GetBytes(
            $script:LibreWolfWingetManifestText
        )
        $script:LibreWolfWingetContent = [pscustomobject]@{
            encoding = 'base64'
            content  = [Convert]::ToBase64String($manifestBytes)
        }
        $script:LibreWolfResolvedRelease = [pscustomobject]@{
            Tag = '152.0.5-1'
            Uri = [uri]'https://dl.librewolf.net/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-x86_64-setup.exe'
        }
    }

    It 'selects the exact architecture-specific stable Codeberg asset' {
        InModuleScope Synergy.Software -Parameters @{
            Release = $script:LibreWolfRelease
        } {
            $metadata = Resolve-SynergyLibreWolfReleaseMetadata `
                -Release $Release -Architecture x86_64

            $metadata.Tag | Should -BeExactly '152.0.5-1'
            $metadata.Name | Should -BeExactly 'librewolf-152.0.5-1-windows-x86_64-setup.exe'
            $metadata.Uri.AbsoluteUri | Should -BeExactly 'https://dl.librewolf.net/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-x86_64-setup.exe'
            @($metadata.PSObject.Properties.Name) | Should -Be @('Tag', 'Name', 'Uri')
        }
    }

    It 'rejects <Case>' -TestCases @(
        @{
            Case    = 'a duplicate installer asset'
            Change  = { param($Release) $Release.assets += $Release.assets[0].PSObject.Copy() }
            Message = '*exactly one*'
        }
        @{
            Case    = 'an installer asset outside the canonical download host'
            Change  = {
                param($Release)
                $Release.assets[0].browser_download_url =
                'https://attacker.example/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-x86_64-setup.exe'
            }
            Message = '*canonical LibreWolf download URL*'
        }
        @{
            Case    = 'a prerelease'
            Change  = { param($Release) $Release.prerelease = $true }
            Message = '*not a stable LibreWolf release*'
        }
        @{
            Case    = 'a draft'
            Change  = { param($Release) $Release.draft = $true }
            Message = '*not a stable LibreWolf release*'
        }
        @{
            Case    = 'a tag that leaves the download path'
            Change  = { param($Release) $Release.tag_name = '152.0.5-1/..' }
            Message = '*not a stable LibreWolf release*'
        }
    ) {
        & $Change $script:LibreWolfRelease
        InModuleScope Synergy.Software -Parameters @{
            Release = $script:LibreWolfRelease
            Message = $Message
        } {
            { Resolve-SynergyLibreWolfReleaseMetadata `
                    -Release $Release -Architecture x86_64 } |
                Should -Throw -ExpectedMessage $Message
        }
    }

    It 'reads the selected installer despite field reordering, extra fields, and another architecture' {
        InModuleScope Synergy.Software -Parameters @{
            ContentMetadata = $script:LibreWolfWingetContent
            ReleaseMetadata = $script:LibreWolfResolvedRelease
        } {
            Resolve-SynergyLibreWolfWingetManifestHash `
                -ContentMetadata $ContentMetadata `
                -ReleaseMetadata $ReleaseMetadata `
                -Architecture x86_64 |
                Should -BeExactly '227f69a02c286f90e82b6155f7cbfd01eacc63ddae7ca73594ec32c5f4bc84f6'
        }
    }

    It 'rejects an independent manifest that redirects the selected architecture' {
        $script:LibreWolfWingetManifestText = $script:LibreWolfWingetManifestText.Replace(
            'https://dl.librewolf.net/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-x86_64-setup.exe',
            'https://attacker.example/setup.exe'
        )
        $manifestBytes = (New-Object Text.UTF8Encoding($false)).GetBytes(
            $script:LibreWolfWingetManifestText
        )
        $script:LibreWolfWingetContent.content = [Convert]::ToBase64String($manifestBytes)
        InModuleScope Synergy.Software -Parameters @{
            ContentMetadata = $script:LibreWolfWingetContent
            ReleaseMetadata = $script:LibreWolfResolvedRelease
        } {
            { Resolve-SynergyLibreWolfWingetManifestHash `
                    -ContentMetadata $ContentMetadata `
                    -ReleaseMetadata $ReleaseMetadata `
                    -Architecture x86_64 } |
                Should -Throw -ExpectedMessage '*does not attest*'
        }
    }

    It 'installs the newest release winget-pkgs has merged while a newer one awaits review' {
        $newer = [pscustomobject]@{
            tag_name   = '152.0.6-1'
            draft      = $false
            prerelease = $false
            assets     = @([pscustomobject]@{
                    name                 = 'librewolf-152.0.6-1-windows-x86_64-setup.exe'
                    browser_download_url = 'https://dl.librewolf.net/librewolf/152.0.6-1/librewolf-152.0.6-1-windows-x86_64-setup.exe'
                })
        }
        $draft = [pscustomobject]@{ tag_name = '152.0.7-1'; draft = $true; prerelease = $false; assets = @() }
        InModuleScope Synergy.Software -Parameters @{
            Releases = @($draft, $newer, $script:LibreWolfRelease)
            Manifest = $script:LibreWolfWingetContent
        } {
            Mock Write-SynergyLog
            Mock Invoke-SynergySoftwareApiJson { $Releases }
            Mock Invoke-SynergyGitHubApiJson { throw "Unexpected GitHub request for '$Uri'." }
            Mock Invoke-SynergyGitHubApiJson -ParameterFilter {
                $Uri.AbsolutePath -ceq '/repos/microsoft/winget-pkgs/contents/manifests/l/LibreWolf/LibreWolf'
            } -MockWith {
                [pscustomobject]@{ name = '152.0.4-1'; type = 'dir' }
                [pscustomobject]@{ name = '152.0.5-1'; type = 'dir' }
            }
            Mock Invoke-SynergyGitHubApiJson -ParameterFilter {
                $Uri.AbsolutePath -ceq '/repos/microsoft/winget-pkgs/contents/manifests/l/LibreWolf/LibreWolf/152.0.5-1/LibreWolf.LibreWolf.installer.yaml'
            } -MockWith { $Manifest }

            $metadata = Get-SynergyLatestLibreWolfInstallerMetadata -Architecture x86_64

            $metadata.Tag | Should -BeExactly '152.0.5-1'
            $metadata.Uri.AbsoluteUri | Should -BeExactly 'https://dl.librewolf.net/librewolf/152.0.5-1/librewolf-152.0.5-1-windows-x86_64-setup.exe'
            $metadata.Sha256 | Should -BeExactly '227f69a02c286f90e82b6155f7cbfd01eacc63ddae7ca73594ec32c5f4bc84f6'
            Should -Invoke Invoke-SynergyGitHubApiJson -Times 2 -Exactly
            Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
                $Message -like '*152.0.6-1 is awaiting Microsoft winget-pkgs review; installing 152.0.5-1*'
            }
        }
    }

    It 'fails before reading a manifest when winget-pkgs has merged none of the newest releases' {
        InModuleScope Synergy.Software -Parameters @{ Releases = @($script:LibreWolfRelease) } {
            Mock Write-SynergyLog
            Mock Invoke-SynergySoftwareApiJson { $Releases }
            Mock Invoke-SynergyGitHubApiJson { throw "Unexpected GitHub request for '$Uri'." }
            Mock Invoke-SynergyGitHubApiJson -ParameterFilter {
                $Uri.AbsolutePath -ceq '/repos/microsoft/winget-pkgs/contents/manifests/l/LibreWolf/LibreWolf'
            } -MockWith {
                [pscustomobject]@{ name = '152.0.4-1'; type = 'dir' }
            }

            { Get-SynergyLatestLibreWolfInstallerMetadata -Architecture x86_64 } |
                Should -Throw "*hasn't merged any of the newest LibreWolf releases (152.0.5-1)*"
            Should -Invoke Invoke-SynergyGitHubApiJson -Times 1 -Exactly
        }
    }
}

Describe 'NanaZip package identity and provisioning boundary' {
    It 'accepts the exact Store bundle name, publisher, and release version' {
        $bundle = Join-Path -Path $TestDrive -ChildPath 'NanaZip.msixbundle'
        New-SynergyTestNanaZipBundle -Path $bundle

        InModuleScope Synergy.Software -Parameters @{ Bundle = $bundle } {
            Mock Resolve-SynergyProtectedExecutionPath { $Path }

            { Assert-SynergyNanaZipBundleIdentity -Path $Bundle -Version '6.5.1767.0' } |
                Should -Not -Throw
        }
    }

    It 'rejects a hash-valid bundle for a different package publisher' {
        $bundle = Join-Path -Path $TestDrive -ChildPath 'WrongPublisher.msixbundle'
        New-SynergyTestNanaZipBundle -Path $bundle -Publisher 'CN=Attacker'

        InModuleScope Synergy.Software -Parameters @{ Bundle = $bundle } {
            Mock Resolve-SynergyProtectedExecutionPath { $Path }

            { Assert-SynergyNanaZipBundleIdentity -Path $Bundle -Version '6.5.1767.0' } |
                Should -Throw -ExpectedMessage '*reviewed Store package*'
        }
    }

}

Describe 'Install-SynergyNanaZip provisioning' {
    BeforeEach {
        $script:NanaZipMutationAssets = @(
            [pscustomobject]@{
                Name = 'NanaZip_6.5.1767.0.msixbundle'
                Tag = '6.5.1767.0'
                Uri = [uri]'https://example.invalid/NanaZip_6.5.1767.0.msixbundle'
                Sha256 = '1' * 64
                Size = 123L
            }
            [pscustomobject]@{
                Name = 'NanaZip_6.5.1767.0.xml'
                Tag = '6.5.1767.0'
                Uri = [uri]'https://example.invalid/NanaZip_6.5.1767.0.xml'
                Sha256 = '2' * 64
                Size = 456L
            }
        )
    }

    It 'downloads the exact pair, provisions it with DISM, and verifies the installed version' {
        $temp = Join-Path -Path $TestDrive -ChildPath 'nanazip-success'
        New-Item -Path $temp -ItemType Directory | Out-Null
        InModuleScope Synergy.Software -Parameters @{
            Temp = $temp
            Assets = $script:NanaZipMutationAssets
        } {
            $script:AddedPackage = $null
            $commands = [pscustomobject]@{
                GetProvisionedPackage = {
                    [pscustomobject]@{
                        DisplayName = '40174MouriNaruto.NanaZip'
                        Version = '6.5.1767.0'
                    }
                }
                AddProvisionedPackage = {
                    param(
                        [switch]$Online,
                        [string]$PackagePath,
                        [string]$LicensePath
                    )
                    $script:AddedPackage = [pscustomobject]@{
                        Online = $Online
                        PackagePath = $PackagePath
                        LicensePath = $LicensePath
                    }
                }
            }
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Invoke-SynergyPinnedDownload { $Destination }
            Mock Assert-SynergyNanaZipBundleIdentity

            Install-SynergyNanaZip `
                -TempDir $Temp `
                -Assets $Assets `
                -DismCommands $commands | Should -BeTrue

            Should -Invoke Invoke-SynergyPinnedDownload -Times 2 -Exactly
            Should -Invoke Assert-SynergyNanaZipBundleIdentity -Times 1 -Exactly `
                -ParameterFilter { $Version -ceq '6.5.1767.0' }
            $script:AddedPackage.Online | Should -BeTrue
            $script:AddedPackage.PackagePath | Should -BeLike '*NanaZip_6.5.1767.0.msixbundle'
            $script:AddedPackage.LicensePath | Should -BeLike '*NanaZip_6.5.1767.0.xml'
        }
    }

    It 'reports a download failure as a download-source failure without calling DISM' {
        $temp = Join-Path -Path $TestDrive -ChildPath 'nanazip-pre-mutation'
        New-Item -Path $temp -ItemType Directory | Out-Null
        InModuleScope Synergy.Software -Parameters @{
            Temp = $temp
            Assets = $script:NanaZipMutationAssets
        } {
            $commands = [pscustomobject]@{
                GetProvisionedPackage = { throw 'must not read back before provisioning' }
                AddProvisionedPackage = { throw 'must not mutate after a download failure' }
            }
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Invoke-SynergyPinnedDownload { throw 'verified download unavailable' }
            Mock Write-SynergyLog

            { Install-SynergyNanaZip -TempDir $Temp -Assets $Assets -DismCommands $commands } | Should -Throw '*verified download sources*'
        }
    }

    It 'rethrows the original error when the readback after DISM fails' {
        $temp = Join-Path -Path $TestDrive -ChildPath 'nanazip-readback-failure'
        New-Item -Path $temp -ItemType Directory | Out-Null
        InModuleScope Synergy.Software -Parameters @{
            Temp = $temp
            Assets = $script:NanaZipMutationAssets
        } {
            $commands = [pscustomobject]@{
                GetProvisionedPackage = {
                    [CmdletBinding()]
                    param([switch]$Online)
                    [void]$Online
                    return @()
                }
                AddProvisionedPackage = {
                    [CmdletBinding()]
                    param(
                        [switch]$Online,
                        [string]$PackagePath,
                        [string]$LicensePath
                    )
                    [void]$Online
                    [void]$PackagePath
                    [void]$LicensePath
                }
            }
            Mock Resolve-SynergyProtectedExecutionPath { $Path }
            Mock Invoke-SynergyPinnedDownload { $Destination }
            Mock Assert-SynergyNanaZipBundleIdentity

            # Exact match: DISM may have changed machine state, so the error must
            # not be reworded as a download-source failure.
            { Install-SynergyNanaZip -TempDir $Temp -Assets $Assets -DismCommands $commands } |
                Should -Throw -ExpectedMessage "DISM returned without provisioning NanaZip version '6.5.1767.0'."
        }
    }
}

Describe 'Install-SynergyArchiveTool asset selection' {
    BeforeEach {
        Mock Install-SynergyNanaZipFromStore -ModuleName Synergy.Software { $false }
        Mock Test-Path -ModuleName Synergy.Software -ParameterFilter {
            $LiteralPath -eq 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\7-Zip'
        } -MockWith { $false }
        Mock Read-MessageBox -ModuleName Synergy.Software {
            throw 'An archive installation test attempted to show an interactive prompt.'
        }
    }
    It 'reports a NanaZip integrity failure before installation' {
        InModuleScope Synergy.Software {
            $commands = [pscustomobject]@{
                GetProvisionedPackage = {
                    [CmdletBinding()]
                    param([switch]$Online)
                    [void]$Online
                    return @()
                }
                AddProvisionedPackage = { }
            }
            Mock Get-SynergyDismProvisioningCommands { $commands }
            Mock Get-SynergyPinnedNanaZipReleaseAssets { throw 'digest missing' }
            Mock Install-SynergyNanaZip
            Mock Write-SynergyLog

            { Install-SynergyArchiveTool -TempDir 'C:\fake\temp' } | Should -Throw '*integrity could not be established*'
            Should -Invoke Install-SynergyNanaZip -Times 0 -Exactly
        }
    }

    It 'falls back to the pinned NanaZip download when the Store path declines' {
        InModuleScope Synergy.Software {
            $commands = [pscustomobject]@{
                GetProvisionedPackage = {
                    [CmdletBinding()]
                    param([switch]$Online)
                    [void]$Online
                    return @()
                }
                AddProvisionedPackage = { }
            }
            Mock Get-SynergyDismProvisioningCommands { $commands }
            Mock Get-SynergyPinnedNanaZipReleaseAssets {
                [pscustomobject]@{ Name = 'NanaZip_6.5.1767.0.msixbundle'; Tag = '6.5.1767.0' }
                [pscustomobject]@{ Name = 'NanaZip_6.5.1767.0.xml'; Tag = '6.5.1767.0' }
            }
            Mock Install-SynergyNanaZip { $true }
            Mock Write-SynergyLog

            Install-SynergyArchiveTool -TempDir 'C:\fake\temp'

            Should -Invoke Install-SynergyNanaZipFromStore -Times 1 -Exactly -ParameterFilter {
                $null -ne $DismCommands.AddProvisionedPackage
            }
            Should -Invoke Install-SynergyNanaZip -Times 1 -Exactly -ParameterFilter {
                @($Assets).Count -eq 2 -and
                $Assets[0].Name -ceq 'NanaZip_6.5.1767.0.msixbundle' -and
                $Assets[1].Name -ceq 'NanaZip_6.5.1767.0.xml' -and
                $null -ne $DismCommands.AddProvisionedPackage -and
                $TempDir -ceq 'C:\fake\temp'
            }
        }
    }

    It 'keeps an installed 7-Zip without asking or installing NanaZip' {
        InModuleScope Synergy.Software {
            Mock Test-Path -ParameterFilter {
                $LiteralPath -eq 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\7-Zip'
            } -MockWith { $true }
            Mock Get-SynergyDismProvisioningCommands { throw 'DISM is not needed when 7-Zip stays.' }
            Mock Install-SynergyNanaZip
            Mock Write-SynergyLog

            Install-SynergyArchiveTool -TempDir 'C:\fake\temp'

            Should -Invoke Install-SynergyNanaZipFromStore -Times 0 -Exactly
            Should -Invoke Install-SynergyNanaZip -Times 0 -Exactly
            Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
                $Message -like '7-Zip is installed*skips NanaZip*'
            }
        }
    }
}
