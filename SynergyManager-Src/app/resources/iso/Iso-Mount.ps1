# Build-Iso.ps1 and Write-Usb.ps1 dot-source this, elevated from their protected media
# job folder, to read a Windows ISO through the drive Windows mounts it as, and to export
# the images of its Windows image. Each worker defines Fail, which writes a typed reason
# for the app and throws.

# Windows can mount an ISO before its volume has a drive letter, and gives it none where
# automatic mounting is off. The volume is read again every half second for up to about
# 30 seconds, and after about 10 an image Synergy mounted itself gets a free letter.
$script:SynergyIsoLetterPolls = 60
$script:SynergyIsoLetterAssignAfter = 20
# Drive letters Synergy gave its own mounts, by image path, to take back before ejecting.
$script:SynergyIsoLetters = @{}
# The longest any one storage call may take. A storage provider that stops answering
# otherwise holds the worker for minutes, then fails with an unrelated error.
$script:SynergyIsoStorageTimeout = 120
$script:SynergyIsoSession = $null

# The storage cmdlets run as jobs on one local session with that operation timeout.
# Windows doesn't apply the timeout to every call over a local session, so
# Receive-SynergyIsoStorage also waits for each job no longer than that.
function Get-SynergyIsoStorageParameters {
    if ($null -eq $script:SynergyIsoSession) { $script:SynergyIsoSession = New-CimSession -OperationTimeoutSec $script:SynergyIsoStorageTimeout }
    return @{ CimSession = $script:SynergyIsoSession; AsJob = $true; ErrorAction = 'Continue' }
}

# The output of a storage job, or its error. A job still running at the deadline throws a
# TimeoutException and is left alone: stopping a call the provider doesn't answer can
# wait as long. $Action names the call in the message, such as 'mounting the ISO'.
function Receive-SynergyIsoStorage($Job, [string]$Action) {
    $timeout = $script:SynergyIsoStorageTimeout
    $clock = [Diagnostics.Stopwatch]::StartNew()
    if (-not (Wait-Job -Job $Job -Timeout $timeout)) {
        throw [TimeoutException]::new("Windows didn't finish $Action within $timeout seconds.")
    }
    try { Receive-Job -Job $Job -ErrorAction Stop }
    catch {
        # The session's own timeout ends the call with an error of its own.
        if ($clock.Elapsed.TotalSeconds -ge $timeout - 5) {
            throw [TimeoutException]::new("Windows didn't finish $Action within $timeout seconds: $($_.Exception.Message)")
        }
        throw
    }
    finally { Remove-Job -Job $Job -Force }
}

# vdrvroot enumerates the virtual DVD drive a mounted ISO becomes, and cdrom drives it.
# With either disabled (Start 4), Windows mounts no ISO once the PC restarts: the mount
# fails, or waits for a drive that never starts. Until that restart a driver already
# loaded still works, so this explains a failure and never stops a mount by itself.
function Assert-SynergyIsoDrivers {
    $disabled = @(foreach ($name in @('vdrvroot', 'cdrom')) {
        $service = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$name" -Name Start -ErrorAction SilentlyContinue
        if ($null -ne $service -and [int]$service.Start -eq 4) { $name }
    })
    if ($disabled.Count) {
        Fail 'iso-mount-drivers' "Windows can't mount an ISO while these drivers are disabled (Start 4): $($disabled -join ', '). Turn them back on and restart the PC."
    }
}

# The TimeoutException a storage call ended with, through any exception that wraps it.
function Get-SynergyIsoTimeout($Failure) {
    for ($exception = $Failure.Exception; $null -ne $exception; $exception = $exception.InnerException) {
        if ($exception -is [TimeoutException]) { return $exception }
    }
    return $null
}

# How the file at $Path is stored; nothing known when Windows can't say.
function Get-SynergyIsoFileAttributes([string]$Path) {
    try { return [IO.File]::GetAttributes($Path) } catch { return [IO.FileAttributes]::Normal }
}

