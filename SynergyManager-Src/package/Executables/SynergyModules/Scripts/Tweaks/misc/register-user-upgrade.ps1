# Companion of register-user-upgrade.psd1.
$ErrorActionPreference = 'Stop'

# Update-SynergyUser brings every other account up to date at its next sign-in; the
# installing account's own pass runs during the install. With no other account, the
# sign-in entry would only start PowerShell at every sign-in, so it's removed instead.
$runPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
$runName = 'SynergyUserUpgrade'
$installingSid = [string](Get-SynergyContext).InteractiveUserSid
$profileListPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
$otherAccounts = @(Get-ChildItem -LiteralPath $profileListPath -ErrorAction Stop | Where-Object {
        $_.PSChildName -match '^S-1-(5-21|12-1)-\d+-\d+-\d+-\d+$' -and $_.PSChildName -cne $installingSid
    })

if ($otherAccounts.Count -eq 0) {
    Remove-SynergyRegistryValue -Path $runPath -Name $runName
    Write-SynergyLog -Message 'No other account needs this update at sign-in, so the SynergyUserUpgrade sign-in entry is removed.'
    return
}

Set-SynergyRegistryValue -Path $runPath -Name $runName -Type ExpandString `
    -Data '"%windir%\System32\wscript.exe" "%windir%\SynergyModules\Scripts\Entry\Invoke-SynergyUserUpgradeHidden.vbs"'
Write-SynergyLog -Message "$($otherAccounts.Count) other account(s) get this update at their next sign-in."
