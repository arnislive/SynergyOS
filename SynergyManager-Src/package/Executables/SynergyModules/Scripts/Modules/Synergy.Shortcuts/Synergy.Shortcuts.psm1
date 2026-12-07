# Synergy.Shortcuts: shortcut (.lnk) creation module.
# Synergy.Native types come from Synergy.Core, which owns Synergy's only C# compile.
$coreManifest = Join-Path -Path $PSScriptRoot -ChildPath '..\Synergy.Core\Synergy.Core.psd1'
if (-not (Test-Path -LiteralPath $coreManifest -PathType Leaf)) {
    throw "Required Synergy.Core manifest '$coreManifest' is missing."
}
# No -Force: a nested forced import unloads the caller's copy in Windows PowerShell 5.1.
Import-Module -Name $coreManifest -ErrorAction Stop

function Set-SynergyShortcutAppUserModelId {
    <#
    .SYNOPSIS
        Writes System.AppUserModel.ID into a shortcut's property store, which
        WScript.Shell can't set, so the taskbar and notifications group the program
        under that ID.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$AppUserModelId
    )

    Initialize-SynergyNativeType

    [Synergy.Native.ShortcutPropertyStore]::SetAppUserModelId(
        $Path,
        $AppUserModelId
    )
}

function Resolve-SynergyShortcutPath {
    <#
    .SYNOPSIS
        Returns the full form of a drive or UNC path, and throws if it's relative or,
        unless AllowMissing is set, doesn't exist as the requested type.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Description,

        [ValidateSet('Any', 'File', 'Directory')]
        [string]$PathType = 'Any',

        [switch]$AllowMissing
    )

    $isDrivePath = $Path -cmatch '\A[A-Za-z]:[\\/]'
    $isUncPath = $Path -match '\A\\\\[^\\]+\\[^\\]+'
    if (-not $isDrivePath -and -not $isUncPath) {
        throw "$Description must be a fully qualified path: '$Path'."
    }

    try {
        $fullPath = [System.IO.Path]::GetFullPath($Path)
    }
    catch {
        throw "$Description is not a valid path: '$Path'. $($_.Exception.Message)"
    }

    if ($AllowMissing) {
        return $fullPath
    }

    $exists = switch ($PathType) {
        'File' { [System.IO.File]::Exists($fullPath) }
        'Directory' { [System.IO.Directory]::Exists($fullPath) }
        default {
            [System.IO.File]::Exists($fullPath) -or
                [System.IO.Directory]::Exists($fullPath)
        }
    }
    if (-not $exists) {
        throw "$Description was not found: '$fullPath'."
    }

    return $fullPath
}

