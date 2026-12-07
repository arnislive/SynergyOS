BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Registry\Synergy.Registry.psd1') -Force
    $script:searchRoot = 'HKCU:\Software\SynergyRewriteTest\SearchPrivacy'
    $script:searchSettings = "$script:searchRoot\SearchSettings"
    $script:searchValues = "$script:searchRoot\Values"
    $script:currentSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $script:refusal = InModuleScope Synergy.Registry {
        New-SynergyRegistryValueRefusedRecord -ProviderPath 'Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\SearchSettings' `
            -Name IsAADCloudSearchEnabled -Cause ([UnauthorizedAccessException]::new('Access denied'))
    }
}

Describe 'Search privacy on Windows that refuses per-user preferences' {
    BeforeEach {
        New-Item -Path $script:searchValues -Force | Out-Null
        InModuleScope Synergy.Registry { $script:SynergyRegistryIdentityContext = $null }
        Initialize-SynergyRegistryIdentityContext -CurrentToken -ExpectedUserSid $script:currentSid | Out-Null
        Mock Write-SynergyLog -ModuleName Synergy.Registry {}
        Mock Invoke-SynergyRegistryTargetOperation -ModuleName Synergy.Registry {
            throw $script:refusal
        } -ParameterFilter { $Path -eq 'HKCU:\Software\SynergyRewriteTest\SearchPrivacy\SearchSettings' }
    }
    AfterEach {
        Remove-Item -LiteralPath $script:searchRoot -Recurse -Force
    }

    It 'finishes <Route> and applies its cloud-search policy' -ForEach @(
        @{ Route = 'Privacy tweak' }
        @{ Route = 'Disable Web Search' }
        @{ Route = 'Enable Web Search' }
    ) {
        if ($Route -eq 'Privacy tweak') {
            $definition = Import-PowerShellDataFile (Join-Path $script:SynergyTestScriptsRoot 'Tweaks\privacy\search-settings.psd1')
            $entries = $definition.Registry
        } else {
            $definition = Import-PowerShellDataFile (Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles\General\WebSearch.psd1')
            $stateName = if ($Route -eq 'Enable Web Search') { 'Enable' } else { 'Disable' }
            $entries = @($definition.States | Where-Object Name -eq $stateName)[0].Registry
        }
        foreach ($entry in $entries) {
            $entry.Path = if ($entry.Path -like '*\SearchSettings') { $script:searchSettings } else { $script:searchValues }
        }
        Set-ItemProperty -LiteralPath $script:searchValues -Name AllowCloudSearch -Type DWord -Value 1
        { Invoke-SynergyRegistryEntries -Entries $entries -IsArm64 $false } | Should -Not -Throw
        $values = Get-Item -LiteralPath $script:searchValues
        # The taskbar search box is the user's layout: neither the privacy tweak nor a
        # replayed Web Search state writes it.
        $values.GetValue('SearchboxTaskbarMode', $null) | Should -BeNullOrEmpty
        if ($Route -eq 'Enable Web Search') {
            $values.GetValue('AllowCloudSearch', $null) | Should -BeNullOrEmpty
        } else {
            $values.GetValue('AllowCloudSearch') | Should -Be 0
        }
        $refusedCount = @($entries | Where-Object Path -eq $script:searchSettings).Count
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Registry -Times $refusedCount -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -match 'Continuing without'
        }
    }

    It 'finishes <Route> when Windows also refuses the search box key' -ForEach @(
        @{ Route = 'Search icon tweak'; Policy = $false }
        @{ Route = 'Disable Web Search'; Policy = $true }
        @{ Route = 'Enable Web Search'; Policy = $false }
    ) {
        # Windows can protect CurrentVersion\Search as well as SearchSettings.
        $searchBox = "$script:searchRoot\Search"
        if ($Route -eq 'Search icon tweak') {
            $entries = (Import-PowerShellDataFile (Join-Path $script:SynergyTestScriptsRoot 'Tweaks\qol\taskbar\search-icon.psd1')).Registry
        } else {
            $definition = Import-PowerShellDataFile (Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles\General\WebSearch.psd1')
            $stateName = if ($Route -eq 'Enable Web Search') { 'Enable' } else { 'Disable' }
            $entries = @($definition.States | Where-Object Name -eq $stateName)[0].Registry
        }
        foreach ($entry in $entries) {
            $entry.Path = if ($entry.Path -like '*\SearchSettings') { $script:searchSettings }
            elseif ($entry.Path -like '*\CurrentVersion\Search') { $searchBox }
            else { $script:searchValues }
        }
        Mock Invoke-SynergyRegistryTargetOperation -ModuleName Synergy.Registry {
            throw $script:refusal
        } -ParameterFilter { $Path -eq 'HKCU:\Software\SynergyRewriteTest\SearchPrivacy\Search' }

        { Invoke-SynergyRegistryEntries -Entries $entries -IsArm64 $false } | Should -Not -Throw
        $refusedCount = @($entries | Where-Object { $_.Path -in @($script:searchSettings, $searchBox) }).Count
        @($entries | Where-Object Path -eq $searchBox).Count | Should -BeGreaterThan 0
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Registry -Times $refusedCount -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -match 'Continuing without'
        }
        # The machine policy that turns off web results still follows the route.
        $present = (Test-Path -LiteralPath $script:searchValues) -and
            $null -ne (Get-Item -LiteralPath $script:searchValues).GetValue('DisableSearchBoxSuggestions', $null)
        $present | Should -Be $Policy
    }

    It 'does not hide a failure to apply the required cloud-search policy' {
        $definition = Import-PowerShellDataFile (Join-Path $script:SynergyTestScriptsRoot 'Tweaks\privacy\search-settings.psd1')
        $entries = @($definition.Registry | Where-Object Name -eq AllowCloudSearch)
        $entries[0].Path = $script:searchValues
        Mock Invoke-SynergyRegistryTargetOperation -ModuleName Synergy.Registry {
            throw $script:refusal
        } -ParameterFilter { $Path -eq 'HKCU:\Software\SynergyRewriteTest\SearchPrivacy\Values' }
        { Invoke-SynergyRegistryEntries -Entries $entries -IsArm64 $false } | Should -Throw '*AllowCloudSearch*'
    }

    It 'does not hide other registry failures in optional search preferences' {
        $definition = Import-PowerShellDataFile (Join-Path $script:SynergyTestScriptsRoot 'Tweaks\privacy\search-settings.psd1')
        $entries = @($definition.Registry | Where-Object Name -eq IsAADCloudSearchEnabled)
        $entries[0].Path = $script:searchSettings
        Mock Invoke-SynergyRegistryTargetOperation -ModuleName Synergy.Registry {
            throw 'Unexpected registry failure'
        } -ParameterFilter { $Path -eq 'HKCU:\Software\SynergyRewriteTest\SearchPrivacy\SearchSettings' }
        { Invoke-SynergyRegistryEntries -Entries $entries -IsArm64 $false } | Should -Throw '*Unexpected registry failure*'
    }
}

Describe 'Web Search and the taskbar search box' {
    BeforeAll {
        . (Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles\General\WebSearch.ps1')
    }

    BeforeEach {
        Mock Invoke-SynergyRegistryEntries {}
    }

    It 'sets the search box to mode <Mode> when the <State> launcher runs' -ForEach @(
        @{ State = 'Disable'; Function = 'Disable-SynergyWebSearchUser'; Mode = 1 }
        @{ State = 'Enable'; Function = 'Set-SynergyWebSearchTaskbarMode'; Mode = 2 }
    ) {
        $toggle = [pscustomobject]@{ LauncherPath = "C:\Windows\SynergyDesktop\$State Web Search.cmd"; Silent = $true }

        if ($Function -ceq 'Set-SynergyWebSearchTaskbarMode') { Set-SynergyWebSearchTaskbarMode -Toggle $toggle -Mode $Mode }
        else { & $Function -Toggle $toggle }

        Should -Invoke Invoke-SynergyRegistryEntries -Times 1 -Exactly -ParameterFilter {
            $Scope -ceq 'CurrentUser' -and @($Entries).Count -eq 1 -and $Entries[0].Name -ceq 'SearchboxTaskbarMode' -and
            $Entries[0].Data -eq $Mode -and $Entries[0].AllowOsProtected
        }
    }

    It 'leaves the search box alone when an update or first sign-in replays the choice' {
        Disable-SynergyWebSearchUser -Toggle ([pscustomobject]@{ LauncherPath = $null; Silent = $true })
        Set-SynergyWebSearchTaskbarMode -Toggle ([pscustomobject]@{ LauncherPath = ''; Silent = $true }) -Mode 2

        Should -Invoke Invoke-SynergyRegistryEntries -Times 0 -Exactly
    }

    It 'shows the search box for Enable before it installs the Bing provider' {
        $companion = Get-Content -LiteralPath (Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles\General\WebSearch.ps1') -Raw
        $enable = [regex]::Match($companion, '(?s)function Enable-SynergyWebSearchUser \{.*?\n\}').Value
        $enable | Should -Match 'Set-SynergyWebSearchTaskbarMode -Toggle \$Toggle -Mode 2'
    }
}
