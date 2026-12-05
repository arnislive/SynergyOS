# Companion for the WebSearch toggle: turns web search and search highlights on or off, and
# installs the Bing search provider for Enable. The machine functions run as Administrator
# when you run a launcher, when the install applies Disable and when an update replays the
# recorded state. The user functions run in your own unelevated process after either state,
# and are replayed for each new account at first sign-in and for each account after an update.

function Set-SynergyWebSearchTaskbarMode {
    # The taskbar search box is part of the user's layout, so only a launcher run changes
    # it. A replay, which has no launcher, keeps the box the way the user left it.
    param($Toggle, [Parameter(Mandatory = $true)][int]$Mode)

    if ([string]::IsNullOrWhiteSpace([string]$Toggle.LauncherPath)) {
        return
    }
    # Windows can protect this value; the search box then stays as it was.
    Invoke-SynergyRegistryEntries -Scope CurrentUser -Entries @(
        @{ Path = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Search'; Name = 'SearchboxTaskbarMode'; Type = 'DWord'; Data = $Mode; AllowOsProtected = $true }
    )
}

function Disable-SynergyWebSearchUser {
    param($Toggle)

    Set-SynergyWebSearchTaskbarMode -Toggle $Toggle -Mode 1
}

function Disable-SynergyWebSearchMachine {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Shell
    Set-SynergySettingsPageVisibility -Operation hide -Page search-permissions -NoProcessCleanup

    Import-SynergyModule -Name Synergy.Appx
    Invoke-SynergyAppxRemovalPlan -Definition @(
        [pscustomobject]@{
            Name         = 'Microsoft.BingSearch*'
            Option       = $null
            IgnoreErrors = $false
        }
    )
}

function Enable-SynergyWebSearchMachine {
    param($Toggle)

    $locationKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'
    $useLocation = $null
    if (-not $Toggle.Silent) {
        $useLocation = Read-SynergyYesNo -Question 'Let web search use your location for local results?'
    }
    if ($useLocation -eq $true) {
        Remove-SynergyRegistryValue -Path $locationKey -Name 'AllowSearchToUseLocation'
    }
    elseif ($useLocation -eq $false) {
        Set-SynergyRegistryValue -Path $locationKey `
            -Name 'AllowSearchToUseLocation' -Type DWord -Data 0
    }

    # Stopped search indexing shows a graphical bug in web search.
    $wsearch = Get-Service -Name wsearch -ErrorAction Stop
    if ($wsearch.Status -eq 'Stopped') {
        $enableIndexing = $false
        if (-not $Toggle.Silent) {
            Write-SynergyWarning -Text 'Search indexing is stopped, which causes a display bug in web search.'
            $enableIndexing = Read-SynergyYesNo -Question 'Turn on full search indexing to avoid it?'
        }
        if ($enableIndexing) {
            Write-SynergyStep -Text 'Enabling full search indexing...'
            Import-SynergyModule -Name Synergy.Search
            Set-SynergyIndexingMachineState -State Full -PreservePowerModes
            # Full indexing was explicitly requested and successfully applied. Keep
            # its independent record consistent so upgrade replay preserves it.
            Set-SynergyToggleState -Name Indexing -State 2 -StateRoot $Toggle.StateRoot
        }
    }

    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Enabling web search and search highlights...'
    }
    Import-SynergyModule -Name Synergy.Shell
    Set-SynergySettingsPageVisibility -Operation unhide -Page search-permissions -NoProcessCleanup
}

function Enable-SynergyWebSearchUser {
    param($Toggle)

    # Search highlights show in the search box.
    Set-SynergyWebSearchTaskbarMode -Toggle $Toggle -Mode 2
    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Installing the Bing search provider from the Microsoft Store...'
    }
    Import-SynergyModule -Name Synergy.Download
    $wingetPath = Get-SynergyTrustedWingetPath
    Assert-SynergyTrustedWingetSource -WingetPath $wingetPath -Name msstore
    [void](Invoke-SynergyToggleNativeCommand `
            -FilePath $wingetPath `
            -ArgumentList ([string[]]@(
                    'install'
                    '--exact'
                    '--id'
                    '9NZBF4GT040C'
                    '--source'
                    'msstore'
                    '--uninstall-previous'
                    '--silent'
                    '--accept-source-agreements'
                    '--accept-package-agreements'
                    '--disable-interactivity'
                )) `
            -AllowedExitCodes ([int[]]@(0)))
}
