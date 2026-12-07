# Synergy Manager

Synergy Manager is the Windows 11 desktop app that installs and updates Synergy, creates Synergy ISOs and USB drives, and sends diagnostics and reports to the Synergy team.
This guide is for contributors who build, test or review it; user documentation lives on the [Synergy documentation site](https://synergyos.arnislive.com/docs).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../docs/images/synergy-manager-get-ready-dark.png?v=1.0.0">
  <img src="../docs/images/synergy-manager-get-ready-light.png?v=1.0.0" alt="Synergy Manager's Get ready step, with the PC checks passed, the Synergy package ready and Windows up to date" width="720">
</picture>

## Requirements

- Windows 11, build 22621 or later, for the window's Mica backdrop.
  Earlier builds, Windows 10 among them, draw no Mica, so the window paints a solid background there instead.
- [rustup](https://rustup.rs/); `rust-toolchain.toml` pins the compiler, so local and CI builds use the same one.
- The Visual Studio build tools, whose `rc.exe` embeds the icon and version resource.
- PowerShell 7.2 or later (`pwsh`) for the release build and the review scripts.

## Automatic updates

Every normal launch of a release build checks the latest release in
[`arnislive/SynergyOS`](https://github.com/arnislive/SynergyOS) for a newer
`SynergyManager.exe`. The download is verified with GitHub's published
SHA-256, staged under `%LOCALAPPDATA%\SynergyOS\App\Updates`, and installed by
a detached PowerShell helper after the app exits. The helper keeps a backup,
replaces the executable, and reopens the new build. A user-writable copy
updates without elevation; a copy under Program Files asks for administrator
permission once. Set `SYNERGY_DISABLE_UPDATE=1` for review runs.

## Quick start

Run these commands from `app/`.
The first build compiles GPUI and takes a few minutes.

### Run

```powershell
cargo run
```

This makes a development build; distribute and measure only the release executable.

### Test

```powershell
cargo test --locked
```

The tests drive the real model headless, and start Windows PowerShell only against harmless stub scripts, so nothing is installed.

### Before a pull request

```powershell
cargo fmt --all -- --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
```

### Release build

```powershell
pwsh -NoProfile -File tools/Build-Release.ps1
```

The script writes `target/x86_64-pc-windows-msvc/release/SynergyManager.exe`.
[Development](docs/development.md) covers tester builds, the embedded-package tests and CI.

## What the app does

- **Installs and updates Synergy.**
  Home shows the installed version and checks GitHub for newer releases.
  The install has four steps, **Get ready**, **Your choices**, **Windows Security** and **Install**, and ends by running the front door, `Entry\Install-Synergy.ps1`, the script in the Synergy package that installs Synergy.
- **Creates media.**
  Home offers **Create a Synergy ISO**, and recommends it where Windows on the PC has been in use. It builds Windows 11 installation media that applies Synergy after Windows setup, and can write it to a USB drive.
- **Helps with problems.**
  **Export diagnostics** saves a ZIP for a bug report, and **Send a report** sends a message privately to the Synergy team.

The app follows the Windows display language, with English as the source and preview translations in other languages.
It's written in Rust on [GPUI](https://github.com/zed-industries/zed/tree/main/crates/gpui), Zed's GPU-accelerated UI framework, and draws its own Windows 11 Fluent controls.

## Documentation

| Page | Covers |
| --- | --- |
| [Development](docs/development.md) | Building, testing, release and tester builds, and CI. |
| [Architecture](docs/architecture.md) | The source layout, the model and its background tasks, packages and tests. |
| [The install flow](docs/install-flow.md) | The four steps, the system checks, running the install, the restart, settings and recovery. |
| [Creating a Synergy ISO](docs/iso-creation.md) | Creating an ISO and a USB drive, and what happens on the new PC. |
| [ISO internals](docs/iso-internals.md) | How the ISO and USB workers build, verify and hand over media. |
| [Review tools](docs/review-tools.md) | Flags, environment variables and preview states for reviewing every screen. |
| [Accessibility](docs/accessibility.md) | Accessible roles, keyboard behaviour, Narrator, themes and text size. |
| [Languages](docs/i18n.md) | Language selection, catalogs, adding a language, translation review and package text. |
| [Translation guidance](docs/translating.md) | Each language's conventions and open terminology questions. |
| [Writing for Synergy](docs/writing.md) | The interface copy guide. |
| [App performance](docs/performance.md) | Measuring startup, idle and resize, and the build settings. |
| [Tester builds](docs/rc-testers-build.md) | Building and checking a release candidate with a bundled Synergy package. |
| [Licence notices](licenses/README.md) | The third-party notices and how to update them. |
| [Diagnostics](../docs/diagnostics.md) | Log locations, collection limits and the reporting process. |

Documentation and code comments follow the [writing style](../docs/style.md).
The vendored GPUI crates and AccessKit's Windows adapter each describe their Synergy changes in an `SYNERGY-PATCH.md` under `vendor/`.
