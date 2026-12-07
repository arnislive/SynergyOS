<#
.SYNOPSIS
    Lists USB drives, checks an ISO, writes Windows installation media to a drive, and
    ejects it.
.DESCRIPTION
    The elevated USB worker. The media boots from the ISO's own Microsoft-signed UEFI
    files; a WIM over 4 GiB is split for FAT32. Request values are data, and a disk
    number alone never authorises a write: the drive's identity must still match what
    the user confirmed.

    Synergy Manager stages it in a protected media job folder (see Stage-App.ps1) and runs
    it elevated with -File. It writes lines for the app on standard output:
    SYNERGY_PROGRESS with the stage and bytes done, SYNERGY_ERROR with a typed failure
    reason, and SYNERGY_RESULT with the outcome. A file named cancel in the job folder
    stops the job at the next checkpoint.
.PARAMETER RequestFile
    The request Synergy Manager writes in the job folder: the confirmed drive, the source
    ISO, the app and the Synergy package's supported builds.
.PARAMETER Operation
    List reports USB drives, marking those too small to write. Check reads the source
    ISO, without a drive, and reports the bytes a write copies, or that it's busy while
    another worker writes or ejects. Write erases the confirmed drive, writes and
    verifies the media, then ejects the drive. Eject ejects the confirmed drive again
    after Windows refused.
.NOTES
    Exit codes: 0 done, 1 failed or cancelled. The error is on standard error and in
    error.txt in the job folder.
#>
param(
    [Parameter(Mandatory=$true)][string]$RequestFile,
    [ValidateSet('List','Check','Write','Eject')][string]$Operation = 'List'
)
# This elevated worker must never autoload a module from an inherited user path.
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
$ErrorActionPreference = 'Stop'
# The app reads stdout as UTF-8; volume labels and drive names are not ASCII-only.
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$ProgressPreference = 'SilentlyContinue'

# A typed reason the app turns into advice; the message goes to the log. The app
# reads a marker as the reason the job failed, so a caller that handles the failure
# itself, without ending the job, passes -Quiet.
function Fail([string]$Reason, [string]$Message, [switch]$Quiet) {
    if (-not $Quiet) { [Console]::Out.WriteLine("SYNERGY_ERROR:$Reason") }
    throw $Message
}
. (Join-Path $PSScriptRoot 'Iso-Mount.ps1')

function Read-SynergyUsbRequest {
    param([string]$Path)
    # The app writes UTF-8 without a byte order mark; Get-Content would read it as ANSI.
    return ([IO.File]::ReadAllText($Path) | ConvertFrom-Json)
}

function Get-SynergyUsbIdentity {
    param($Disk, [switch]$IncludeVolumes)
    [pscustomobject]@{
        number = [int]$Disk.Number
        name = [string]$Disk.FriendlyName
        serial = ([string]$Disk.SerialNumber).Trim()
        uniqueId = ([string]$Disk.UniqueId).Trim()
        path = [string]$Disk.Path
        size = [long]$Disk.Size
        # Always an array, so the app reads one letter as a list too.
        letters = @(if ($IncludeVolumes) {
            Get-Partition -DiskNumber $Disk.Number -ErrorAction SilentlyContinue | Get-Volume -ErrorAction SilentlyContinue |
                Where-Object { $_.DriveLetter } | ForEach-Object { [string]$_.DriveLetter }
        })
    }
}

# Every rule but the smallest size, so the list can show a drive too small to use.
function Test-SynergyUsbCandidate {
    param($Disk)
    return ($null -ne $Disk -and [string]$Disk.BusType -eq 'USB' -and
        -not $Disk.IsBoot -and -not $Disk.IsSystem -and -not $Disk.IsReadOnly -and
        -not $Disk.IsOffline -and $Disk.Size -gt 0 -and $Disk.Size -le 2TB -and
        -not [string]::IsNullOrWhiteSpace([string]$Disk.UniqueId) -and
        -not [string]::IsNullOrWhiteSpace([string]$Disk.Path))
}

function Test-SynergyUsbDisk {
    param($Disk)
    return ((Test-SynergyUsbCandidate $Disk) -and $Disk.Size -ge 8GB)
}

