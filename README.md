<p align="center">
  <a href="https://synergyos.arnislive.com">
    <img src="https://synergyos.arnislive.com/assets/synergy-app.png?v=1.0.1" alt="SynergyOS" width="104" height="104">
  </a>
</p>

<h1 align="center">SynergyOS</h1>

<p align="center">
  <strong>A cleaner Windows 11 Pro, in one click.</strong><br>
  A free Windows 11 Pro playbook for privacy, performance and a quieter desktop.
</p>

<p align="center">
  <a href="https://github.com/arnislive/SynergyOS/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/arnislive/SynergyOS?style=for-the-badge&color=7c5cff&label=release"></a>
  <a href="LICENSE"><img alt="GPL-3.0" src="https://img.shields.io/badge/licence-GPL--3.0-7c5cff?style=for-the-badge"></a>
  <a href="SynergyManager-Src"><img alt="Source code" src="https://img.shields.io/badge/source-open%20source-57e3a4?style=for-the-badge"></a>
  <img alt="Windows 11 Pro x64" src="https://img.shields.io/badge/Windows-11%20Pro%20x64-5ee7ff?style=for-the-badge">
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

SynergyOS is a playbook, not a Windows distribution. After Windows 11 Pro is installed, it removes the noise, turns off unnecessary background work and applies a considered set of privacy and performance changes. Your apps, games, updates and recovery keep working.

**Synergy Manager** is the native front door. It builds a Windows 11 ISO or USB with your choices saved, or applies the playbook to the PC you are using. On every launch it checks GitHub for a newer `SynergyManager.exe`, downloads it, replaces the running app and reopens the new build automatically. It also downloads the latest package, checks your PC, watches Windows Security live and handles the final restart.

## Download

| File | What it is |
| --- | --- |
| [**SynergyManager.exe**](https://github.com/arnislive/SynergyOS/releases/latest) | Portable Windows x64 manager. No installer, no drivers, no background service. |
| [**SynergyOS-1.0.1.synergypkg**](https://github.com/arnislive/SynergyOS/releases/latest) | The encrypted 1.0.1 playbook package used by Synergy Manager. |

The manager downloads the latest package from this repository. You can still use **Open package file** to import a saved `.synergypkg` offline. If GitHub is unavailable, it falls back to the SynergyOS website's release proxy and the published `release.json`.

## Supported Windows

**Windows 11 Pro (including Pro N), x64**, on the builds listed in Synergy Manager.

Windows 10, Home, Pro Education, Education, Enterprise, Pro for Workstations, LTSC, Server, ARM64 and preview builds are **not supported**. The app, the ISO builder and the package front door refuse them with a clear explanation.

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

1. Download **SynergyManager.exe** from the [latest release](https://github.com/arnislive/SynergyOS/releases/latest).
2. Choose **Create an ISO or USB** for a clean install, or **Install on this PC** to apply the playbook to the current Windows.
3. Review the PC checks and your choices. The recommended answers are preselected.
4. Turn off the four Windows Security protection switches when asked. Synergy Manager watches them live and moves on only when they are off.
5. Restart when the install finishes. The completion screen appears after the restart.

An internet connection is required for Windows and Microsoft Store updates. Keep a backup of important files.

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
