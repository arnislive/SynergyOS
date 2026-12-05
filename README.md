<p align="center">
  <a href="https://synergyos.arnislive.com">
    <img src="https://synergyos.arnislive.com/assets/synergy-app.png?v=1.0.1" alt="SynergyOS" width="104" height="104">
  </a>
</p>

<h1 align="center">SynergyOS</h1>

<p align="center">
  <strong>A cleaner Windows 11, in one click.</strong><br>
  A free Windows 11 playbook for privacy, performance and a quieter desktop.
</p>

<p align="center">
  <a href="https://github.com/arnislive/SynergyOS/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/arnislive/SynergyOS?style=for-the-badge&color=7c5cff&label=release"></a>
  <a href="LICENSE"><img alt="GPL-3.0" src="https://img.shields.io/badge/licence-GPL--3.0-7c5cff?style=for-the-badge"></a>
  <a href="SynergyManager-Src"><img alt="Source code" src="https://img.shields.io/badge/source-open%20source-57e3a4?style=for-the-badge"></a>
  <img alt="Windows 11 x64" src="https://img.shields.io/badge/Windows-11%20x64-5ee7ff?style=for-the-badge">
  <a href="https://synergyos.arnislive.com"><img alt="Website" src="https://img.shields.io/badge/website-synergyos.arnislive.com-ff6bd6?style=for-the-badge"></a>
</p>

<p align="center">
  <a href="https://synergyos.arnislive.com/download">Download</a>
  &nbsp;•&nbsp;
  <a href="https://synergyos.arnislive.com/docs">Documentation</a>
  &nbsp;•&nbsp;
  <a href="https://synergyos.arnislive.com/releases">Releases</a>
  &nbsp;•&nbsp;
  <a href="https://synergyos.arnislive.com/support">Support</a>
  &nbsp;•&nbsp;
  <a href="https://t.me/synergy_optimizer">Telegram</a>
</p>

<p align="center">
  <img src="https://synergyos.arnislive.com/assets/synergy-dark.jpg?v=1.0.1" alt="SynergyOS wallpaper" width="100%">
</p>

## Source code

SynergyOS is open source under GPL-3.0. The complete source for Synergy Manager and the SynergyOS playbook is in [`SynergyManager-Src/`](SynergyManager-Src/):

| Path | What it contains |
| --- | --- |
| [`app/`](SynergyManager-Src/app/) | Synergy Manager's Rust source, UI, Windows integration and tests. |
| [`package/`](SynergyManager-Src/package/) | The PowerShell playbook, modules, scripts, catalog, wallpapers and packaged assets. |
| [`tests/`](SynergyManager-Src/tests/) | Pester tests for the playbook scripts and package contract. |
| [`tools/`](SynergyManager-Src/tools/) | Build, package, release and validation tooling. |
| [`services/`](SynergyManager-Src/services/) | The report-intake service and MCP server. |
| [`CREDITS.txt`](SynergyManager-Src/CREDITS.txt) | Full AtlasOS and upstream attribution under GPL-3.0. |
| [`.gitignore`](SynergyManager-Src/.gitignore) | Ignore rules for local build output, credentials and test artifacts. |

Build and test instructions are in [`SynergyManager-Src/README.md`](SynergyManager-Src/README.md), [`building.md`](SynergyManager-Src/docs/building.md) and [`testing.md`](SynergyManager-Src/docs/testing.md). See [`CONTRIBUTING.md`](CONTRIBUTING.md) to get involved.

The website and its source are maintained privately and are not part of this repository.

## What it is

SynergyOS is a playbook, not a Windows distribution. After a supported Windows 11 edition is installed, it removes the noise, turns off unnecessary background work and applies a considered set of privacy and performance changes. Your apps, games, updates and recovery keep working.

**Synergy Manager** is the native front door. It builds a Windows 11 ISO or USB with your choices saved, or applies the playbook to the PC you are using. On every launch it checks GitHub for a newer `SynergyManager.exe`, downloads it, replaces the running app and reopens the new build automatically. It also downloads the latest package, checks your PC, watches Windows Security live and handles the final restart.

## Download

