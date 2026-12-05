<#
.SYNOPSIS
    Starts an executable with the chosen priority class.
.DESCRIPTION
    The RunWithPriority toggle adds Run with priority entries to the context menu of
    executables; they start this script in a hidden window as the signed-in user. It
    creates the selected executable suspended, sets its priority, and only then resumes it.

    Realtime, and any executable that needs administrator rights, go through UAC to this
    same script at its installed path, started again with -Elevated. Declining the UAC
    prompt isn't a failure. Any other failure is shown in a message box, because the
    window is hidden.

    Dot-sourcing the script only defines its functions.
.PARAMETER Priority
    The priority class: Low, BelowNormal, Normal, AboveNormal, High or Realtime.
.PARAMETER TargetPath
    The absolute path of the executable (an .exe file) to start, on a local drive.
.PARAMETER Elevated
    Marks the run that UAC started. It requires an administrator token and the installed
    script path.
.NOTES
    Exit codes:
    0  The executable started, or the user declined the UAC prompt.
    1  The executable didn't start.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Low', 'BelowNormal', 'Normal', 'AboveNormal', 'High', 'Realtime')]
    [string]$Priority,

    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateNotNullOrEmpty()]
    [string]$TargetPath,

    [switch]$Elevated
)

function Resolve-SynergyPriorityTarget {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    if ($Path -cnotmatch '^[A-Za-z]:[\\/]') {
        throw 'The priority target must be an absolute path on a local drive.'
    }

    try {
        $resolvedPath = [IO.Path]::GetFullPath($Path)
    }
    catch {
        throw "The priority target path is invalid: '$Path'."
    }

    if (-not [IO.Path]::GetExtension($resolvedPath).Equals(
            '.exe',
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw "The priority target must be an executable file: '$resolvedPath'."
    }
    if (-not [IO.File]::Exists($resolvedPath)) {
        throw "The priority target does not exist: '$resolvedPath'."
    }

    return $resolvedPath
}

function Get-SynergyPriorityClass {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Low', 'BelowNormal', 'Normal', 'AboveNormal', 'High', 'Realtime')]
        [string]$Name
    )

    # The *_PRIORITY_CLASS process creation flags that CreateProcess and SetPriorityClass
    # take: IDLE, BELOW_NORMAL, NORMAL, ABOVE_NORMAL, HIGH and REALTIME.
    switch ($Name) {
        'Low' { return [uint32]0x00000040 }
        'BelowNormal' { return [uint32]0x00004000 }
        'Normal' { return [uint32]0x00000020 }
        'AboveNormal' { return [uint32]0x00008000 }
        'High' { return [uint32]0x00000080 }
        'Realtime' { return [uint32]0x00000100 }
    }
}

function Get-SynergyPriorityRelaunchArgumentList {
    param(
        [string]$HandlerPath,
        [string]$ExecutablePath,
        [string]$Priority
    )

    return @(
        '-NoLogo'
        '-NoProfile'
        '-NonInteractive'
        '-ExecutionPolicy'
        'Bypass'
        '-File'
        (ConvertTo-SynergyShellWindowsArgument -Value $HandlerPath)
        '-Priority'
        $Priority
        '-TargetPath'
        (ConvertTo-SynergyShellWindowsArgument -Value $ExecutablePath)
        '-Elevated'
    )
}