# The app carries the user's agreement to erase a drive only by these same parts
# of its identity (Drive::same_identity in src/services/usb.rs, which a test keeps
# in step). -Quiet leaves the marker out, as Fail does.
function Assert-SynergyUsbIdentity {
    param($Expected, [switch]$Quiet)
    if ($null -eq $Expected) { throw 'No USB drive was confirmed.' }
    # A missing disk is one that changed: it was removed or renumbered.
    $disk = Get-Disk -Number ([int]$Expected.number) -ErrorAction SilentlyContinue
    if (-not (Test-SynergyUsbDisk $disk)) { Fail 'drive-changed' 'The selected drive is not an eligible USB disk.' -Quiet:$Quiet }
    $actual = Get-SynergyUsbIdentity $disk
    foreach ($key in @('number','name','serial','uniqueId','path','size')) {
        if ([string]$actual.$key -cne [string]$Expected.$key) {
            Fail 'drive-changed' 'The USB drive changed. Select it again and confirm erasing it.' -Quiet:$Quiet
        }
    }
    return $disk
}

# Without a $Disk, as when checking an ISO before a drive is chosen, only the
# path rules apply.
function Assert-SynergyUsbPaths {
    param($Disk, [string[]]$Paths)
    foreach ($path in $Paths) {
        $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if ($item.FullName -notmatch '^[A-Za-z]:\\') { Fail 'source-location' 'Use a local source and working directory.' }
        # Reject links and mount points (LinkType Junction): the drive letter alone must
        # describe the backing disk. Other reparse points, such as OneDrive Files
        # On-Demand folders, keep their data on the same volume.
        $ancestor = $item
        while ($null -ne $ancestor) {
            if (($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -and @('SymbolicLink', 'Junction') -contains $ancestor.LinkType) { Fail 'source-location' 'Linked source or working paths are not supported.' }
            $ancestor = if ($ancestor -is [IO.FileInfo]) { $ancestor.Directory } else { $ancestor.Parent }
        }
        try { $partition = Get-Partition -DriveLetter $item.FullName.Substring(0,1) -ErrorAction Stop }
        catch {
            # Mapped network, optical and encrypted-container drives have no partition.
            # Any other lookup failure is not the user's to fix.
            if ($_.CategoryInfo.Category -eq 'ObjectNotFound') { Fail 'source-location' 'The ISO, app or working files are on a drive with no local disk partition. Move them to a local folder first.' }
            throw
        }
        if ($null -ne $Disk -and $partition.DiskNumber -eq $Disk.Number) { Fail 'source-location' 'The USB contains the ISO, app or working files. Move them to another drive first.' }
    }
}

function Assert-SynergyUsbContinue {
    if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'cancel')) { throw [OperationCanceledException]::new('USB creation stopped.') }
}

function Write-SynergyUsbProgress {
    param([string]$Stage, [long]$Done=0, [long]$Total=0)
    # Straight to the console: a caller that captures output must not swallow it.
    [Console]::Out.WriteLine('SYNERGY_PROGRESS:' + (@{ stage=$Stage; done=$Done; total=$Total } | ConvertTo-Json -Compress))
}

function Assert-SynergyUsbVolume {
    param($ExpectedDrive, $ExpectedVolume)
    $null = Assert-SynergyUsbIdentity $ExpectedDrive
    $volumeId = Get-SynergyUsbVolumeId "$($ExpectedVolume.DriveLetter):\"
    if ($volumeId -ine $ExpectedVolume.UniqueId) {
        throw 'The USB volume changed. Stop and select the drive again.'
    }
}

