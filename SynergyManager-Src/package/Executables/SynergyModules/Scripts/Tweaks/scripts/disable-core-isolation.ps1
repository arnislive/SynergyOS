# Companion of disable-core-isolation.psd1.
$ErrorActionPreference = 'Stop'

# On an update, a choice made since with the Core Isolation (VBS) launchers stays, as
# every recorded toggle does: Defaults has already replayed it.
if ((Get-SynergyContext).IsUpgrade) {
    Import-SynergyModule -Name Synergy.Toggles
    $record = Get-SynergyToggleState -Name VbsState
    if ($null -ne $record -and $null -ne $record.State) {
        Write-SynergyLog -Message "Keeping the recorded VbsState choice (state $($record.State)) instead of disabling VBS."
        return
    }
}
Import-SynergyModule -Name Synergy.Security
Set-SynergyVbsConfiguration -State Disable -SkipWhenPolicyConflicts