function Start-SynergyPriorityElevatedHandler {
    param(
        [string]$PowerShellPath,
        [string]$HandlerPath,
        [string]$ExecutablePath,
        [string]$Priority
    )

    if (-not [IO.File]::Exists($PowerShellPath) -or -not [IO.File]::Exists($HandlerPath)) {
        throw 'The elevated launch host or installed handler is missing.'
    }
    # Process.Start keeps the Win32 error of a declined UAC prompt; Start-Process
    # reports only its text.
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $PowerShellPath
    $startInfo.Arguments = (Get-SynergyPriorityRelaunchArgumentList -HandlerPath $HandlerPath `
            -ExecutablePath $ExecutablePath -Priority $Priority) -join ' '
    $startInfo.Verb = 'runas'
    $startInfo.UseShellExecute = $true
    $startInfo.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
    try {
        $child = [Diagnostics.Process]::Start($startInfo)
    }
    catch [ComponentModel.Win32Exception] {
        # ERROR_CANCELLED: the user declined the UAC prompt, which needs no report.
        if ($_.Exception.NativeErrorCode -eq 1223) {
            return
        }
        throw
    }
    if ($null -eq $child) {
        throw 'The elevated priority handler did not start.'
    }
    try {
        $child.WaitForExit()
        if ($child.ExitCode -ne 0) {
            # The elevated handler has already shown why it failed.
            throw [Management.Automation.ErrorRecord]::new(
                [InvalidOperationException]::new(
                    "The elevated priority handler failed with exit code $($child.ExitCode)."),
                'SynergyPriorityElevatedHandlerFailed',
                [Management.Automation.ErrorCategory]::NotSpecified,
                $null)
        }
    }
    finally {
        $child.Dispose()
    }
}

function Start-SynergyPriorityProcess {
    param(
        [string]$ExecutablePath,
        [uint32]$PriorityClass
    )

    Initialize-SynergyNativeType
    [void][Synergy.Native.PriorityLauncher]::Start(
        $ExecutablePath,
        (ConvertTo-SynergyShellWindowsArgument -Value $ExecutablePath),
        [IO.Path]::GetDirectoryName($ExecutablePath),
        $PriorityClass
    )
}

function Start-SynergyPriorityTarget {
    param(
        [string]$ExecutablePath,
        [string]$Priority,
        [uint32]$PriorityClass,
        [string]$PowerShellPath,
        [string]$HandlerPath,
        [bool]$IsAdministrator,
        [switch]$Elevated
    )

    $elevatedLaunch = @{
        PowerShellPath = $PowerShellPath
        HandlerPath    = $HandlerPath
        ExecutablePath = $ExecutablePath
        Priority       = $Priority
    }
    if ($Priority -ceq 'Realtime' -and -not $IsAdministrator) {
        Start-SynergyPriorityElevatedHandler @elevatedLaunch
        return
    }

    try {
        Start-SynergyPriorityProcess -ExecutablePath $ExecutablePath -PriorityClass $PriorityClass
    }
    catch [ComponentModel.Win32Exception] {
        # CreateProcess never shows UAC: an executable that needs administrator
        # rights fails with ERROR_ELEVATION_REQUIRED instead.
        if ($Elevated -or $_.Exception.NativeErrorCode -ne 740) {
            throw
        }
        Start-SynergyPriorityElevatedHandler @elevatedLaunch
    }
}

function Get-SynergyPriorityFailureReason {
    param(
        [Parameter(Mandatory = $true)]
        [Management.Automation.ErrorRecord]$ErrorRecord,

        [string]$FileName
    )

    $exception = $ErrorRecord.Exception
    if ($exception -is [Management.Automation.MethodInvocationException] -and
        $null -ne $exception.InnerException) {
        $exception = $exception.InnerException
    }
    if ($exception -isnot [ComponentModel.Win32Exception]) {
        return $exception.Message
    }
    # The native launcher names only the call that failed; Windows says why.
    $windowsReason = [ComponentModel.Win32Exception]::new($exception.NativeErrorCode).Message
    return '{0} (Windows error {1}).' -f `
        $windowsReason.Replace('%1', $FileName).TrimEnd('.'), $exception.NativeErrorCode
}

function Show-SynergyPriorityLaunchFailure {
    param(
        [Parameter(Mandatory = $true)]
        [Management.Automation.ErrorRecord]$ErrorRecord,

        [string]$TargetPath,

        [string]$Priority
    )

    $fileName = [IO.Path]::GetFileName($TargetPath)
    $reason = Get-SynergyPriorityFailureReason -ErrorRecord $ErrorRecord -FileName $fileName
    # Write-SynergyLog exists only once Synergy.Core is imported, and a failed log write
    # must not stop the message.
    try {
        Write-SynergyLog -Level Error -Message "Couldn't start '$TargetPath' with $Priority priority: $reason" `
            -ErrorRecord $ErrorRecord
    }
    catch {
        $null = $_
    }
    # Runs before the trust bootstrap too, so the message uses .NET and COM only.
    $shell = [Activator]::CreateInstance([Type]::GetTypeFromProgID('WScript.Shell'))
    # 16 shows the error icon and 4096 keeps the box above the window that was clicked.
    [void]$shell.Popup("Couldn't start '$fileName'.`n`n$reason", 0, 'Run with priority', 16 + 4096)
}

function Test-SynergyPriorityAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $principal = [Security.Principal.WindowsPrincipal]::new($identity)
        return $principal.IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator
        )
    }
    finally {
        $identity.Dispose()
    }
}

function Invoke-SynergyPriorityLaunch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Low', 'BelowNormal', 'Normal', 'AboveNormal', 'High', 'Realtime')]
        [string]$Priority,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$TargetPath,

        [switch]$Elevated
    )

    Set-StrictMode -Version 3.0
    $ErrorActionPreference = 'Stop'

    $executablePath = Resolve-SynergyPriorityTarget -Path $TargetPath
    $priorityClass = Get-SynergyPriorityClass -Name $Priority

    $windowsRoot = [Environment]::GetEnvironmentVariable('SystemRoot')
    if ([string]::IsNullOrWhiteSpace($windowsRoot)) {
        throw 'The Windows directory could not be resolved.'
    }
    $handlerPath = [IO.Path]::Combine(
        $windowsRoot,
        'SynergyModules',
        'Scripts',
        'Operations',
        'Invoke-SynergyPriorityLaunch.ps1'
    )
    $powerShellPath = [IO.Path]::Combine(
        $windowsRoot,
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe'
    )
    $isAdministrator = $false

    if ($Elevated -or $Priority -ceq 'Realtime') {
        $isAdministrator = Test-SynergyPriorityAdministrator
        if ([string]::IsNullOrWhiteSpace($PSCommandPath) -or
            -not [IO.Path]::GetFullPath($PSCommandPath).Equals(
                [IO.Path]::GetFullPath($handlerPath),
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw 'Realtime and elevated launches are available only through the installed Synergy handler.'
        }
        if ($Elevated -and -not $isAdministrator) {
            throw 'The elevated priority handler does not have an administrator token.'
        }
    }

    $scriptsRoot = [IO.Path]::GetDirectoryName($PSScriptRoot)
    $trustBootstrap = [IO.Path]::Combine($scriptsRoot, 'Initialize-SynergyPowerShell.ps1')
    if (-not [IO.File]::Exists($trustBootstrap)) {
        throw "The PowerShell trust bootstrap is missing at '$trustBootstrap'."
    }
    . $trustBootstrap

    # Synergy.Core owns the single protected compile of Synergy's native (C#) types. It
    # only defines functions, so it imports cleanly in this medium-integrity host.
    $coreManifest = [IO.Path]::Combine(
        $scriptsRoot, 'Modules', 'Synergy.Core', 'Synergy.Core.psd1'
    )
    if (-not [IO.File]::Exists($coreManifest)) {
        throw "The Synergy.Core manifest is missing at '$coreManifest'."
    }
    Microsoft.PowerShell.Core\Import-Module -Name $coreManifest -ErrorAction Stop

    $shellManifest = [IO.Path]::Combine($scriptsRoot, 'Modules', 'Synergy.Shell', 'Synergy.Shell.psd1')
    if (-not [IO.File]::Exists($shellManifest)) {
        throw "The Synergy.Shell manifest is missing at '$shellManifest'."
    }
    Microsoft.PowerShell.Core\Import-Module -Name $shellManifest -ErrorAction Stop

    Start-SynergyPriorityTarget -ExecutablePath $executablePath -Priority $Priority `
        -PriorityClass $priorityClass -PowerShellPath $powerShellPath -HandlerPath $handlerPath `
        -IsAdministrator $isAdministrator -Elevated:$Elevated
}

if ($MyInvocation.InvocationName -ne '.') {
    try {
        Invoke-SynergyPriorityLaunch @PSBoundParameters
    }
    catch {
        # The handler window is hidden, so a failure would otherwise go unseen.
        if ($_.FullyQualifiedErrorId -cne 'SynergyPriorityElevatedHandlerFailed') {
            Show-SynergyPriorityLaunchFailure -ErrorRecord $_ -TargetPath $TargetPath -Priority $Priority
        }
        exit 1
    }
}
