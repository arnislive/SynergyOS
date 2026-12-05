<h1 align="center">SynergyOS</h1>
<p align="center">
  <a href="https://github.com/arnislive/SynergyOS/blob/main/LICENSE"><img alt="Licence" src="https://img.shields.io/github/license/arnislive/SynergyOS?style=for-the-badge&logo=github&color=1A91FF" /></a>
  <a href="https://github.com/arnislive/SynergyOS/graphs/contributors"><img alt="Contributors" src="https://img.shields.io/github/contributors/arnislive/SynergyOS?style=for-the-badge&color=1A91FF" /></a>
  <a href="https://github.com/arnislive/SynergyOS/releases/latest"><img alt="Release" src="https://img.shields.io/github/release/arnislive/SynergyOS?style=for-the-badge&color=1A91FF" /></a>
  <a href="https://synergyos.arnislive.com/support"><img alt="Code of Conduct" src="https://img.shields.io/badge/Contributor%20Covenant-2.1-4baaaa.svg?style=for-the-badge&color=1A91FF" /></a>
</p>
<p align="center">The open-source SynergyOS playbook and Synergy Manager for a cleaner, faster Windows 11.</p>

<p align="center">
  <a href="https://synergyos.arnislive.com">🌐 Website</a>
  •
  <a href="https://synergyos.arnislive.com/docs/">📚 Documentation</a>
  •
  <a href="https://synergyos.arnislive.com/community">☎️ Community</a>
  •
  <a href="https://github.com/arnislive/SynergyOS/discussions">💬 Discussions</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/synergy-manager-get-ready-dark.png">
    <img src="docs/images/synergy-manager-get-ready-light.png" alt="Synergy Manager's Get ready step, with the PC checks passed, the Synergy package ready and Windows up to date" width="720">
  </picture>
</p>

## Install SynergyOS

1. Download `SynergyManager.exe` from the [latest release](https://github.com/arnislive/SynergyOS/releases/latest).
2. For a first install, choose **Create a SynergyOS ISO**. Synergy Manager downloads Windows 11 from Microsoft, or uses an original Windows 11 ISO you already have.
3. Back up your files and reinstall Windows using the media you created. After sign-in, Synergy Manager updates Windows, asks a few questions and installs SynergyOS.

SynergyOS needs a supported edition and release of Windows 11.
Check the [requirements](https://synergyos.arnislive.com/docs/install/requirements/) and the [supported Windows releases](docs/windows-release-policy.md#supported-releases) before you start.
Follow the [ISO and USB guide](https://synergyos.arnislive.com/docs/install/iso/) for each step. If you already have fresh Windows, follow [Install with Synergy Manager](https://synergyos.arnislive.com/docs/install/manager/).

## What SynergyOS changes

SynergyOS changes Windows settings in four areas.

| Area | What SynergyOS does | Read more |
| --- | --- | --- |
| Privacy | Turns off selected Windows telemetry and sets policies that reduce data collection. | [Privacy tweaks](docs/catalog/tweaks.md#privacy) |
| Performance | Reduces background activity and adjusts services and power settings. | [Power-saving policy](docs/power-saving-policy.md), [service startup policy](docs/services-startup-policy.md) |
| Security | Lets you choose how Microsoft Defender and SmartScreen, Windows Update, CPU mitigations and core isolation are set. | [Security choices and their consequences](https://synergyos.arnislive.com/docs/synergy-configuration/security/) |
| Usability | Changes interface defaults, and removes Windows ads and selected apps. | [Synergy settings](https://synergyos.arnislive.com/docs/synergy-configuration/settings/), [what was removed from Windows](https://synergyos.arnislive.com/docs/faq/installation/#what-was-removed-from-windows) |

Privacy settings in your browser and other apps stay as you set them.
Performance results depend on your hardware and workload.

After installing, the SynergyDesktop folder has controls for changing individual choices, including putting some settings back to the Windows defaults.
Controls that restore removed features may need an internet connection.

## Check what Synergy does

You can inspect Synergy before you install it and check its changes afterwards.

- The Synergy package (`.synergypkg`) is a password-protected ZIP file that you can open with the password `synergyos`.
  Most of it is PowerShell and data, and the [package format](docs/package-format.md) describes its layout.
- The [binary inventory](package/Executables/SynergyModules/README.md) lists every executable in the Synergy package, with its source and licence.
- After installing, `SynergyDesktop\9. Troubleshooting\Check Synergy Health.cmd` reports what Synergy installed and what has changed since, without changing anything.
- The [toggle catalog](docs/catalog/toggles.md) and [install tweak catalog](docs/catalog/tweaks.md) list every SynergyDesktop toggle and install tweak.
- [Synergy Manager's source code](app/) is in this repository.
- Synergy Optimizer isn't bundled in the package.
  If you choose to install it, SynergyOS downloads the latest official setup from <https://optimizer.arnislive.com> at install time.

## Get help

- Read the [Synergy documentation](https://synergyos.arnislive.com/docs/) and the [FAQ](https://synergyos.arnislive.com/docs/faq/).
- Ask questions on [Discord](https://synergyos.arnislive.com/community) or in [GitHub Discussions](https://github.com/arnislive/SynergyOS/discussions).
- Report a bug or request a feature with the [issue forms](https://github.com/arnislive/SynergyOS/issues/new/choose).
- To send a report privately from Synergy Manager, open **Settings** and choose **Send a report**.
- Report a security vulnerability as the [security policy](.github/SECURITY.md) describes.

## Contribute

Start with the [contributing guide](.github/CONTRIBUTING.md), which covers the build and test quick start, commit messages and pull requests.
The [developer documentation](docs/README.md) explains how Synergy works, and the [Synergy Manager guide](app/README.md) covers the app.
[The front door](docs/front-door.md) describes the install script that Synergy Manager runs, and how to run it when testing.
All documentation follows the [writing style guide](docs/style.md).

## Licence

The Synergy package and Synergy Manager are free software under the [GNU General Public License v3.0](LICENSE).
Synergy Manager's [third-party notices](app/licenses/README.md) list the licences of the code it includes.

Synergy doesn't include Windows and doesn't change Windows activation.
You need your own copy of Windows and a Windows licence.

## Brand kit

Use the [Synergy brand kit](https://synergyos.arnislive.com/docs/branding/) to create your own wallpapers and artwork.
Share what you make in [Community Artwork](https://github.com/arnislive/SynergyOS/discussions/categories/community-artwork) on GitHub Discussions.

## Contributors

<a href="https://github.com/arnislive/SynergyOS/graphs/contributors"><img src="https://contrib.rocks/image?repo=arnislive/SynergyOS&columns=18" alt="Avatars of all contributors"></a>
