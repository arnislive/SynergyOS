# Companion for the RepairWindowsComponents toggle: repairs Windows components with DISM
# RestoreHealth and system files with SFC. Repair-SynergyWindowsComponents runs as Administrator
# when you run the launcher; nothing is recorded.

function Repair-SynergyWindowsComponents {
    param($Toggle)

    $system32 = Join-Path -Path $Toggle.WinDir -ChildPath 'System32'

    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Repairing the component store with DISM. This can take a long time...'
    }
    [void](Invoke-SynergyToggleNativeCommand -FilePath (Join-Path -Path $system32 -ChildPath 'dism.exe') `
            -ArgumentList ([string[]]@('/Online', '/Cleanup-Image', '/RestoreHealth', '/NoRestart')) `
            -AllowedExitCodes ([int[]]@(0)))

    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Repairing system files with SFC. This can take a while...'
    }
    [void](Invoke-SynergyToggleNativeCommand -FilePath (Join-Path -Path $system32 -ChildPath 'sfc.exe') `
            -ArgumentList ([string[]]@('/scannow')) `
            -AllowedExitCodes ([int[]]@(0)))
}
