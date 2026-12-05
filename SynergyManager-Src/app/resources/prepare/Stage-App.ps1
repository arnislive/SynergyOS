<#
.SYNOPSIS
    Stages files for Synergy Manager's elevated workers under Program Files\Synergy Setup
    Recovery.
.DESCRIPTION
    Only SYSTEM and Administrators can change that folder, so a process running as the
    same user can't swap a script or request before an elevated worker uses it.

    Synergy Manager runs this script elevated, as the text of -Command, and writes one
    JSON request to its standard input. The request's operation is one of:
      preparation           stage the Windows and Store preparation job
      media                 stage the files of an ISO or USB job
      validate-preparation  check that a preparation job still has its protected files
      executable            copy Synergy Manager itself, by content hash, for recovery
    The answer is the staged path, as JSON on standard output.
.PARAMETER FunctionsOnly
    Defines the functions without reading a request; for tests and other scripts.
.NOTES
    Exit codes: 0 staged, 1 failed (the error is on standard error), 2 Synergy Manager
    was started from a linked folder, which moving it fixes.
#>
param([switch]$FunctionsOnly)
# This elevated worker must never autoload a module from an inherited user path.
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
if (-not $FunctionsOnly) {
    [Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
$ErrorActionPreference = 'Stop'
# The exit code for a Synergy Manager started from a linked folder, which the
# user can fix by moving it, unlike a link on the protected side.
$SynergySourceLinkedExitCode = 2

# SYSTEM and Administrators: full control. Users: read and execute (0x1200a9). The
# owner is Administrators, and P protects the DACL from inheritance.
function Get-SynergyRecoverySecurity {
    $security = New-Object Security.AccessControl.DirectorySecurity
    $security.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)')
    return $security
}

# Update-Windows.ps1 writes state.json with this same descriptor
# (Get-PreparationStateSecurity); validate-preparation rejects any other.
function Get-SynergyRecoveryFileSecurity {
    $security = New-Object Security.AccessControl.FileSecurity
    $security.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1200a9;;;BU)')
    return $security
}

function Write-SynergyProtectedRecoveryFile {
    param([string]$Path, [byte[]]$Bytes, [Security.AccessControl.FileSecurity]$Security)
    $stream = New-Object IO.FileStream($Path, [IO.FileMode]::CreateNew, [Security.AccessControl.FileSystemRights]::Write, [IO.FileShare]::None, 4096, [IO.FileOptions]::None, $Security)
    try { $stream.Write($Bytes, 0, $Bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}

# Root\Kind\Scope\Job, creating each level with the protected descriptor or,
# without -Create, checking that every level still has it.
function Get-SynergyJobDirectory {
    param([string]$Root, [ValidateSet('Preparation', 'Media')][string]$Kind, [string]$Scope, [string]$Job, [switch]$Create)
    if ($Scope -cnotmatch '^[0-9a-f]{64}$' -or $Job -notmatch '^\d+-\d+$') { throw "Invalid $($Kind.ToLowerInvariant()) job identity." }
    $directory = $Root
    foreach ($part in @('', $Kind, $Scope, $Job)) {
        if ($part) { $directory = Join-Path $directory $part }
        if ($Create) { $null = New-SynergyRecoveryDirectory $directory }
        else {
            Assert-SynergyRecoveryPath $directory
            Assert-SynergyRecoverySecurity ((Get-Item -LiteralPath $directory).GetAccessControl())
        }
    }
    return $directory
}

function Get-SynergyRecoveryAccessDescriptor {
    param([Security.AccessControl.FileSecurity]$Security)
    $sections = [Security.AccessControl.AccessControlSections]::Access -bor [Security.AccessControl.AccessControlSections]::Owner
    $descriptor = New-Object Security.AccessControl.RawSecurityDescriptor($Security.GetSecurityDescriptorSddlForm($sections))
    # ReplaceFile can mark an unchanged protected DACL as auto-inherited.
    # Ignore that history flag, retaining ownership, protection and every ACE.
    $descriptor.SetFlags($descriptor.ControlFlags -band (-bnot [Security.AccessControl.ControlFlags]::DiscretionaryAclAutoInherited))
    return $descriptor.GetSddlForm($sections)
}

function Assert-SynergyRecoveryFileSecurity {
    param([string]$Path, [Security.AccessControl.FileSecurity]$Expected = (Get-SynergyRecoveryFileSecurity))
    Assert-SynergyRecoveryPath $Path
    if ((Get-SynergyRecoveryAccessDescriptor ((Get-Item -LiteralPath $Path).GetAccessControl())) -cne (Get-SynergyRecoveryAccessDescriptor $Expected)) { throw 'The recovery file permissions changed.' }
}

function Get-SynergyCancellationSecurity {
    $security = Get-SynergyRecoveryFileSecurity
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $security.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($user, 'Read,Write', 'Allow')))
    return $security
}

