# AGENTS.md — Synergy Manager and playbook

The repository root `AGENTS.md` contains the permanent release rules. These are the manager-specific invariants:

## Version and build

- `package/synergy.json`, `app/Cargo.toml` and the `SynergyManager` entry in `app/Cargo.lock` must use the same strict three-part version.
- Bump with `tools/build/Set-SynergyVersion.ps1 -Version X.Y.Z`, then curate `package/synergy.json` `updatableFrom` by hand. Never promise a source version newer than the package.
- Regenerate dependency notices after any `Cargo.lock` change: `app/tools/Export-DependencyNotices.ps1`.
- Build the release executable only with `app/tools/Build-Release.ps1` (it runs the dependency-notice check first).

## In-place upgrade contract

- `app/src/services/synergy_state.rs` must recognise existing installs from `C:\Windows\SynergyDesktop`, `C:\Windows\SynergyModules\Scripts`, `state.json`, or a `Synergy v1.x.x` registry/OEM stamp.
- `SynergyManager-Src/package/Executables/SynergyModules/Scripts/Modules/Synergy.InstallState/Synergy.InstallState.psm1` must resolve the same evidence to `Upgrade`/`Reapply`, not refuse it.
- Any 1.x install may apply any 1.x package in place. Older 0.x sources remain governed by `updatableFrom`.
- `app/src/services/synergy_state.rs` tests must cover `SynergyDesktop`, no-version → 1.0.0 baseline, and the 1.x `allows` policy.

## Playbook idempotency

- Do not add an unguarded `Remove-Item`, registry deletion, scheduled-task change, service change, AppX removal, Edge/OneDrive removal or shortcut refresh. Check for the object first and tolerate it being absent.
- Keep the central guarded engines: `Synergy.Registry`, `Synergy.Services`, `Synergy.TasksProcs`, `Synergy.Appx`, `Synergy.Shortcuts`.
- `Power.ps1` must check `powercfg /list` and reuse the fixed **Synergy Maximum Performance** GUID. Never delete-and-recreate a listed plan or create a second one.
- `Install-Plan.ps1` must run `Tweak/scripts/set-power-settings` for upgrades and reapplies so the power plan is refreshed; the power module makes that safe.
- The OEM stamp placeholder `SynergyVersionUndefined` is replaced at build time with `Synergy v<version>`. Do not hardcode a version in the playbook.

## Tests

- Add or update a Rust test for every identity or eligibility change.
- Add or update a Pester test for every front-door, install-state, power-plan or destructive-guard change.
- Run `cargo test --locked` and the package Pester suites before publishing.
