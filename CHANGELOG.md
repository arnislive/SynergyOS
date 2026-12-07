# Changelog

All notable changes to SynergyOS and Synergy Manager are recorded here. Releases are published on [GitHub](https://github.com/arnislive/SynergyOS/releases) and on the [SynergyOS changelog](https://synergyos.arnislive.com/changelog).

## [1.0.0] - 2026-12-07

### In-Place Upgrades — update without reinstalling Windows

- SynergyOS **1.0.0** is the new in-place upgrade baseline. An existing installation can apply a newer `.synergypkg` directly on the same PC without wiping files, apps or accounts.
- Synergy Manager recognises an existing install from `C:\Windows\SynergyDesktop` or the **Synergy v1.x.x** version stamp, even when the installation was modified by hand.
- The playbook re-runs idempotently: file and folder deletions, registry removals, scheduled tasks, service changes and AppX/Edge/OneDrive cleanup check what exists first and continue cleanly when it does not.
- `C:\Windows\SynergyDesktop` and the desktop shortcuts are refreshed in place, and **Synergy Maximum Performance** is reused from `powercfg /list` instead of being duplicated.
- The installed system version stamp is refreshed to **Synergy v1.0.0**.
- Keep your existing choices or choose again before applying an update.

### Preserved from the previous release line

- The smaller-wordmark light wallpaper, the refined default `wallpaper.jpg` without the vertical strip, and the untouched `dark.png`.
- Synergy Manager's self-update fix: ordinary Windows paths for the update helper, path-safe .NET APIs, retries for transient file locks, and a 30-minute failure cooldown instead of a crash/reopen loop.
- The native Windows 11 manager, ISO and USB builders, Windows Security monitoring, restart handling and package verification.

### Changed

- The project version is a strict three-part **1.0.0** across the manager, playbook package, Windows Settings OEM stamp, build scripts, README, release notes and website.
- `Build-SynergyPackage.ps1` derives the package version from `synergy.json` and checks it against `Cargo.toml`, `Cargo.lock`, `updatableFrom` and the in-place upgrade guards.
- The website adds a prominent **In-Place Upgrades** section, smoother GPU-accelerated reveal and hover transitions, and clearer download metadata while keeping the DEFAULT DESKTOP card static with `wallpaper.jpg`.
- Added permanent release rules in `AGENTS.md` and `SynergyManager-Src/AGENTS.md`.

### Note

- If you are on an earlier release, download the 1.0.0 `SynergyManager.exe` once. From 1.0.0 onward, future 1.x releases can be applied in place.
- Older release notes are preserved in Git history and on their GitHub tags; this changelog starts the 1.0.0 baseline.