function New-SynergyPreparationJob {
    param([string]$Root, [string]$Scope, [string]$Job, [string]$Worker, [byte[]]$Policy, [string]$Library, [string]$Registry)
    $directory = Get-SynergyJobDirectory $Root Preparation $Scope $Job -Create
    Write-SynergyProtectedRecoveryFile (Join-Path $directory 'Update-Windows.ps1') ([Text.Encoding]::UTF8.GetBytes($Worker)) (Get-SynergyRecoveryFileSecurity)
    Write-SynergyProtectedRecoveryFile (Join-Path $directory 'WindowsTransition.ps1') ([Text.Encoding]::UTF8.GetBytes($Library)) (Get-SynergyRecoveryFileSecurity)
    Write-SynergyProtectedRecoveryFile (Join-Path $directory 'RegistryFile.ps1') ([Text.Encoding]::UTF8.GetBytes($Registry)) (Get-SynergyRecoveryFileSecurity)
    Write-SynergyProtectedRecoveryFile (Join-Path $directory 'DriverPolicy.reg') $Policy (Get-SynergyRecoveryFileSecurity)
    foreach ($log in @('worker.log','updates.log')) { Write-SynergyProtectedRecoveryFile (Join-Path $directory $log) ([byte[]]@()) (Get-SynergyRecoveryFileSecurity) }
    Write-SynergyProtectedRecoveryFile (Join-Path $directory 'cancel') ([byte[]]@()) (Get-SynergyCancellationSecurity)
    return $directory
}

# Job folder for the elevated ISO and USB workers.
function New-SynergyMediaJob {
    param([string]$Root, [string]$Scope, [string]$Job, [object[]]$Files)
    $directory = Get-SynergyJobDirectory $Root Media $Scope $Job -Create
    foreach ($file in $Files) {
        if ([string]$file.name -cnotmatch '^[A-Za-z0-9][A-Za-z0-9.-]*$') { throw 'Invalid media job file name.' }
        Write-SynergyProtectedRecoveryFile (Join-Path $directory $file.name) ([byte[]]$file.bytes) (Get-SynergyRecoveryFileSecurity)
    }
    return $directory
}

# Whether a symbolic link or junction is anywhere on the path. Other reparse
# points store data rather than redirect: OneDrive Files On-Demand marks the
# Desktop and Downloads folders it backs up, where Synergy Manager often runs from.
function Test-SynergyLinkedPath {
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force
    while ($null -ne $item) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -and @('SymbolicLink', 'Junction') -contains $item.LinkType) { return $true }
        $item = if ($item -is [IO.FileInfo]) { $item.Directory } else { $item.Parent }
    }
    return $false
}

function Assert-SynergyRecoveryPath {
    param([string]$Path)
    if (Test-SynergyLinkedPath $Path) { throw 'Linked recovery paths are not supported.' }
}

function Assert-SynergyRecoverySecurity {
    param([Security.AccessControl.DirectorySecurity]$Security)
    $sections = [Security.AccessControl.AccessControlSections]::Access -bor [Security.AccessControl.AccessControlSections]::Owner
    if ($Security.GetSecurityDescriptorSddlForm($sections) -cne (Get-SynergyRecoverySecurity).GetSecurityDescriptorSddlForm($sections)) {
        throw 'The recovery directory does not have the required protected permissions.'
    }
}

function New-SynergyRecoveryDirectory {
    param([string]$Path)
    $parent = Split-Path -Parent $Path
    Assert-SynergyRecoveryPath $parent
    $directory = New-Object IO.DirectoryInfo($Path)
    if (-not $directory.Exists) { $directory.Create((Get-SynergyRecoverySecurity)) }
    Assert-SynergyRecoveryPath $Path
    Assert-SynergyRecoverySecurity ($directory.GetAccessControl())
    return $directory.FullName
}

# Why a recovery copy can't be used as it is, or $null when it can: it must have
# the protected descriptor and this app's content.
function Get-SynergyRecoveryCopyProblem {
    param([string]$Path, [string]$Digest)
    try { Assert-SynergyRecoveryFileSecurity $Path }
    catch { return $_.Exception.Message }
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ine $Digest) { return 'The existing recovery executable does not match this app.' }
    return $null
}

