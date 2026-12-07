# Companion for the ViewCurrentValues toggle: prints the current boot configuration with
# bcdedit. Show-SynergyBootValues runs as Administrator when you run the launcher; nothing is
# recorded.

function Show-SynergyBootValues {
    param($Toggle)

    $bcdEditPath = [IO.Path]::Combine($Toggle.WinDir, 'System32', 'bcdedit.exe')
    $output = Invoke-SynergyToggleNativeCommand -FilePath $bcdEditPath `
        -ArgumentList ([string[]]@('/enum', '{current}')) `
        -AllowedExitCodes ([int[]]@(0))
    Write-SynergyNote -Text ([string[]]@($output | Select-Object -Skip 3 | ForEach-Object { [string]$_ }))
}
