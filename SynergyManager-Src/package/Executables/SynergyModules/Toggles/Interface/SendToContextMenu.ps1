# Companion for the SendToContextMenu toggle: lets you choose which Send to entries to hide or
# show for your account. Invoke-SynergySendToContextMenuChooser runs in the launcher's own
# process, as you, when you run the launcher; nothing is recorded.

function Invoke-SynergySendToContextMenuChooser {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Shell
    if ($Toggle.Silent) {
        Set-SynergySendToContextMenu -DebloatDefaults
        return
    }

    if (-not (Set-SynergySendToContextMenu)) {
        return
    }
    # The engine never restarts Explorer from an elevated process, so asking here would
    # offer a restart that can't happen.
    if ((Test-SynergySystem) -or (Test-SynergyAdmin)) {
        Write-SynergyLog -NoConsole -Message 'The Send To items changed in an elevated window, so no File Explorer restart was offered.'
        Write-SynergyNextStep -Text 'Restart File Explorer from a normal (non-administrator) window, or sign out and back in, to see the change.'
        return
    }
    if (-not (Read-SynergyYesNo -Question 'Restart File Explorer now to apply the change?' -DefaultYes)) {
        return
    }
    # The items have already changed, so a failed refresh leaves the run partly done
    # rather than not applied.
    try {
        Write-SynergyStep -Text 'Restarting File Explorer...'
        Invoke-SynergyToggleCurrentSessionShellRefresh -Operation ExplorerRefresh
    }
    catch {
        Write-SynergyLog -Level Warning -NoConsole -Message "The Send To Explorer refresh failed: $($_.Exception.Message)"
        Write-SynergyPartial -Text "The Send To items changed, but File Explorer couldn't be restarted. Restart File Explorer, or sign out and back in."
    }
}
