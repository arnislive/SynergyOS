<p align="center">
  <a href="https://synergyos.arnislive.com">
    <img src="banner.png" alt="SynergyOS — a cleaner Windows 11, in one click" width="100%">
  </a>
</p>

<h1 align="center">SynergyOS</h1>

<p align="center">
  <strong>A cleaner Windows 11, in one click.</strong><br>
  A free Windows 11 playbook for privacy, performance and a quieter desktop.
</p>

<p align="center">
  <a href="https://github.com/arnislive/SynergyOS/releases/latest"><img alt="Release v1.0.0" src="https://img.shields.io/badge/release-v1.0.0-7c5cff?style=for-the-badge"></a>
  <a href="LICENSE"><img alt="License GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-57e3a4?style=for-the-badge"></a>
  <a href="https://synergyos.arnislive.com"><img alt="Website" src="https://img.shields.io/badge/website-synergyos.arnislive.com-5ee7ff?style=for-the-badge"></a>
  <a href="CHANGELOG.md"><img alt="Changelog" src="https://img.shields.io/badge/changelog-1.0.0-ff6bd6?style=for-the-badge"></a>
</p>

<p align="center">
  <a href="https://github.com/arnislive/SynergyOS/releases">Releases</a>
  &nbsp;•&nbsp;
  <a href="CHANGELOG.md">Changelog</a>
  &nbsp;•&nbsp;
  <a href="https://synergyos.arnislive.com/docs">Documentation</a>
  &nbsp;•&nbsp;
  <a href="SECURITY.md">Security</a>
  &nbsp;•&nbsp;
  <a href="https://synergyos.arnislive.com/support">Support</a>
</p>

## What it is

SynergyOS is a playbook, not a Windows distribution. After Windows 11 Pro or Pro N is installed, it removes the noise, turns off unnecessary background work and applies a considered set of privacy and performance changes. Your apps, games, updates and recovery keep working.

**Synergy Manager** is the native front door. It builds a Windows 11 ISO or USB with your choices saved, or applies the playbook to the PC you are using. On every launch it checks GitHub for a newer `SynergyManager.exe`, downloads it, replaces the running app and reopens the new build automatically. It also downloads the latest package, checks your PC, watches Windows Security live and handles the final restart.

Setup finishes with **Dark** mode and the default Synergy wallpaper, with no theme prompt. The **SynergyOS Default**, **SynergyOS Dark** and **SynergyOS Light** themes are pre-installed in Windows Personalization, and all three wallpapers are ready under **Settings → Personalization → Background**.

## Download