function Get-SynergyUsbVolumeId {
    param([string]$Root)
    if (-not ('SynergyUsbVolume' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.ComponentModel;
using System.Runtime.InteropServices;
public static class SynergyUsbVolume {
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
 [return: MarshalAs(UnmanagedType.Bool)]
 static extern bool GetVolumeNameForVolumeMountPointW(string root, StringBuilder name, uint length);
 public static string Identity(string root) {
  var name = new StringBuilder(260);
  if(!GetVolumeNameForVolumeMountPointW(root,name,260)) throw new Win32Exception(Marshal.GetLastWin32Error());
  return name.ToString();
 }
}
'@
    }
    return [SynergyUsbVolume]::Identity($Root)
}

function Get-SynergyUsbTargetRoot {
    param($Volume)
    $root = [string]$Volume.UniqueId
    if ($root -notmatch '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\$') {
        throw 'Windows did not provide a stable USB volume path.'
    }
    return $root
}

function Format-SynergyUsb {
    param($ExpectedDrive, [long]$Capacity)
    Assert-SynergyUsbContinue
    $disk = Assert-SynergyUsbIdentity $ExpectedDrive
    # Clear-Disk rejects an uninitialised (RAW) disk, such as one left by a
    # cancelled write or diskpart clean. Such a disk has nothing to clear.
    if ($disk.PartitionStyle -ne 'RAW') {
        Clear-Disk -InputObject $disk -RemoveData -RemoveOEM -Confirm:$false
        Assert-SynergyUsbContinue
        $disk = Assert-SynergyUsbIdentity $ExpectedDrive
    }
    # Clear-Disk leaves a fixed disk RAW, but removable media, as most USB flash
    # drives report themselves, keep their partition style, which Initialize-Disk refuses.
    if ($disk.PartitionStyle -eq 'GPT') {
        Set-Disk -InputObject $disk -PartitionStyle MBR
    }
    elseif ($disk.PartitionStyle -ne 'MBR') {
        Initialize-Disk -InputObject $disk -PartitionStyle MBR
    }
    Assert-SynergyUsbContinue
    $disk = Assert-SynergyUsbIdentity $ExpectedDrive
    $partition = New-Partition -InputObject $disk -Size $Capacity -AssignDriveLetter -IsActive
    Assert-SynergyUsbContinue
    $null = Assert-SynergyUsbIdentity $ExpectedDrive
    return ($partition | Format-Volume -FileSystem FAT32 -NewFileSystemLabel 'SYNERGY' -Confirm:$false -Force)
}

function Get-SynergyUsbParentPath {
    param([string]$Path)
    # Split-Path removes the trailing separator from a volume GUID root.
    # Win32 requires it when opening the volume as a directory.
    return (Split-Path -Parent $Path).TrimEnd('\') + '\'
}

function Write-SynergyUsbFileBuffer {
    param($Stream, [byte[]]$Buffer, [int]$Count, [switch]$Flush, [switch]$ToUsb)
    try {
        if ($Flush) { $Stream.Flush($true) }
        else { $Stream.Write($Buffer, 0, $Count) }
    }
    catch {
        $cause = $_.Exception.GetBaseException()
        # ERROR_NO_SUCH_DEVICE, ERROR_MEDIA_CHANGED and ERROR_DEVICE_NOT_CONNECTED.
        if ($ToUsb -and $cause -is [IO.IOException] -and $cause.HResult -in @(0x800701B1, 0x80070456, 0x8007048F)) {
            Fail 'drive-unavailable' ('Windows lost access to the USB drive while writing (0x{0:X8}): {1}' -f $cause.HResult, $cause.Message)
        }
        throw
    }
}

function Copy-SynergyUsbFile {
    param([string]$Source,[string]$Destination,[switch]$ToUsb)
    $parent = Get-SynergyUsbParentPath $Destination
    [void][IO.Directory]::CreateDirectory($parent)
    $inputStream = [IO.File]::Open($Source,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        $outputStream = [IO.File]::Open($Destination,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try {
            $buffer = New-Object byte[] (4MB)
            while (($read = $inputStream.Read($buffer,0,$buffer.Length)) -gt 0) {
                Assert-SynergyUsbContinue
                Write-SynergyUsbFileBuffer -Stream $outputStream -Buffer $buffer -Count $read -ToUsb:$ToUsb
            }
            Write-SynergyUsbFileBuffer -Stream $outputStream -Flush -ToUsb:$ToUsb
        } finally { $outputStream.Dispose() }
    } finally { $inputStream.Dispose() }
}

function Get-SynergyUsbDeviceHash {
    param([string]$Path)
    # Pages written a moment ago stay in the file cache, where an ordinary read would
    # find them. An unbuffered handle makes the file data come from the device.
    if (-not ('SynergyUsbDeviceReader' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public sealed class SynergyUsbDeviceReader : IDisposable {
 // Unbuffered reads need sector-aligned sizes and buffers; a page-aligned
 // allocation of whole megabytes satisfies both.
 public const int BufferSize = 4 * 1024 * 1024;
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
 static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
 [DllImport("kernel32.dll", SetLastError=true)]
 [return: MarshalAs(UnmanagedType.Bool)]
 static extern bool ReadFile(SafeFileHandle file, IntPtr buffer, int length, out int read, IntPtr overlapped);
 [DllImport("kernel32.dll", SetLastError=true)]
 static extern IntPtr VirtualAlloc(IntPtr address, UIntPtr size, uint type, uint protect);
 [DllImport("kernel32.dll", SetLastError=true)]
 [return: MarshalAs(UnmanagedType.Bool)]
 static extern bool VirtualFree(IntPtr address, UIntPtr size, uint type);
 readonly SafeFileHandle file;
 IntPtr buffer;
 public SynergyUsbDeviceReader(string path) {
  // GENERIC_READ, FILE_SHARE_READ, OPEN_EXISTING, FILE_FLAG_NO_BUFFERING | FILE_FLAG_SEQUENTIAL_SCAN
  file = CreateFileW(path, 0x80000000, 1, IntPtr.Zero, 3, 0x20000000 | 0x08000000, IntPtr.Zero);
  if (file.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
  // MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE
  buffer = VirtualAlloc(IntPtr.Zero, (UIntPtr)BufferSize, 0x3000, 0x04);
  if (buffer == IntPtr.Zero) { int error = Marshal.GetLastWin32Error(); file.Dispose(); throw new Win32Exception(error); }
 }
 public int Read(byte[] destination) {
  int read;
  if (!ReadFile(file, buffer, BufferSize, out read, IntPtr.Zero)) throw new Win32Exception(Marshal.GetLastWin32Error());
  Marshal.Copy(buffer, destination, 0, read);
  return read;
 }
 public void Dispose() {
  // MEM_RELEASE
  if (buffer != IntPtr.Zero) { VirtualFree(buffer, UIntPtr.Zero, 0x8000); buffer = IntPtr.Zero; }
  file.Dispose();
 }
}
'@
    }
    $hasher = [Security.Cryptography.HashAlgorithm]::Create('SHA256')
    $reader = $null
    try {
        $reader = [SynergyUsbDeviceReader]::new($Path)
        $buffer = New-Object byte[] ([SynergyUsbDeviceReader]::BufferSize)
        while (($read = $reader.Read($buffer)) -gt 0) {
            Assert-SynergyUsbContinue
            [void]$hasher.TransformBlock($buffer, 0, $read, $null, 0)
        }
        [void]$hasher.TransformFinalBlock($buffer, 0, 0)
        return [BitConverter]::ToString($hasher.Hash).Replace('-', '')
    } finally {
        if ($null -ne $reader) { $reader.Dispose() }
        $hasher.Dispose()
    }
}

function Test-SynergyUsbCopy {
    param($Files, [string]$Target, $ExpectedDrive, $ExpectedVolume, [long]$Total)
    $done = 0L
    foreach ($file in $Files) {
        Assert-SynergyUsbContinue
        Assert-SynergyUsbVolume $ExpectedDrive $ExpectedVolume
        $destination = Join-Path $Target $file.relative
        if ((Get-Item -LiteralPath $destination).Length -ne $file.bytes -or (Get-SynergyUsbDeviceHash $destination) -cne $file.hash) { throw "USB verification failed: $($file.relative)" }
        $done += $file.bytes
        Write-SynergyUsbProgress 'verify' $done $Total
    }
}

function Get-SynergyUsbEjectTarget {
    param($Disk)
    $devices = @(Get-CimInstance Win32_DiskDrive)
    $device = @($devices | Where-Object Index -eq $Disk.Number)
    if ($device.Count -ne 1) { throw 'The USB device could not be located.' }
    $target = [string]$device[0].PNPDeviceID
    # UAS disks are non-removable SCSI children. Eject their physical USB device,
    # never a root hub/controller or a parent shared with another disk.
    for ($depth=0; $depth -lt 6; $depth++) {
        if ($target -match '^USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}[^\\]*\\') { break }
        $target = [string](Get-PnpDeviceProperty -InstanceId $target -KeyName DEVPKEY_Device_Parent -ErrorAction Stop).Data
        if ([string]::IsNullOrWhiteSpace($target) -or $target -match '^USB\\ROOT_HUB|^PCI\\') { throw 'No removable USB parent was found.' }
    }
    if ($target -notmatch '^USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}[^\\]*\\') { throw 'No removable USB parent was found.' }
    $service = [string](Get-PnpDeviceProperty -InstanceId $target -KeyName DEVPKEY_Device_Service -ErrorAction Stop).Data
    if ($service -match 'hub') { throw 'A USB hub cannot be ejected by this writer.' }
    foreach ($other in @($devices | Where-Object Index -ne $Disk.Number)) {
        $ancestor = [string]$other.PNPDeviceID
        for ($depth=0; $depth -lt 8 -and $ancestor; $depth++) {
            if ($ancestor -ieq $target) { throw 'Another disk shares this USB device. Use Windows to safely remove it.' }
            if ($ancestor -match '^USB\\ROOT_HUB|^PCI\\|^HTREE\\') { break }
            $ancestor = [string](Get-PnpDeviceProperty -InstanceId $ancestor -KeyName DEVPKEY_Device_Parent -ErrorAction Stop).Data
        }
    }
    return $target
}

function Get-SynergyUsbMediaInfo {
    param([string]$Root, [int[]]$SupportedBuilds)
    foreach ($required in @('sources\boot.wim','setup.exe')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $required) -PathType Leaf)) { Fail 'iso-unsupported' 'The ISO is not Windows UEFI installation media.' }
    }
    $images = @('sources\install.wim','sources\install.esd' | ForEach-Object { Join-Path $Root $_ } | Where-Object { Test-Path -LiteralPath $_ })
    if ($images.Count -ne 1) { Fail 'iso-unsupported' 'Expected one install.wim or install.esd in the ISO.' }
    $architecture = $null
    foreach ($edition in @(Get-WindowsImage -ImagePath $images[0])) {
        $info = Get-WindowsImage -ImagePath $images[0] -Index $edition.ImageIndex
        # The package's supported builds decide, as for ISO creation; an empty list supports nothing.
        if ([int]$info.Architecture -notin @(9,12) -or $SupportedBuilds -notcontains ([version]$info.Version).Build -or $info.InstallationType -ne 'Client') {
            Fail 'iso-unsupported' "Unsupported Windows image $($info.Version), architecture $($info.Architecture). Use Windows 11 x64 or ARM64 installation media for a build this Synergy package supports."
        }
        if ($null -ne $architecture -and $architecture -ne [int]$info.Architecture) { Fail 'iso-unsupported' 'Mixed x64 and ARM64 installation images are not supported.' }
        $architecture = [int]$info.Architecture
    }
    if ($null -eq $architecture) { Fail 'iso-unsupported' 'The ISO contains no Windows installation images.' }
    $bootFile = if ($architecture -eq 12) { 'efi\boot\bootaa64.efi' } else { 'efi\boot\bootx64.efi' }
    if (-not (Test-Path -LiteralPath (Join-Path $Root $bootFile) -PathType Leaf)) { Fail 'iso-unsupported' "The ISO is missing its architecture's UEFI boot file: $bootFile" }
    return [pscustomobject]@{ imagePath=$images[0]; architecture=$architecture }
}

function Write-SynergyUsbDriveList {
    $drives = @(Get-Disk | Where-Object { Test-SynergyUsbCandidate $_ } | ForEach-Object {
        $identity = Get-SynergyUsbIdentity $_ -IncludeVolumes
        $identity | Add-Member -NotePropertyName tooSmall -NotePropertyValue (-not (Test-SynergyUsbDisk $_))
        $identity
    })
    Write-Output ('SYNERGY_RESULT:' + (@{ drives=$drives } | ConvertTo-Json -Depth 5 -Compress))
}

# Mounts the ISO unless it already is. The result says whether this worker
# mounted it, so it dismounts only its own mount.
function Mount-SynergyUsbSource {
    param([string]$Source)
    $image = Get-SynergyIsoImage $Source -Quiet
    if ($image -and $image.Attached) { return [pscustomobject]@{ image=$image; owned=$false; source=$Source } }
    return [pscustomobject]@{ image=(Mount-SynergyIso $Source); owned=$true; source=$Source }
}

function Get-SynergyUsbSourceRoot {
    param($Mount)
    return (Get-SynergyIsoRoot -ImagePath $Mount.source -Disk $Mount.image -Owned:$Mount.owned)
}

# The files a write copies from the mounted ISO at $Root, and its install image.
# Refuses media the writer can't put on FAT32, and an image too large to split in
# the working space left.
function Get-SynergyUsbSourcePlan {
    param([string]$Root, [int[]]$SupportedBuilds)
    $mediaInfo = Get-SynergyUsbMediaInfo $Root $SupportedBuilds
    $files = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force | ForEach-Object {
        if (($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'iso-unsupported' 'The ISO contains a linked file.' }
        [pscustomobject]@{ source=$_.FullName; relative=$_.FullName.Substring($Root.Length); bytes=$_.Length; hash=$null }
    })
    $large = @($files | Where-Object { $_.bytes -ge 4GB })
    foreach ($file in $large) { if ($file.source -ine $mediaInfo.imagePath) { Fail 'iso-unsupported' "This file exceeds the FAT32 limit: $($file.relative)" } }
    if ($large.Count -gt 0) {
        $workVolume = Get-Volume -DriveLetter $PSScriptRoot.Substring(0,1)
        # The working WIM and its split parts, with room for an ESD export, which
        # comes out larger than its source.
        $needed = [long]$large[0].bytes * 3 + 2GB
        if ($workVolume.SizeRemaining -lt $needed) { Fail 'working-space' 'There is not enough working space to prepare the Windows image.' }
    }
    return [pscustomobject]@{ imagePath=$mediaInfo.imagePath; files=$files; large=$large }
}

# What a write would refuse about the source, found before a drive is chosen, so
# the app can say so before anything is erased.
function Invoke-SynergyUsbCheck {
    param($Request)
    Assert-SynergyUsbPaths $null @($Request.source,$RequestFile,$Request.app)
    $source = (Get-Item -LiteralPath $Request.source).FullName
    if ([IO.Path]::GetExtension($source) -ine '.iso') { Fail 'iso-unsupported' 'Select a Windows installation ISO.' }
    $mount = $null
    try {
        Assert-SynergyUsbContinue
        $mount = Mount-SynergyUsbSource $source
        $root = Get-SynergyUsbSourceRoot $mount
        Import-Module Dism
        $plan = Get-SynergyUsbSourcePlan $root @($Request.supportedBuilds)
        # A split image's parts hold what the image does. An ESD exported to a WIM
        # comes out larger, so for one the write checks the fit again before erasing.
        $bytes = [long](($plan.files | Measure-Object bytes -Sum).Sum)
        Write-Output ('SYNERGY_RESULT:' + (@{ checked=$true; bytes=$bytes } | ConvertTo-Json -Compress))
    } finally {
        if ($null -ne $mount -and $mount.owned) { Dismount-SynergyIso $source }
    }
}

# -Quiet when the failure doesn't end the job: a write ejects a drive it has
# already verified, which is ready whatever the eject finds.
function Invoke-SynergyUsbEject {
    param($Drive, [switch]$Quiet)
    if (-not ('SynergyUsbEject' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class SynergyUsbEject {
 [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode)] public static extern uint CM_Locate_DevNodeW(out uint node, string id, uint flags);
 [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode)] public static extern uint CM_Request_Device_EjectW(uint node, out uint veto, StringBuilder name, uint length, uint flags);
 public static void Eject(string id) {
  uint node, veto; var name = new StringBuilder(260);
  // Flags 0 is CM_LOCATE_DEVNODE_NORMAL; a result of 0 is CR_SUCCESS.
  uint result = CM_Locate_DevNodeW(out node, id, 0);
  if(result != 0) throw new InvalidOperationException("USB device could not be located: " + result);
  result = CM_Request_Device_EjectW(node, out veto, name, 260, 0);
  if(result != 0) throw new InvalidOperationException("USB ejection was blocked: " + result + ", veto " + veto);
 }
}
'@
    }
    # Windows refuses while something has a file on the drive open, such as a scan
    # of the files just written. That usually ends within seconds.
    for ($attempt = 1; ; $attempt++) {
        $disk = Assert-SynergyUsbIdentity $Drive -Quiet:$Quiet
        $device = Get-SynergyUsbEjectTarget $disk
        $null = Assert-SynergyUsbIdentity $Drive -Quiet:$Quiet
        try { [SynergyUsbEject]::Eject($device); return }
        catch {
            if ($attempt -ge 5) { throw }
            Start-Sleep -Seconds 2
        }
    }
}

function Invoke-SynergyUsbWorker {
    $request = Read-SynergyUsbRequest $RequestFile
    if ($Operation -eq 'List') { Write-SynergyUsbDriveList; return }
    if ($Operation -eq 'Check') { Invoke-SynergyUsbCheck $request; return }
    if ($Operation -eq 'Eject') {
        Invoke-SynergyUsbEject $request.drive
        Write-Output 'SYNERGY_RESULT:{"ejected":true}'
        return
    }
    $disk = Assert-SynergyUsbIdentity $request.drive
    if ($request.eraseConfirmed -ne $true) { throw 'Erasing this USB drive has not been confirmed.' }
    Assert-SynergyUsbPaths $disk @($request.source,$RequestFile,$request.app)
    $source = (Get-Item -LiteralPath $request.source).FullName
    if ([IO.Path]::GetExtension($source) -ine '.iso') { Fail 'iso-unsupported' 'Select a Windows installation ISO.' }
    $sourceLock = [IO.File]::Open($source,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $mount = $null
    try {
        Write-SynergyUsbProgress 'prepare'
        Assert-SynergyUsbContinue
        $mount = Mount-SynergyUsbSource $source
        $root = Get-SynergyUsbSourceRoot $mount
        Import-Module Dism
        $plan = Get-SynergyUsbSourcePlan $root @($request.supportedBuilds)
        $images = @($plan.imagePath)
        $files = @($plan.files)
        $large = @($plan.large)
        if ($large.Count -gt 0) {
            $scratch = Join-Path $PSScriptRoot 'split'
            [void][IO.Directory]::CreateDirectory($scratch)
            $wim = $images[0]
            if ([IO.Path]::GetExtension($wim) -ieq '.esd') {
                $wim = Join-Path $scratch 'install.wim'
                $indexes = @(Get-WindowsImage -ImagePath $images[0] | ForEach-Object { [int]$_.ImageIndex })
                Export-SynergyWindowsImages -SourceImage $images[0] -DestinationImage $wim -Indexes $indexes -Checkpoint { Assert-SynergyUsbContinue }
            } else {
                # WIMGAPI's integrity-checked split can request write access to its input.
                # Work on our own writable copy, never on the mounted optical image.
                $wim = Join-Path $scratch 'install.wim'
                Copy-SynergyUsbFile $images[0] $wim
            }
            Assert-SynergyUsbContinue
            # 3800 MB parts stay under FAT32's 4 GB file limit.
            Split-WindowsImage -ImagePath $wim -SplitImagePath (Join-Path $scratch 'install.swm') -FileSize 3800 -CheckIntegrity | Out-Null
            $files = @($files | Where-Object { $_.source -ine $images[0] })
            $files += @(Get-ChildItem -LiteralPath $scratch -Filter '*.swm' -File | ForEach-Object {
                [pscustomobject]@{ source=$_.FullName; relative=('sources\'+$_.Name); bytes=$_.Length; hash=$null }
            })
        }
        # Windows formats FAT32 only up to 32 GB. 16 MB stays free for the partition
        # table and alignment.
        $capacity = [long]([math]::Floor([math]::Min(32000000000, $disk.Size - 16MB) / 1MB) * 1MB)
        $total = [long](($files | Measure-Object bytes -Sum).Sum)
        if ($total + 512MB -gt $capacity -or @($files | Where-Object { $_.bytes -ge 4GB }).Count -gt 0) { Fail 'does-not-fit' 'The prepared files do not fit the USB installation partition.' }
        # Hash the immutable source before erasing anything. Generated SWMs stay in the job for verification.
        $hashed = 0L
        foreach ($file in $files) {
            Assert-SynergyUsbContinue
            $file.hash = (Get-FileHash -LiteralPath $file.source -Algorithm SHA256).Hash
            $hashed += $file.bytes
            Write-SynergyUsbProgress 'prepare' $hashed $total
        }
        $files | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'manifest.json') -Encoding UTF8
        Assert-SynergyUsbContinue
        $disk = Assert-SynergyUsbIdentity $request.drive
        Assert-SynergyUsbPaths $disk @($source,$RequestFile,$request.app)
        Write-SynergyUsbProgress 'format'
        # Preserve the CIM disk identity across the destructive calls; never rescan and pick a replacement.
        $usbVolume = Format-SynergyUsb $request.drive $capacity
        if (-not $usbVolume.DriveLetter) { throw 'Windows did not assign the USB a drive letter.' }
        # A drive letter can be reassigned between validation and opening a file.
        # Open the confirmed volume itself so a replacement cannot receive writes.
        $target = Get-SynergyUsbTargetRoot $usbVolume
        $done = 0L
        foreach ($file in $files) {
            Assert-SynergyUsbContinue
            Assert-SynergyUsbVolume $request.drive $usbVolume
            Copy-SynergyUsbFile $file.source (Join-Path $target $file.relative) -ToUsb
            $done += $file.bytes
            Write-SynergyUsbProgress 'copy' $done $total
        }
        Test-SynergyUsbCopy $files $target $request.drive $usbVolume $total
        Assert-SynergyUsbVolume $request.drive $usbVolume
        # A verified drive is ready whether or not Windows lets it go, so a refused
        # eject is reported in the result and logged, never thrown.
        Write-SynergyUsbProgress 'eject'
        $ejected = $true
        try { Invoke-SynergyUsbEject $request.drive -Quiet }
        catch {
            $ejected = $false
            [Console]::Error.WriteLine("The USB drive is ready, but Windows didn't eject it: $_")
        }
        Write-Output ('SYNERGY_RESULT:' + (@{ verified=$true; ejected=$ejected; driveLetter=[string]$usbVolume.DriveLetter; files=$files.Count } | ConvertTo-Json -Compress))
    } finally {
        if ($null -ne $mount -and $mount.owned) { Dismount-SynergyIso $source }
        $sourceLock.Dispose()
        # Remove only the split scratch folder; logs and manifest.json stay in the job.
        # A file still held open must not fail a verified write or replace the error
        # in flight: the app prunes old jobs later.
        $scratchPath = Join-Path $PSScriptRoot 'split'
        if (Test-Path -LiteralPath $scratchPath) {
            try { Remove-Item -LiteralPath $scratchPath -Recurse -Force -ErrorAction Stop }
            catch { [Console]::Error.WriteLine("Cleanup required: $scratchPath. $_") }
        }
    }
}

$mutex = $null
$ownsMutex = $false
try {
    # Writing and ejecting change a drive, and a check mounts the ISO a write reads
    # and dismounts it after, so they take turns across every Synergy Manager window.
    # Listing reads only, and may overlap.
    if ($Operation -ne 'List') {
        $mutex = [Threading.Mutex]::new($false,'Global\SynergyOS.UsbWriter')
        try { $ownsMutex = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
    }
    if ($null -ne $mutex -and -not $ownsMutex) {
        if ($Operation -ne 'Check') { throw 'Another Synergy USB operation is running. Wait for it to finish.' }
        # Nothing was read; the app checks again once the write may be done.
        Write-Output 'SYNERGY_RESULT:{"busy":true}'
    }
    else { Invoke-SynergyUsbWorker }
} catch {
    $_ | Out-String | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'error.txt') -Encoding UTF8
    Write-Error $_
    exit 1
} finally {
    if ($ownsMutex) { $mutex.ReleaseMutex() }
    if ($null -ne $mutex) { $mutex.Dispose() }
}
