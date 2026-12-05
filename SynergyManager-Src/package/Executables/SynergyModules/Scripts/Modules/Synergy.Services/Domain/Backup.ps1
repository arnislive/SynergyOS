# Synergy.Services domain: save and restore service/driver Start values.
#
# A backup is a .reg file with one Start DWORD per service, so it can also be read and
# imported by hand. Microsoft Defender's services are left out: the Defender choice
# manages them, and a service restore must not change them.

$script:SynergyServicesBackupHeader = 'Windows Registry Editor Version 5.00'
$script:SynergyServicesBackupExcludedNames = @(
    'WdBoot', 'WdFilter', 'WdNisDrv', 'WdNisSvc', 'WinDefend'
)

function Test-SynergyServicesBackupExcludedName {
    param([Parameter(Mandatory = $true)][string]$Name)

    return $script:SynergyServicesBackupExcludedNames -contains $Name
}

function Get-SynergyServicesBackupRecordSet {
    param([string]$ServicesRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services')

    $root = Get-Item -LiteralPath $ServicesRoot -ErrorAction Stop
    try {
        $names = @($root.GetSubKeyNames() | Sort-Object)
        $records = @(
            foreach ($name in $names) {
                if (Test-SynergyServicesBackupExcludedName -Name $name) {
                    continue
                }
                $key = $root.OpenSubKey($name)
                if ($null -eq $key) {
                    continue
                }
                try {
                    if ($key.GetValueNames() -notcontains 'Start') {
                        continue
                    }
                    if ($key.GetValueKind('Start') -ne [Microsoft.Win32.RegistryValueKind]::DWord) {
                        Write-SynergyLog -Level Warning -Message "Skipped service '$name' in the backup because its Start value is not a DWORD."
                        continue
                    }
                    $start = [int]$key.GetValue('Start')
                    if ($start -lt 0 -or $start -gt 4) {
                        Write-SynergyLog -Level Warning -Message "Skipped service '$name' in the backup because its Start value '$start' is outside 0 through 4."
                        continue
                    }
                    [pscustomobject]@{ Name = $name; Start = $start }
                }
                finally {
                    $key.Dispose()
                }
            }
        )
    }
    finally {
        $root.Dispose()
    }
    if ($records.Count -eq 0) {
        throw 'No service Start values were available to back up.'
    }
    return $records
}

function Read-SynergyServicesBackup {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$FilePath
    )

    $fullPath = [IO.Path]::GetFullPath($FilePath)
    if (-not [IO.File]::Exists($fullPath)) {
        throw "Services backup '$fullPath' does not exist."
    }

    $lines = [IO.File]::ReadAllLines(
        $fullPath,
        (New-Object Text.UTF8Encoding($false, $true))
    )
    if ($lines.Count -eq 0 -or $lines[0] -cne $script:SynergyServicesBackupHeader) {
        throw "Services backup '$fullPath' has an invalid header."
    }

    $records = New-Object 'Collections.Generic.List[object]'
    $seen = @{}
    for ($index = 1; $index -lt $lines.Count; $index++) {
        if ([string]::IsNullOrWhiteSpace($lines[$index])) {
            continue
        }
        if ($lines[$index] -cnotmatch
            '^\[HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Services\\([^\\\]]+)\]$') {
            throw "Services backup '$fullPath' contains an invalid service section."
        }

        $name = [string]$Matches[1]
        Assert-SynergyServiceRegistryName -Name $name
        if ((Test-SynergyServicesBackupExcludedName -Name $name) -or $seen.ContainsKey($name)) {
            throw "Services backup '$fullPath' contains excluded or duplicate service '$name'."
        }
        $seen[$name] = $true

        $index++
        if ($index -ge $lines.Count -or
            $lines[$index] -cnotmatch '^"Start"=dword:0000000([0-4])$') {
            throw "Services backup section '$name' has an invalid Start value."
        }
        $records.Add([pscustomobject]@{ Name = $name; Start = [int]$Matches[1] })
    }

    if ($records.Count -eq 0) {
        throw "Services backup '$fullPath' contains no service records."
    }
    return [pscustomobject]@{ FilePath = $fullPath; Records = $records.ToArray() }
}

function Restore-SynergyServicesBackup {
    <#
    .SYNOPSIS
        Restores every Start value in a services backup, and returns the file path and
        the counts of restored and missing services.
    .DESCRIPTION
        The whole file is checked before anything changes. Services that no longer
        exist on the PC are skipped and counted as missing.
    .PARAMETER FilePath
        The backup file, as written by Export-SynergyServicesBackup.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$FilePath
    )

    $backup = Read-SynergyServicesBackup -FilePath $FilePath
    $restored = 0
    $missing = 0
    foreach ($record in $backup.Records) {
        $result = Set-SynergyServiceStartup -Name $record.Name `
            -StartupType $record.Start -AllowMissing -PassThru
        if ($result.Applied) { $restored++ } else { $missing++ }
    }
    Write-SynergyLog -Message (
        "Restored $restored service Start value(s); skipped $missing removed service(s)."
    )
    return [pscustomobject]@{
        FilePath = $backup.FilePath
        RestoredCount = $restored
        MissingCount = $missing
    }
}

function Export-SynergyServicesBackup {
    <#
    .SYNOPSIS
        Saves valid Start values for services and drivers to a .reg backup, unless a
        valid backup already exists there.
    .DESCRIPTION
        An existing file is kept, after checking it, so the first backup of a PC's
        Windows defaults survives later runs. A new file is written to a temporary
        name, checked, then moved into place, so a partial file never takes its name.
    .PARAMETER FilePath
        The backup file; by default Other\winServices.reg under SynergyModules.
    #>
    param(
        [ValidateNotNullOrEmpty()]
        [string]$FilePath = (Join-Path -Path (Get-SynergyContext).SynergyModulesPath `
                -ChildPath 'Other\winServices.reg')
    )

    $fullPath = [IO.Path]::GetFullPath($FilePath)
    $parent = [IO.Path]::GetDirectoryName($fullPath)
    if (-not [IO.Directory]::Exists($parent)) {
        [void][IO.Directory]::CreateDirectory($parent)
    }
    if ([IO.File]::Exists($fullPath)) {
        [void](Read-SynergyServicesBackup -FilePath $fullPath)
        Write-SynergyLog -Message "Keeping existing service backup '$fullPath'."
        return
    }

    $lines = New-Object 'Collections.Generic.List[string]'
    $lines.Add($script:SynergyServicesBackupHeader)
    foreach ($record in @(Get-SynergyServicesBackupRecordSet | Sort-Object Name)) {
        Assert-SynergyServiceRegistryName -Name ([string]$record.Name)
        $lines.Add('')
        $lines.Add("[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$($record.Name)]")
        $lines.Add(('"Start"=dword:{0:x8}' -f [uint32]$record.Start))
    }

    $temporaryPath = "$fullPath.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllLines(
            $temporaryPath,
            $lines,
            (New-Object Text.UTF8Encoding($false))
        )
        [void](Read-SynergyServicesBackup -FilePath $temporaryPath)
        [IO.File]::Move($temporaryPath, $fullPath)
    }
    finally {
        if ([IO.File]::Exists($temporaryPath)) {
            [IO.File]::Delete($temporaryPath)
        }
    }
    Write-SynergyLog -Message "Saved the default service configuration to '$fullPath'."
}