# Stops the worker with the reason Windows couldn't read or mount the image at $ImagePath,
# from the error it gave ($Failure): disabled drivers, a call that didn't finish, or a
# file stored in a way Windows doesn't mount. -OwnFile for an image this worker wrote,
# which copying wouldn't change.
function Resolve-SynergyIsoMountFailure([string]$ImagePath, $Failure, [switch]$OwnFile) {
    Assert-SynergyIsoDrivers
    $timeout = Get-SynergyIsoTimeout $Failure
    if ($null -ne $timeout) { Fail 'iso-mount-timeout' $timeout.Message }
    $cause = $Failure.Exception.Message
    # Windows mounts only files stored uncompressed, unencrypted and not sparse, as a
    # partly allocated download can be. The user's file is left as it is.
    $attributes = Get-SynergyIsoFileAttributes $ImagePath
    $stored = @(foreach ($flag in @('Compressed', 'Encrypted', 'SparseFile')) { if ($attributes -band [IO.FileAttributes]::$flag) { $flag } })
    if ($stored.Count -and -not $OwnFile) {
        Fail 'iso-mount-file' "Windows couldn't mount '$ImagePath', which is stored $($stored -join ', '): $cause Copy it to a new file."
    }
    Fail 'iso-mount' "Windows couldn't mount '$ImagePath': $cause"
}

# The image object for $ImagePath. Windows can refuse even to read an image it can't
# mount. -Quiet leaves any other failure to the mount that follows.
function Get-SynergyIsoImage([string]$ImagePath, [switch]$Quiet) {
    try {
        $parameters = Get-SynergyIsoStorageParameters
        return (Receive-SynergyIsoStorage (Get-DiskImage -ImagePath $ImagePath @parameters) 'reading the ISO')
    }
    catch {
        if ($Quiet -and $null -eq (Get-SynergyIsoTimeout $_)) { return $null }
        Resolve-SynergyIsoMountFailure $ImagePath $_
    }
}

# Mounts the image at $ImagePath and returns its image object; a failure is explained by
# Resolve-SynergyIsoMountFailure.
function Mount-SynergyIso([string]$ImagePath, [switch]$ReadOnly, [switch]$OwnFile) {
    try {
        $parameters = Get-SynergyIsoStorageParameters
        if ($ReadOnly) { $parameters.Access = 'ReadOnly' }
        return (Receive-SynergyIsoStorage (Mount-DiskImage -ImagePath $ImagePath -PassThru @parameters) 'mounting the ISO')
    }
    catch { Resolve-SynergyIsoMountFailure $ImagePath $_ -OwnFile:$OwnFile }
}

# The volumes of the image at $ImagePath, from a fresh image object: the one
# Mount-DiskImage returns can predate its volume.
function Get-SynergyIsoVolumes([string]$ImagePath) {
    $parameters = Get-SynergyIsoStorageParameters
    $image = Receive-SynergyIsoStorage (Get-DiskImage -ImagePath $ImagePath @parameters) 'reading the ISO'
    Receive-SynergyIsoStorage (Get-Volume -DiskImage $image @parameters) "reading the ISO's volume"
}

# What the log needs to tell a late letter from a missing filesystem.
function Format-SynergyIsoVolumes($Volumes) {
    $Volumes = @($Volumes)
    $described = @($Volumes | ForEach-Object {
        $letter = if ($_.DriveLetter) { [string]$_.DriveLetter } else { 'none' }
        $fileSystem = if ($_.FileSystem) { [string]$_.FileSystem } else { 'none' }
        "FileSystem=$fileSystem, DriveLetter=$letter, HealthStatus=$($_.HealthStatus), OperationalStatus=$($_.OperationalStatus)"
    })
    return "$($Volumes.Count) volume(s)" + $(if ($described.Count) { ': [' + ($described -join '; ') + ']' } else { '' })
}

# The highest letter from Z: to D: that isn't in use, as mount roots such as 'E:\'.
function Get-SynergyIsoFreeLetter([string[]]$Used) {
    foreach ($code in 90..68) {
        $root = [string][char]$code + ':\'
        if ($Used -notcontains $root) { return $root }
    }
    throw 'Every drive letter from D: to Z: is in use.'
}

