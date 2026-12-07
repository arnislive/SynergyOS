# AGENTS.md — permanent SynergyOS release rules

These rules apply to every future SynergyOS release. Do not weaken them without an explicit product decision recorded in the release notes.

## Versioning

- The product version is a strict three-part SemVer: `major.minor.patch` (`1.0.0`, `1.0.1`, ...). No leading `v` in `synergy.json`.
- `SynergyManager-Src/package/synergy.json` is the single source of truth. `SynergyManager-Src/app/Cargo.toml` and the `SynergyManager` entry in `app/Cargo.lock` must match it exactly.
- Use `SynergyManager-Src/tools/build/Set-SynergyVersion.ps1 -Version X.Y.Z` for bumps, then curate `updatableFrom` by hand. Never list a version newer than the package being built.
- Never lower the version below the newest published tag, reuse a tag, or republish an existing GitHub release. A deliberate version reset requires a new baseline decision and a fresh tag.
- Do not rewrite dependency versions in `Cargo.lock`, `THIRD-PARTY-NOTICES.txt`, `dependency-inventory.json`, `supplements.json`, vendored lockfiles or PowerShell `ModuleVersion` fields.
- After any `Cargo.lock` change, run `SynergyManager-Src/app/tools/Export-DependencyNotices.ps1` before `Build-Release.ps1`.

## In-place upgrades are the default

- SynergyOS 1.x must support applying a 1.x `.synergypkg` over an existing 1.x install without reinstalling Windows.
- The manager must detect an existing install from `C:\Windows\SynergyDesktop`, `C:\Windows\SynergyModules`, or a `Synergy v1.x.x` OEM/registry stamp, even when the install was modified by hand.
- The package front door (`Resolve-SynergyInstallMode`) must apply the same detection and the same 1.x in-place policy as the manager.
- Playbook re-runs must be idempotent. Guard file/folder deletions, registry removals, scheduled tasks, service changes, AppX/Edge/OneDrive cleanup and shortcut refreshes with existence checks and `-ErrorAction SilentlyContinue` where a missing object is expected.
- Refresh `C:\Windows\SynergyDesktop`, the desktop shortcuts and the installed OEM stamp. The stamp remains `Synergy v<version>`.
- Check `powercfg /list` before creating **Synergy Maximum Performance**; reuse the fixed Synergy scheme and never create a duplicate power plan.
- Do not make a package that can only clean-install unless that is an explicit, documented decision.

## Synchronization

Every release must keep these surfaces consistent:

- `README.md`, `SECURITY.md`, `CHANGELOG.md`, `docs/releases/v<version>.md`.
- `SynergyManager-Src/package/synergy.json`, `app/Cargo.toml`, `app/Cargo.lock`, the package manifest and the OEM version stamp.
- GitHub release title, tag, notes, assets and `SHA256SUMS.txt`.
- Website `release.json`, `assets/site.js`, `index.html`, `download.html`, `changelog.html`, `releases.html`, `docs.html`, `support.html`, legal pages and all `?v=<version>` cache-busters.
- `docs/website-sync/` must be a byte-for-byte snapshot of the deployed website source.
- Download filenames, sizes and SHA-256 values must match the built `SynergyOS-<version>.synergypkg` and `SynergyManager.exe` everywhere.

## Release gate

1. Parse every `.ps1` under `SynergyManager-Src/` and the source tree with `[System.Management.Automation.Language.Parser]::ParseFile`; zero syntax errors.
2. Run `cargo fmt --all -- --check` and `cargo test --locked` in `SynergyManager-Src/app`.
3. Run `SynergyManager-Src/app/tools/Export-DependencyNotices.ps1`, then `SynergyManager-Src/app/tools/Build-Release.ps1`.
4. Run `Build-SynergyPackage.ps1`; it must pass its version, manifest, `updatableFrom`, in-place and idempotency checks.
5. Build the package and manager, regenerate `dist/SHA256SUMS.txt`, and update all hashes before committing.
6. Commit, tag `v<version>`, push `main` and the tag, publish the GitHub release, deploy the website, and verify the live release metadata, assets and page hashes.
7. Keep the DEFAULT DESKTOP website card static with `wallpaper.jpg`; do not add a Light/Dark switcher to that card. Themes stay in Windows Settings → Personalization.
8. Respect `prefers-reduced-motion`; animate transform and opacity, not layout or paint-heavy properties.
