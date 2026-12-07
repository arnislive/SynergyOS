#Requires -RunAsAdministrator

# Adapted from online-sxs by he3als (GPL-3.0-only).
#
# Interactive shell around the Synergy.Software CBS package engine
# (Install-SynergyCbsPackage / Uninstall-SynergyCbsPackage). This script stays at this
# exact path because toggles start it: Synergy.Security's Set-SynergyDefenderState (through
# Invoke-SynergyDefenderPackageInstaller) and Synergy.Privacy's Set-SynergyTelemetryPackageState
# (through Invoke-SynergyTelemetryPackageOperation). Install phases call the module
# functions directly instead.

param (
	[array]$InstallPackages,
	[array]$UninstallPackages,
	[string]$PackagesPath = "$([Environment]::GetFolderPath('Windows'))\SynergyModules\Packages",
	[switch]$NoInteraction
)

$scriptsRoot = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($PSScriptRoot))
$bootstrap = [IO.Path]::Combine($scriptsRoot, 'Initialize-SynergyPowerShell.ps1')
if (-not [IO.File]::Exists($bootstrap)) { throw "The PowerShell bootstrap is missing at '$bootstrap'." }
. $bootstrap

Set-StrictMode -Version 3.0

if (!([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18')) {
	throw 'This script must be run as TrustedInstaller or SYSTEM.'
}

$windir = [Environment]::GetFolderPath('Windows')
$modulesRoot = Join-Path -Path $scriptsRoot -ChildPath 'Modules'
$cbsRetryScript = Join-Path -Path $scriptsRoot -ChildPath 'Operations\CbsRetry.ps1'
if (!(Test-Path -LiteralPath $cbsRetryScript -PathType Leaf)) {
	throw "Required CBS retry helper '$cbsRetryScript' is missing."
}
$helperItem = Get-Item -LiteralPath $cbsRetryScript -Force -ErrorAction Stop
if (($helperItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
	throw "Required CBS retry helper '$cbsRetryScript' is a reparse point."
}
. $cbsRetryScript -LibraryOnly

Import-Module -Name (Join-Path $modulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $modulesRoot 'Synergy.Software\Synergy.Software.psd1') -Force -ErrorAction Stop
$sys32 = [Environment]::GetFolderPath('System')
$env:path = "$windir;$sys32;$sys32\Wbem;$sys32\WindowsPowerShell\v1.0;" + $env:path
$script:errorLevel = 0
$script:warningLevel = 0
$script:retryPackages = @()
$script:permanentRemoval = $false
$literalPackages = $null

function Get-SynergyPackageExitCode {
	# A removal servicing refused because it keeps the package permanently exits with
	# CBS_E_CANNOT_UNINSTALL (0x800F0825), so a caller can tell that no retry helps.
	if ($script:permanentRemoval) { return -2146498523 }
	return $script:errorLevel
}

function Restart {
	shutdown /f /r /t 0 *>$null
	Start-Sleep 2
	Restart-Computer
	Start-Sleep 2
	Write-SynergyFailure -Text 'Windows did not restart automatically. Restart it yourself to finish.'
	if (!$NoInteraction) { Wait-SynergyExit }
	exit 9000
}

function Finish($failedPackages) {
	$failedPackages = @($failedPackages | Where-Object { $_ })

	Write-Host ''
	if ($failedPackages.Count -gt 0) {
		Write-SynergyPartial -Text "$($failedPackages.Count) package(s) failed to install:"
		Write-SynergyNote -Text ([string[]]@($failedPackages | ForEach-Object { "  - $_" }))

		function NoRestart {
			Write-SynergyRestartNotice -Kind Required
			Write-SynergyNote -Text 'Packages that did install apply after the next restart.'
			if (!$NoInteraction) { Wait-SynergyExit }
		}

		if (@($script:retryPackages).Count -eq 0) {
			Write-SynergyNote -Text 'The failed packages are not eligible for a Safe Mode retry.'
			NoRestart
			exit (Get-SynergyPackageExitCode)
		}
		if ($NoInteraction) {
			NoRestart
			exit (Get-SynergyPackageExitCode)
		}
		if (Read-SynergyYesNo -Question 'Arm a Safe Mode retry for the failed packages and restart now?') {
			$retryPaths = @($script:retryPackages | ForEach-Object { [string]$_.Path })
			[void](Enable-SynergyCbsRetry -Packages $retryPaths)
			Write-SynergyNextStep -Text "Safe Mode retry armed. $(Get-SynergyCbsRetryInstruction)"
			# The retry is armed already, so there's nothing to cancel; this only gives
			# the user time to note the command before Windows restarts into Safe Mode.
			Wait-SynergyContinue -Message 'Press Enter to restart Windows.'
			Write-SynergyStep -Text 'Restarting Windows...'
			Restart
		} else {
			NoRestart
		}

		exit (Get-SynergyPackageExitCode)
	}

	if ($script:errorLevel -gt 0) {
		Write-SynergyPartial -Text "$script:errorLevel package change(s) failed; see above."
	} elseif ($script:warningLevel -gt 0) {
		Write-SynergyPartial -Text "The package change completed with $script:warningLevel warning(s); see above."
	} else {
		Write-SynergySuccess -Text 'The package change completed.'
	}
	if ($NoInteraction) { exit (Get-SynergyPackageExitCode) }
	Write-SynergyRestartNotice -Kind Required
	if (Read-SynergyYesNo -Question 'Restart Windows now?') {
		Write-SynergyStep -Text 'Restarting Windows...'
		Restart
	} else {
		Wait-SynergyExit
		exit (Get-SynergyPackageExitCode)
	}
}

if ($UninstallPackages) {
	$uninstallResult = Uninstall-SynergyCbsPackage -Packages $UninstallPackages
	$script:errorLevel += @($uninstallResult.FailedPackages).Count
	if (@($uninstallResult.PermanentPackages).Count -gt 0) {
		$script:permanentRemoval = $true
		Write-SynergyFailure -Text "Windows keeps $(@($uninstallResult.PermanentPackages) -join ', ') as a permanent part of this Windows installation, so it can't be removed."
	}
	if ((@($uninstallResult.RemovedPackages).Count + @($uninstallResult.FailedPackages).Count) -eq 0) {
		$script:warningLevel++
	} elseif (@($uninstallResult.UnmatchedPatterns).Count -gt 0) {
		$script:warningLevel++
	}

	if (!$InstallPackages) {
		Finish
	}
}

if (!$InstallPackages -and !$literalPackages) {
	Write-SynergyTitle -Text 'Install CBS package' -Explanation 'Installs the CBS packages you choose online, into the running Windows installation.'
	Wait-SynergyContinue

	Write-SynergyStep -Text 'Opening the file dialog to choose CBS package files...'
	Add-Type -AssemblyName System.Windows.Forms
	$openFileDialog = New-Object System.Windows.Forms.OpenFileDialog
	$openFileDialog.Multiselect = $true
	$openFileDialog.Filter = "CBS Package Files (*.cab)|*.cab"
	$openFileDialog.Title = "Select a CBS Package File"
	if ($openFileDialog.ShowDialog() -ne 'OK') {
		exit
	}
	$literalPackages = @($openFileDialog.FileNames)
}

try {
	if ($literalPackages) {
		$installResult = Install-SynergyCbsPackage -Packages $literalPackages -LiteralPaths -NonInteractive:$NoInteraction
	} else {
		$installResult = Install-SynergyCbsPackage -Packages $InstallPackages -PackagesPath $PackagesPath -NonInteractive:$NoInteraction
	}
} catch {
	# Zero CABs matched, or a NoInteraction failure after the module armed a retry.
	Write-SynergyFailure -Text $_.Exception.Message
	$script:errorLevel++
	if (!$NoInteraction) { Wait-SynergyExit }
	exit (Get-SynergyPackageExitCode)
}

$script:errorLevel += @($installResult.FailedPackages).Count
$script:warningLevel += @($installResult.UnmatchedPatterns).Count
$script:retryPackages = @($installResult.RetryPackages)

Finish $installResult.FailedPackages