function New-SynergyShortcut {
    <#
    .SYNOPSIS
        Creates or replaces a .lnk shortcut and checks that the file exists afterwards.
    .PARAMETER Source
        The fully qualified path of the existing file or folder the shortcut opens.
    .PARAMETER Destination
        The fully qualified path of the .lnk file. Its folder must exist.
    .PARAMETER WorkingDir
        The folder to start in; by default the folder that holds Source.
    .PARAMETER Arguments
        The command-line arguments passed to Source.
    .PARAMETER Icon
        The icon location, as 'path,index'.
    .PARAMETER AppUserModelId
        An AppUserModelID to store in the shortcut. Windows allows at most 128
        characters and no spaces.
        https://learn.microsoft.com/windows/win32/shell/appids
    .PARAMETER IfExist
        Replaces the shortcut only when it already exists, and otherwise does nothing.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Destination,

        [ValidateNotNullOrEmpty()]
        [string]$WorkingDir,

        [AllowEmptyString()]
        [string]$Arguments = '',

        [ValidateNotNullOrEmpty()]
        [string]$Icon,

        [ValidateLength(1, 128)]
        [ValidatePattern('^\S+$')]
        [string]$AppUserModelId,

        [switch]$IfExist
    )

    $sourcePath = Resolve-SynergyShortcutPath -Path $Source -Description 'Shortcut source'
    $destinationPath = Resolve-SynergyShortcutPath `
        -Path $Destination `
        -Description 'Shortcut destination' `
        -AllowMissing

    if (-not [string]::Equals(
            [System.IO.Path]::GetExtension($destinationPath),
            '.lnk',
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Shortcut destination must use the '.lnk' extension: '$destinationPath'."
    }

    if ($IfExist -and -not [System.IO.File]::Exists($destinationPath)) {
        return
    }

    $destinationDirectory = [System.IO.Path]::GetDirectoryName($destinationPath)
    [void](Resolve-SynergyShortcutPath `
            -Path $destinationDirectory `
            -Description 'Shortcut destination directory' `
            -PathType Directory)

    if ([string]::IsNullOrWhiteSpace($WorkingDir)) {
        $WorkingDir = [System.IO.Path]::GetDirectoryName($sourcePath)
    }
    $workingDirectoryPath = Resolve-SynergyShortcutPath `
        -Path $WorkingDir `
        -Description 'Shortcut working directory' `
        -PathType Directory

    if (-not $PSCmdlet.ShouldProcess($destinationPath, "Create shortcut to '$sourcePath'")) {
        return
    }

    $shell = $null
    $shortcut = $null
    try {
        $shell = New-Object -ComObject WScript.Shell -ErrorAction Stop
        $shortcut = $shell.CreateShortcut($destinationPath)
        $shortcut.TargetPath = $sourcePath
        $shortcut.WorkingDirectory = $workingDirectoryPath
        $shortcut.Arguments = $Arguments
        if (-not [string]::IsNullOrWhiteSpace($Icon)) {
            $shortcut.IconLocation = $Icon
        }
        $shortcut.Save()
    }
    finally {
        if ($null -ne $shortcut -and
            [System.Runtime.InteropServices.Marshal]::IsComObject($shortcut)) {
            [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut)
        }
        if ($null -ne $shell -and
            [System.Runtime.InteropServices.Marshal]::IsComObject($shell)) {
            [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)
        }
    }

    # WScript.Shell keeps the link open until its COM objects are released.
    # Reopen it through IShellLink only after that lifecycle is complete.
    if (-not [string]::IsNullOrWhiteSpace($AppUserModelId)) {
        Set-SynergyShortcutAppUserModelId -Path $destinationPath `
            -AppUserModelId $AppUserModelId
    }

    if (-not [System.IO.File]::Exists($destinationPath)) {
        throw "WScript.Shell did not create the shortcut '$destinationPath'."
    }
}

function Get-SynergyShortcutTarget {
    <#
    .SYNOPSIS
        Returns the target path of a .lnk shortcut, or $null when it can't be read.
    .PARAMETER Path
        The fully qualified .lnk path.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    if (-not [System.IO.File]::Exists($Path)) {
        return $null
    }

    $shell = $null
    $shortcut = $null
    try {
        $shell = New-Object -ComObject WScript.Shell -ErrorAction Stop
        $shortcut = $shell.CreateShortcut($Path)
        return [string]$shortcut.TargetPath
    }
    catch {
        return $null
    }
    finally {
        if ($null -ne $shortcut -and
            [System.Runtime.InteropServices.Marshal]::IsComObject($shortcut)) {
            [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut)
        }
        if ($null -ne $shell -and
            [System.Runtime.InteropServices.Marshal]::IsComObject($shell)) {
            [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)
        }
    }
}

function Remove-SynergyShortcut {
    <#
    .SYNOPSIS
        Removes a .lnk shortcut, optionally only when it points at a given target.
    .DESCRIPTION
        A shortcut whose target can't be read or doesn't match is left alone, so a
        same-named shortcut that belongs to another program is never removed.
    .PARAMETER Path
        The fully qualified .lnk path.
    .PARAMETER TargetPath
        When set, the shortcut is removed only if it opens this file or folder.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Path,

        [string]$TargetPath
    )

    if (-not [System.IO.File]::Exists($Path)) {
        return $false
    }

    $target = Get-SynergyShortcutTarget -Path $Path
    if ([string]::IsNullOrWhiteSpace($target)) {
        return $false
    }
    if (-not [string]::IsNullOrWhiteSpace($TargetPath) -and
        -not [string]::Equals(
            $target.TrimEnd('\'),
            $TargetPath.TrimEnd('\'),
            [System.StringComparison]::OrdinalIgnoreCase
        )) {
        return $false
    }

    if (-not $PSCmdlet.ShouldProcess($Path, 'Remove shortcut')) {
        return $false
    }

    Remove-Item -LiteralPath $Path -Force
    return -not [System.IO.File]::Exists($Path)
}

Export-ModuleMember -Function New-SynergyShortcut, Get-SynergyShortcutTarget, Remove-SynergyShortcut