| File | What it is |
| --- | --- |
| [**SynergyManager.exe**](https://github.com/arnislive/SynergyOS/releases/latest) | Portable Windows x64 manager. No installer, no drivers, no background service. |
| [**SynergyOS-1.0.1.synergypkg**](https://github.com/arnislive/SynergyOS/releases/latest) | The encrypted 1.0.1 playbook package used by Synergy Manager. |

The manager downloads the latest package from this repository. You can still use **Open package file** to import a saved `.synergypkg` offline. If GitHub is unavailable, it falls back to the SynergyOS website's release proxy and the published `release.json`.

## Supported Windows

**Windows 11 Pro, Enterprise or Education (including N editions), x64**, on the builds listed in Synergy Manager.

Windows 10, Home, LTSC/IoT LTSC, Server, ARM64 and preview builds are **not supported**. The app, the ISO builder and the package front door refuse them with a clear explanation.

## What SynergyOS changes

| Area | What it does |
| --- | --- |
| **Privacy** | Turns off selected telemetry, advertising ID, activity history, suggestions and cloud content through supported policies. |
| **Performance** | Reduces background services and startup entries, and tunes power behaviour for responsiveness. |
| **Debloat** | Removes optional consumer apps, OneDrive, Teams and selected inbox apps. Protected components stay. |
| **Security** | Makes Defender, processor mitigations, VBS and Windows Update explicit choices. The safe answer is the default. |
| **Usability** | Cleans shell defaults, keeps Explorer and Settings working, and applies the Synergy wallpaper as the desktop default. |
| **Synergy Optimizer** | Optional separate paid app. Setup adds a desktop shortcut to optimizer.arnislive.com with the Synergy icon, or skips it. No setup binary is downloaded or run by SynergyOS. |

Every choice is explained before it is applied. Every change is logged, and restore controls live in the SynergyOS folder on the installed PC.

## Install

### Before you install

- **Windows:** Windows 11 Pro, Enterprise or Education (including N editions), x64, on a build listed in Synergy Manager. Windows 10, Home, LTSC/IoT LTSC, Server, ARM64 and preview builds are not supported.
- **Account:** a local or Microsoft account with administrator rights. Do not use a work or school (Microsoft Entra ID) account or the built-in Administrator account. Keep User Account Control (UAC) on.
- **Internet:** a working, non-metered connection for Windows and Microsoft Store updates and the playbook download.
- **Power:** keep laptops plugged in until the installation finishes.
- **Antivirus:** uninstall third-party antivirus before you start. Microsoft Defender is supported.
- **Backup:** copy important files to separate storage and check that the backup opens.
- **USB drive:** 16 GB or larger if you create USB media. Creating the drive erases it.

Save your work and close your apps before you start. Setup may close apps and restart the PC.

### Clean install (recommended)

1. Download **SynergyManager.exe** from the [latest release](https://github.com/arnislive/SynergyOS/releases/latest).
2. Move it to a local folder you can write to, such as Downloads, and run it. Approve the UAC prompt. Synergy Manager updates itself from GitHub if a newer version is available.
3. Choose **Create an ISO or USB**.
4. Choose a Windows 11 ISO. Let Synergy Manager download one from Microsoft, or select an unmodified x64 ISO you already have. Do not use modified, cracked or unofficial media.
5. Choose the edition, language and architecture, and enter the account name Windows Setup should use.
6. Choose where to write the media: save an ISO file, or select a 16 GB or larger USB drive. Creating USB media erases that drive.
7. Choose **Create** and keep the PC on until it finishes.
8. Boot the PC from the USB drive or mount the ISO in a virtual machine, then install Windows 11 normally. Use the same edition you chose in Synergy Manager.
9. After Windows Setup and sign-in, Synergy Manager opens and continues at **Get ready**. Keep the USB drive until the installation is complete.

### Install on this PC

Use **Install on this PC** only when Windows 11 is already fresh and working. Your files stay in place. If Synergy Manager warns that Windows has been in use, cancel, back up and use a clean install instead.

### During setup

1. **Get ready.** Synergy Manager checks the PC, downloads the latest playbook and installs Windows and Microsoft Store updates. If Windows needs a restart, save your work and restart when asked; Synergy Manager reopens and carries on. If a check needs attention, read the fix and choose **Check again**.
2. **Your choices.** Review the security, update, debloat and optional browser choices. The recommended answers are preselected, and every choice that reduces protection explains what it changes.
3. **Windows Security.** Synergy Manager opens Windows Security. Turn off **Tamper Protection**, **Real-time protection**, **Cloud-delivered protection** and **Automatic sample submission**. Synergy Manager watches them live and moves on when all four are off. If it cannot read one, confirm it by hand. If you keep Microsoft Defender, turn the switches back on after the install.
4. **Install.** Save your work, close your apps and keep the PC plugged in. Choose **Install** and do not start a second installation. When it finishes, restart when asked.

After the restart, sign in and let Synergy Manager finish. The completion screen appears after the restart. If Synergy Manager does not reopen, run **SynergyManager.exe** again and choose **Continue setup** on Home. Do not start a new install.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="SynergyManager-Src/docs/images/synergy-manager-get-ready-dark.png?v=1.0.1">
    <img src="SynergyManager-Src/docs/images/synergy-manager-get-ready-light.png?v=1.0.1" alt="Synergy Manager's Get ready screen with the PC checks passed, the playbook ready and Windows updates complete" width="720">
  </picture>
</p>

### If something goes wrong

- **A check fails:** the check says what to change and often opens the right Windows Settings page. Fix it and choose **Check again**.
- **An install stops:** open Synergy Manager and read the message on the Install step. Choose **Try again** or **Go to Get ready** if offered. Do not start a second install.
- **You need help:** export diagnostics or send a report from Synergy Manager, or use the [support page](https://synergyos.arnislive.com/support).

The full illustrated guide is at [synergyos.arnislive.com/docs#install](https://synergyos.arnislive.com/docs#install).

## Verify a download

```powershell
Get-FileHash .\SynergyOS-1.0.1.synergypkg -Algorithm SHA256
```

SHA-256: `12ABD57F1858203E88147B466E71B99EAB4EDCEF52BA4FB0AB4B4512D8A70CE9`

Release assets are attached to the GitHub release and nothing is downloaded silently.

## Website

The public site lives at **https://synergyos.arnislive.com**. The website source is maintained privately and is not part of this repository.

- [Download](https://synergyos.arnislive.com/download)
- [Documentation](https://synergyos.arnislive.com/docs)
- [Releases](https://synergyos.arnislive.com/releases)
- [Support](https://synergyos.arnislive.com/support)
- [Terms](https://synergyos.arnislive.com/legal/terms)
- [Privacy](https://synergyos.arnislive.com/legal/privacy)
- [How your data is handled](https://synergyos.arnislive.com/legal/data)
- [Cookies](https://synergyos.arnislive.com/legal/cookies)
- [Copyright and DMCA](https://synergyos.arnislive.com/legal/dmca)
- [Refunds](https://synergyos.arnislive.com/legal/refunds)

## Support

Support is handled by the SynergyOS team through the [support page](https://synergyos.arnislive.com/support), [support@synergy.arnislive.com](mailto:support@synergy.arnislive.com) and [Telegram @synergy_optimizer](https://t.me/synergy_optimizer). Do not post passwords, licence keys, personal files or unredacted logs.

Synergy Manager can prepare diagnostics locally and send a report only after you review it. The export removes your user name, PC name, email addresses and known passwords or keys. A report asks for your email address so support can reply. Reports are deleted after 90 days.

## Licence

SynergyOS and Synergy Manager are free software under the [GNU General Public License v3.0](LICENSE). SynergyOS is inspired by the AtlasOS project. We give the Atlas team complete credit for their work and thank them for building such a great project. AtlasOS is Copyright (C) the AtlasOS contributors and is licensed under GPL-3.0; AtlasOS-derived work remains under GPL-3.0 with the upstream notices kept. Third-party notices are included in the package and in the application. The repository keeps the full upstream credit in [CREDITS.txt](CREDITS.txt).

SynergyOS does not include Windows and does not change Windows activation. You need your own Windows licence. Synergy Optimizer is a separate paid product with its own terms, privacy policy and refund policy.

Windows is a trademark of Microsoft Corporation. SynergyOS is an independent project and is not affiliated with or endorsed by Microsoft or the AtlasOS project.