| File | What it is |
| --- | --- |
| [**SynergyManager.exe**](https://github.com/arnislive/SynergyOS/releases/latest) | Portable Windows x64 manager. No installer, no drivers, no background service. |
| [**SynergyOS-1.0.0.synergypkg**](https://github.com/arnislive/SynergyOS/releases/latest) | The encrypted 1.0.0 playbook package used by Synergy Manager. |

The manager downloads the latest package from this repository. You can still use **Open package file** to import a saved `.synergypkg` offline.

> **Already on SynergyOS?** 1.0.0 is the new in-place upgrade baseline. Download `SynergyManager.exe` 1.0.0 once if you are on an earlier release; after that, future 1.x packages apply over the same PC without reinstalling Windows. See [In-Place Upgrades](#in-place-upgrades).

## In-Place Upgrades

**Update without reinstalling Windows.** Starting with SynergyOS **1.0.0**, an existing installation can apply a newer `.synergypkg` directly on the same PC. Your files, apps and accounts stay in place, and the playbook refreshes the selected privacy, performance, debloat and appearance changes instead of wiping the system.

- Synergy Manager detects SynergyOS from the installed files under `C:\Windows\SynergyDesktop` or the **Synergy v1.x.x** version stamp, even when an earlier install was modified by hand.
- The playbook re-runs safely: deletions, services, scheduled tasks, AppX/Edge/OneDrive cleanup and shortcuts check what exists first, and the **Synergy Maximum Performance** power plan is reused instead of duplicated.
- Your choices are kept by default, or choose **Choose again** to review them before applying the package.
- The installed system version stamp is refreshed to **Synergy v1.0.0**.

To update in place, open Synergy Manager on the installed PC, choose **Install on this PC**, keep or change your choices, and choose **Install**. No ISO, USB drive or Windows reinstall is needed.

## Supported Windows

**Windows 11 Pro or Pro N, x64**, on the builds listed in Synergy Manager.

Windows 10, Home, Enterprise, Education, Pro for Workstations, LTSC/IoT LTSC, Server, ARM64 and preview builds are **not supported**. The app, the ISO builder and the package front door refuse them with a clear explanation.

## Install

### Before you install

- **Windows:** Windows 11 Pro or Pro N, x64, on a build listed in Synergy Manager. Windows 10, Home, Enterprise, Education, Pro for Workstations, LTSC/IoT LTSC, Server, ARM64 and preview builds are not supported.
- **Account:** a local or Microsoft account with administrator rights. Do not use a work or school (Microsoft Entra ID) account or the built-in Administrator account. Keep User Account Control (UAC) on.
- **Internet:** a working, non-metered connection for Windows and Microsoft Store updates and the playbook download.
- **Power:** keep laptops plugged in until the installation finishes.
- **Antivirus:** uninstall third-party antivirus before you start. Microsoft Defender is supported.
- **Backup:** copy important files to separate storage and check that the backup opens.
- **USB drive:** 16 GB or larger if you create USB media. Creating the drive erases it.

Save your work and close your apps before you start. Setup may close apps and restart the PC.

### In-place install

Use **Install on this PC** when Windows 11 is already fresh and working. Your files stay in place.

1. Download **SynergyManager.exe** from the [latest release](https://github.com/arnislive/SynergyOS/releases/latest).
2. Move it to a local folder you can write to, such as Downloads, and run it. Approve the UAC prompt. Synergy Manager updates itself from GitHub if a newer version is available.
3. Choose **Install on this PC**.
4. Review the checks on **Get ready**, then make your choices. Setup finishes in dark mode with the default Synergy wallpaper.
5. Complete the Windows Security checks, choose **Install** and restart when asked.

If Synergy Manager warns that Windows has been in use, cancel, back up and use a custom ISO or bootable USB instead.

### Custom ISO

Use this when you want a clean installation from a virtual machine, Ventoy or another tool, or when you want to keep the ISO for later.

1. Download **SynergyManager.exe** and run it.
2. Choose **Create an ISO or USB**.
3. Choose a Windows 11 ISO. Let Synergy Manager download one from Microsoft, or select an unmodified x64 ISO you already have. Do not use modified, cracked or unofficial media.
4. Choose Windows 11 Pro or Pro N, the language and architecture, and enter the account name Windows Setup should use.
5. Choose **Save an ISO file**, then choose **Create**.
6. Mount the ISO in a virtual machine or write it to media, then install Windows 11 normally. Use the same edition you chose in Synergy Manager.
7. After Windows Setup and sign-in, Synergy Manager opens and continues at **Get ready**.

### Bootable USB

Use this for a clean installation on a physical PC.

1. Download **SynergyManager.exe** and run it.
2. Choose **Create an ISO or USB**.
3. Choose a Windows 11 ISO, edition, language, architecture and account name as above.
4. Choose **USB drive** and select a 16 GB or larger drive. Creating the drive erases it.
5. Choose **Create** and keep the PC on until it finishes.
6. Boot the target PC from the USB drive, then install Windows 11 normally. Use the same edition you chose in Synergy Manager.
7. After Windows Setup and sign-in, Synergy Manager opens and continues at **Get ready**. Keep the USB drive until the installation is complete.

### During setup

1. **Get ready.** Synergy Manager checks the PC, downloads the latest playbook and installs Windows and Microsoft Store updates. If Windows needs a restart, save your work and restart when asked; Synergy Manager reopens and carries on without another UAC prompt. If a check needs attention, read the fix and choose **Check again**.
2. **Your choices.** Review the security, update, debloat and appearance choices. The recommended answers are preselected. Setup applies dark mode and the default Synergy wallpaper when it finishes, and the Dark and Light themes stay available under **Settings > Personalization**. Every choice that reduces protection explains what it changes.
3. **Windows Security.** Synergy Manager opens Windows Security. Turn off **Tamper Protection**, **Real-time protection**, **Cloud-delivered protection** and **Automatic sample submission**. Synergy Manager watches them live and moves on when all four are off. If it cannot read one, confirm it by hand. If you keep Microsoft Defender, turn the switches back on after the install.
4. **Install.** Save your work, close your apps and keep the PC plugged in. Choose **Install** and do not start a second installation. When it finishes, restart when asked.

After the restart, sign in and let Synergy Manager finish. The completion screen appears after the restart. If Synergy Manager does not reopen, run **SynergyManager.exe** again and choose **Continue setup** on Home. Do not start a new install. A **Synergy Desktop** shortcut on the desktop opens the controls folder at `C:\Windows\SynergyDesktop`.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="SynergyManager-Src/docs/images/synergy-manager-get-ready-dark.png?v=1.0.0">
    <img src="SynergyManager-Src/docs/images/synergy-manager-get-ready-light.png?v=1.0.0" alt="Synergy Manager's Get ready screen with the PC checks passed, the playbook ready and Windows updates complete" width="720">
  </picture>
</p>

### If something goes wrong

- **A check fails:** the check says what to change and often opens the right Windows Settings page. Fix it and choose **Check again**.
- **An install stops:** open Synergy Manager and read the message on the Install step. Choose **Try again** or **Go to Get ready** if offered. Do not start a second install.
- **You need help:** export diagnostics or send a report from Synergy Manager, or use the [support page](https://synergyos.arnislive.com/support).

The full illustrated guide is at [synergyos.arnislive.com/docs#install](https://synergyos.arnislive.com/docs#install).

## What SynergyOS changes

| Area | What it does |
| --- | --- |
| **Privacy** | Turns off selected telemetry, advertising ID, activity history, suggestions and cloud content through supported policies. |
| **Performance** | Reduces background services and startup entries, and applies the **Synergy Maximum Performance** power plan. |
| **Debloat** | Removes optional consumer apps, OneDrive, Teams and selected inbox apps. Protected components stay. |
| **Security** | Makes Defender, processor mitigations, VBS and Windows Update explicit choices. The safe answer is the default. |
| **Appearance** | Finishes setup in dark mode with the default Synergy wallpaper, installs the SynergyOS Default, Dark and Light themes, and registers all three wallpapers in Personalization. |
| **Synergy Optimizer** | Optional separate paid app. Setup adds a desktop shortcut to optimizer.arnislive.com with the Synergy icon, or skips it. No Optimizer installer is downloaded or run by SynergyOS. |

Every choice is explained before it is applied. Every change is logged, and restore controls live in the **Synergy Desktop** folder on the installed PC. The desktop shortcut with that name opens it.

## Verify a download

```powershell
Get-FileHash .\SynergyOS-1.0.0.synergypkg -Algorithm SHA256
Get-FileHash .\SynergyManager.exe -Algorithm SHA256
```

`SynergyOS-1.0.0.synergypkg`

- Size: **14,433,896 bytes**
- SHA-256: `B9F3CCBC0465D34CBC7C166B7CAFB921F1470EAA4DC6C070FB1390F9713E9752`

`SynergyManager.exe`

- Size: **25,103,872 bytes**
- SHA-256: `01CFFBF0639CB1437C30200805A08BBF59459556701C972151799992490EDF45`

The same values are in [`docs/releases/v1.0.0.md`](docs/releases/v1.0.0.md) and on the [website changelog](https://synergyos.arnislive.com/changelog). Release assets are attached to the GitHub release and nothing is downloaded silently.

## Build from source

Requirements: Windows 11 x64, PowerShell 7.2 or later, Git, the MSVC Rust toolchain and Visual Studio 2022 Build Tools with the Windows SDK.

Build the playbook package:

```powershell
git clone https://github.com/arnislive/SynergyOS.git
cd SynergyOS
pwsh -File .\Build-SynergyPackage.ps1
```

The script validates the package format, encryption, file parity and manifest version, then writes `dist\SynergyOS-1.0.0.synergypkg` with its SHA-256.

Build Synergy Manager:

```powershell
cd .\SynergyManager-Src\app
pwsh -File .\tools\Build-Release.ps1
```

The release build verifies dependency notices and writes the portable executable to `target\x86_64-pc-windows-msvc\release\SynergyManager.exe`.

Run the tests:

```powershell
cd .\SynergyManager-Src\app
cargo test --locked

cd ..\..
powershell -ExecutionPolicy Bypass -Command "Invoke-Pester -Path .\SynergyManager-Src\tests -Output Normal"
```

Build and test details are in [`SynergyManager-Src/README.md`](SynergyManager-Src/README.md), [`building.md`](SynergyManager-Src/docs/building.md) and [`testing.md`](SynergyManager-Src/docs/testing.md).

## Project layout

| Path | What it contains |
| --- | --- |
| [`SynergyManager-Src/app/`](SynergyManager-Src/app/) | Synergy Manager's Rust source, UI, Windows integration and tests. |
| [`SynergyManager-Src/package/`](SynergyManager-Src/package/) | The PowerShell playbook, modules, scripts, catalog, themes, wallpapers and packaged assets. |
| [`SynergyManager-Src/tests/`](SynergyManager-Src/tests/) | Pester tests for the playbook scripts and package contract. |
| [`SynergyManager-Src/tools/`](SynergyManager-Src/tools/) | Build, package, release and validation tooling. |
| [`SynergyManager-Src/services/`](SynergyManager-Src/services/) | The report-intake service and MCP server. |
| [`Build-SynergyPackage.ps1`](Build-SynergyPackage.ps1) | Builds and validates the encrypted playbook package. |
| [`CHANGELOG.md`](CHANGELOG.md) | Release history. |
| [`SECURITY.md`](SECURITY.md) | How to report a vulnerability. |
| [`CREDITS.txt`](CREDITS.txt) | Full upstream attribution under GPL-3.0. |

## Changelog

See [`CHANGELOG.md`](CHANGELOG.md) for the full history and [`docs/releases/v1.0.0.md`](docs/releases/v1.0.0.md) for this release's notes and hashes.

## Security

Please do not open a public issue with exploit details, credentials or personal data. Read [`SECURITY.md`](SECURITY.md) for the private reporting route and the supported versions.

## Website

The public site lives at **https://synergyos.arnislive.com**.

- [Download](https://synergyos.arnislive.com/download)
- [Documentation](https://synergyos.arnislive.com/docs)
- [Releases](https://synergyos.arnislive.com/releases)
- [Changelog](https://synergyos.arnislive.com/changelog)
- [Support](https://synergyos.arnislive.com/support)

## Support

Support is handled by the SynergyOS team through the [support page](https://synergyos.arnislive.com/support), [support@synergy.arnislive.com](mailto:support@synergy.arnislive.com) and [Telegram @synergy_optimizer](https://t.me/synergy_optimizer). Do not post passwords, licence keys, personal files or unredacted logs.

Synergy Manager can prepare diagnostics locally and send a report only after you review it. The export removes your user name, PC name, email addresses and known passwords or keys. A report asks for your email address so support can reply. Reports are deleted after 90 days.

## Credits & License

SynergyOS and Synergy Manager are free software under the [GNU General Public License v3.0](LICENSE). SynergyOS is inspired by the AtlasOS project. We give the Atlas team complete credit for their work and thank them for building such a great project. AtlasOS is Copyright (C) the AtlasOS contributors and is licensed under GPL-3.0; AtlasOS-derived work remains under GPL-3.0 with the upstream notices kept. Third-party notices are included in the package and in the application. The repository keeps the full upstream credit in [CREDITS.txt](CREDITS.txt).

SynergyOS does not include Windows and does not change Windows activation. You need your own Windows licence. Synergy Optimizer is a separate paid proprietary product with its own terms, privacy policy and refund policy.

Windows is a trademark of Microsoft Corporation. SynergyOS is an independent project and is not affiliated with or endorsed by Microsoft or the AtlasOS project.