function Initialize-SynergyIsoMountPoint {
    if ('SynergyIsoMountPoint' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
public static class SynergyIsoMountPoint {
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
 static extern bool SetVolumeMountPointW(string mountPoint, string volumeName);
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
 static extern bool DeleteVolumeMountPointW(string mountPoint);
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
 static extern bool GetVolumeNameForVolumeMountPointW(string mountPoint, StringBuilder name, uint length);
 public static void Add(string root, string volume) {
  if (!SetVolumeMountPointW(root, volume)) throw new Win32Exception(Marshal.GetLastWin32Error());
 }
 public static void Remove(string root) {
  if (!DeleteVolumeMountPointW(root)) throw new Win32Exception(Marshal.GetLastWin32Error());
 }
 public static string Volume(string root) {
  var name = new StringBuilder(64);
  if (!GetVolumeNameForVolumeMountPointW(root, name, (uint)name.Capacity)) throw new Win32Exception(Marshal.GetLastWin32Error());
  return name.ToString();
 }
}
'@
}

# Gives the volume of the image Synergy mounted a free drive letter, and remembers it so
# Dismount-SynergyIso takes it back before ejecting the image.
function Add-SynergyIsoLetter([string]$ImagePath, [string]$VolumePath) {
    if ($VolumePath -notmatch '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\$') { throw "Windows didn't give the ISO's volume a stable path: '$VolumePath'." }
    Initialize-SynergyIsoMountPoint
    $root = Get-SynergyIsoFreeLetter ([Environment]::GetLogicalDrives())
    [SynergyIsoMountPoint]::Add($root, $VolumePath)
    $script:SynergyIsoLetters[$ImagePath] = [pscustomobject]@{ Root = $root; Volume = $VolumePath }
    return $root
}

# Takes back the letter Add-SynergyIsoLetter gave, while it still names the same volume.
function Remove-SynergyIsoLetter([string]$ImagePath) {
    $letter = $script:SynergyIsoLetters[$ImagePath]
    if ($null -eq $letter) { return }
    $script:SynergyIsoLetters.Remove($ImagePath)
    Initialize-SynergyIsoMountPoint
    if ([SynergyIsoMountPoint]::Volume($letter.Root) -ieq $letter.Volume) { [SynergyIsoMountPoint]::Remove($letter.Root) }
}

# The root of the one volume, with a drive letter, of the image at $ImagePath, whose
# image object is $Disk. $Owned when this worker mounted it, so it may give it a letter.
function Get-SynergyIsoRoot {
    param([string]$ImagePath, $Disk, [switch]$Owned)
    try {
        $parameters = Get-SynergyIsoStorageParameters
        $volumes = @(Receive-SynergyIsoStorage (Get-Volume -DiskImage $Disk @parameters) "reading the ISO's volume")
        $lettered = @($volumes | Where-Object DriveLetter)
        $assigned = ''
        $queryError = ''
        for ($poll = 1; $lettered.Count -ne 1; $poll++) {
            if ($poll -gt $script:SynergyIsoLetterPolls) {
                Assert-SynergyIsoDrivers
                $detail = (Format-SynergyIsoVolumes $volumes) + $assigned + $queryError
                Fail 'iso-mount' "Windows mounted '$ImagePath', but it has no single volume with a drive letter after about $([int]($script:SynergyIsoLetterPolls / 2)) seconds. $detail"
            }
            # A volume without a filesystem is no drive to read, whatever its letter.
            if ($Owned -and -not $assigned -and $poll -gt $script:SynergyIsoLetterAssignAfter -and
                $volumes.Count -eq 1 -and $volumes[0].FileSystem -and -not $volumes[0].DriveLetter) {
                try { $assigned = " Synergy gave it $(Add-SynergyIsoLetter $ImagePath ([string]$volumes[0].Path))." }
                catch { $assigned = " Synergy couldn't give it a drive letter: $($_.Exception.Message)" }
            }
            else { Start-Sleep -Milliseconds 500 }
            try { $volumes = @(Get-SynergyIsoVolumes $ImagePath); $queryError = '' }
            catch [TimeoutException] { throw }
            catch { $volumes = @(); $queryError = " The last query failed: $($_.Exception.Message)" }
            $lettered = @($volumes | Where-Object DriveLetter)
        }
        return "$($lettered[0].DriveLetter):\"
    }
    catch [TimeoutException] {
        Assert-SynergyIsoDrivers
        Fail 'iso-mount-timeout' $_.Exception.Message
    }
}

# Ejects the image at $ImagePath, taking back any letter Synergy gave it first. A failure
# is written and the worker carries on, without a marker that would replace the reason
# it's failing for, unless the caller needs the image released.
function Dismount-SynergyIso([string]$ImagePath, [switch]$Required) {
    try { Remove-SynergyIsoLetter $ImagePath }
    catch { [Console]::Error.WriteLine("Couldn't take back the drive letter Synergy gave '$ImagePath'. $_") }
    try {
        $parameters = Get-SynergyIsoStorageParameters
        $null = Receive-SynergyIsoStorage (Dismount-DiskImage -ImagePath $ImagePath @parameters) 'ejecting the ISO'
    }
    catch {
        if ($Required) { throw }
        [Console]::Error.WriteLine("Couldn't eject '$ImagePath'. $($_.Exception.Message)")
    }
}

# Whether a DISM cmdlet failed for want of native code of this process's architecture
# (0x8007000B), as on Arm64 Windows, where Synergy Manager and its workers run as x64.
function Test-SynergyWrongArchitecture($Failure) {
    for ($exception = $Failure.Exception; $null -ne $exception; $exception = $exception.InnerException) {
        if ($exception -is [BadImageFormatException] -or $exception.HResult -eq -2147024885) { return $true }
    }
    return $false
}

# Exports one image with Windows' own DISM, which runs natively whatever this process's
# architecture, with the same compression and integrity check as Export-WindowsImage.
function Invoke-SynergyDismExport([string]$SourceImage, [int]$Index, [string]$DestinationImage, [string]$Dism = (Join-Path ([Environment]::GetFolderPath('System')) 'dism.exe')) {
    # DISM reports on standard output; its standard error goes to the worker's log as it is.
    $output = @(& $Dism /English /Export-Image "/SourceImageFile:$SourceImage" "/SourceIndex:$Index" "/DestinationImageFile:$DestinationImage" /Compress:max /CheckIntegrity)
    if ($LASTEXITCODE -ne 0) {
        throw "DISM couldn't export image $Index (exit code $LASTEXITCODE): $((@($output | Where-Object { "$_".Trim() }) | Select-Object -Last 3) -join ' ')"
    }
}

# Exports the images at $Indexes of $SourceImage, in that order, into $DestinationImage
# with maximum compression and an integrity check, running $Checkpoint, which may stop
# the worker, before each. Where the DISM module can't run in this process, dism.exe
# exports them all again: the cmdlet can fail after writing an image, so the partial
# file goes first.
function Export-SynergyWindowsImages([string]$SourceImage, [string]$DestinationImage, [int[]]$Indexes, [scriptblock]$Checkpoint) {
    try {
        foreach ($index in $Indexes) {
            & $Checkpoint
            Export-WindowsImage -SourceImagePath $SourceImage -SourceIndex $index -DestinationImagePath $DestinationImage -CompressionType Max -CheckIntegrity -ErrorAction Stop | Out-Null
        }
    }
    catch {
        if (-not (Test-SynergyWrongArchitecture $_)) { throw }
        [Console]::Error.WriteLine("The DISM module can't run in this process, so dism.exe exports the images: $($_.Exception.Message)")
        if (Test-Path -LiteralPath $DestinationImage) { Remove-Item -LiteralPath $DestinationImage -Force }
        foreach ($index in $Indexes) {
            & $Checkpoint
            Invoke-SynergyDismExport $SourceImage $index $DestinationImage
        }
    }
}