function Copy-SynergyRecoveryExecutable {
    param([string]$Source, [string]$Root)
    Assert-SynergyRecoveryPath $Source
    $rootPath = New-SynergyRecoveryDirectory $Root
    # Delete sharing lets a recovery copy that Synergy Manager runs from be moved
    # aside below while this reads it. The hash and the copy both come from this
    # one handle, so a change to the path meanwhile can't change what is copied.
    $inputStream = [IO.File]::Open($Source, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'Read, Delete')
    $temporary = $null
    try {
        $hasher = [Security.Cryptography.SHA256]::Create()
        try { $digest = [BitConverter]::ToString($hasher.ComputeHash($inputStream)).Replace('-', '').ToLowerInvariant() }
        finally { $hasher.Dispose() }
        $inputStream.Position = 0
        $directory = New-SynergyRecoveryDirectory (Join-Path $rootPath $digest)
        $destination = Join-Path $directory 'SynergyManager.exe'
        if ([IO.File]::Exists($destination)) {
            $problem = Get-SynergyRecoveryCopyProblem $destination $digest
            if (-not $problem) { return $destination }
            # A copy that no longer matches, such as one whose permissions a
            # Windows feature update changed, would fail every staging after it.
            # Only administrators can change this folder, so the copy is moved
            # aside and made again. A copy Synergy Manager runs from can't be
            # deleted until it closes, so it stays aside until then.
            $aside = Join-Path $directory ('.aside-' + [guid]::NewGuid().ToString('N'))
            try { [IO.File]::Move($destination, $aside) }
            catch { throw "The recovery copy of Synergy Manager can't be used ($($problem.TrimEnd('.'))), and Windows refused to move it aside: $($_.Exception.Message)" }
            try { [IO.File]::Delete($aside) }
            catch { Write-Verbose "The recovery copy moved aside stays until it is free: $($_.Exception.Message)" }
        }
        $temporary = Join-Path $directory ('.copy-' + [guid]::NewGuid().ToString('N'))
        $outputStream = New-Object IO.FileStream($temporary, [IO.FileMode]::CreateNew, [Security.AccessControl.FileSystemRights]::Write, [IO.FileShare]::None, 4096, [IO.FileOptions]::None, (Get-SynergyRecoveryFileSecurity))
        try { $inputStream.CopyTo($outputStream); $outputStream.Flush($true) }
        finally { $outputStream.Dispose() }
        if ((Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash -ine $digest) { throw 'Recovery copy verification failed.' }
        try { [IO.File]::Move($temporary, $destination) }
        catch [IO.IOException] { if (-not [IO.File]::Exists($destination)) { throw } }
        $problem = Get-SynergyRecoveryCopyProblem $destination $digest
        if ($problem) { throw "The recovery copy of Synergy Manager still can't be used after it was made again: $problem" }
        return $destination
    }
    finally {
        $inputStream.Dispose()
        # Only the random file created by this invocation is eligible for cleanup.
        if ($temporary -and [IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

if (-not $FunctionsOnly) {
    $request = [Console]::In.ReadToEnd() | ConvertFrom-Json
    $programFiles = [Environment]::GetFolderPath('ProgramFiles')
    if ([string]::IsNullOrWhiteSpace($programFiles)) { throw 'Windows did not provide the Program Files directory.' }
    $root = Join-Path $programFiles 'SynergyOS Setup Recovery'
    $path = switch -CaseSensitive ([string]$request.operation) {
        'preparation' {
            New-SynergyPreparationJob -Root $root -Scope ([string]$request.scope) -Job ([string]$request.job) -Worker ([string]$request.worker) -Policy ([byte[]]$request.policy) -Library ([string]$request.library) -Registry ([string]$request.registry)
        }
        'media' { New-SynergyMediaJob -Root $root -Scope ([string]$request.scope) -Job ([string]$request.job) -Files @($request.files) }
        'validate-preparation' {
            $directory = Get-SynergyJobDirectory $root Preparation ([string]$request.scope) ([string]$request.job)
            foreach ($file in @('Update-Windows.ps1','WindowsTransition.ps1','RegistryFile.ps1','DriverPolicy.reg','state.json')) { Assert-SynergyRecoveryFileSecurity (Join-Path $directory $file) }
            Assert-SynergyRecoveryFileSecurity (Join-Path $directory 'cancel') (Get-SynergyCancellationSecurity)
            $directory
        }
        'executable' {
            # Still refused: this user's processes could retarget the link
            # under the elevated read. The exit code lets the app say why.
            if (Test-SynergyLinkedPath ([string]$request.source)) {
                [Console]::Error.WriteLine('Synergy Manager was started from a linked folder. Linked recovery paths are not supported.')
                exit $SynergySourceLinkedExitCode
            }
            Copy-SynergyRecoveryExecutable -Source ([string]$request.source) -Root $root
        }
        default { throw 'Unknown staging operation.' }
    }
    [Console]::WriteLine(($path | ConvertTo-Json -Compress))
}
