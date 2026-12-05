# Companion for the ProcessExplorer toggle: installs Sysinternals Process Explorer in place of
# Task Manager, or uninstalls it. The install and uninstall functions run as Administrator
# when you run a launcher and when an update replays the recorded state.
# Test-SynergyProcessExplorerReplayApplicable decides during that replay whether Enable still
# applies. Set-SynergyProcessExplorerUserPreference runs in your own unelevated process after
# Enable, and is replayed for each new account at first sign-in.

function Get-SynergyProcessExplorerHelperPath {
    # ProcessExplorer-Package.ps1 is a function library; each action dot-sources it
    # into its own scope before calling the package operations.
    param($Toggle)

    $helper = Join-Path -Path $Toggle.OperationsPath -ChildPath 'ProcessExplorer-Package.ps1'
    if (-not [IO.File]::Exists($helper)) {
        throw "ProcessExplorer: the package helper is missing at '$helper'."
    }

    return $helper
}

function Install-SynergyProcessExplorer {
    param($Toggle)

    . (Get-SynergyProcessExplorerHelperPath -Toggle $Toggle)

    # Silent upgrades preserve the current driver state. An earlier explicit disable
    # already persists; package ownership metadata remains available for uninstall.
    $disablePcw = $false
    if (-not $Toggle.Silent) {
        $layout = Get-SynergyProcessExplorerLayout
        $pcwStart = Get-SynergyProcessExplorerPcwStart -PcwPath $layout.PcwPath
        if ($pcwStart -in @(0, 1)) {
            Write-SynergyNote -Text 'The Windows boot driver pcw stays enabled.'
        }
        else {
            Write-SynergyNote -Text "The 'pcw' service is used by Task Manager and performance counters; disabling it can make some performance tools misbehave."
            $disablePcw = Read-SynergyYesNo -Question 'Disable the pcw service anyway?'
        }
        Write-SynergyStep -Text 'Downloading and installing Process Explorer...'
    }

    Install-SynergyProcessExplorerPackage -DisablePcw:$disablePcw
}

function Test-SynergyProcessExplorerReplayApplicable {
    # Another program can take over Task Manager's IFEO Debugger after Synergy installed
    # Process Explorer, as third-party Task Manager launchers do. Enable refuses to
    # replace it, so an update retires the record and leaves that launcher alone instead.
    param($Toggle)

    . (Get-SynergyProcessExplorerHelperPath -Toggle $Toggle)
    $layout = Get-SynergyProcessExplorerLayout
    $debugger = Get-SynergyProcessExplorerDebugger -IfeoPath $layout.IfeoPath
    if ($debugger.Exists -and
        -not (Test-SynergyProcessExplorerDebuggerValue -State $debugger -ExpectedPath $layout.BinaryPath)) {
        Write-SynergyLog -Message ("Task Manager opens '$($debugger.Value)' instead of Synergy's Process Explorer, " +
            'so Process Explorer is not re-applied and that program stays as it is.')
        return $false
    }
    return $true
}

function Set-SynergyProcessExplorerUserPreference {
    param($Toggle)

    . (Get-SynergyProcessExplorerHelperPath -Toggle $Toggle)
    Write-SynergyProcessExplorerUserPreference
}

function Uninstall-SynergyProcessExplorer {
    param($Toggle)

    . (Get-SynergyProcessExplorerHelperPath -Toggle $Toggle)

    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Uninstalling Process Explorer and restoring Task Manager...'
    }
    Uninstall-SynergyProcessExplorerPackage
}
