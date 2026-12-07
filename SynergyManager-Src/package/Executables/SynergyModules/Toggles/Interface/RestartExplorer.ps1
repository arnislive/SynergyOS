# Companion for the RestartExplorer toggle. Show-SynergyRestartExplorerMessage runs in the
# launcher's own process, as you, when you run the launcher; the engine restarts File Explorer
# itself, and nothing is recorded.

function Show-SynergyRestartExplorerMessage {
    param($Toggle)

    # The engine performs and announces the Explorer restart through Reboot =
    # RestartExplorer; this action has nothing to add.
    [void]$Toggle
}
