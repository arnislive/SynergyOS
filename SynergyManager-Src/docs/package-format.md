# Synergy package format

This page defines the Synergy package: the file Synergy Manager downloads, checks and installs.
It's for contributors who build packages or change how Synergy Manager or the installer reads them.

## The package file

A Synergy package is a ZIP archive with the extension `.synergypkg`.
Releases publish it as `SynergyOS-<version>.synergypkg`, and [`Build-SynergyPackage.ps1`](../Build-SynergyPackage.ps1) builds it from the [`package/`](../package/) folder.

Every entry is encrypted with AES-256 under the password `synergyos`.
The password is public on purpose.
The encryption protects nothing: it stops antivirus engines from scanning, and possibly quarantining, Synergy's scripts before Synergy Manager stages them, because some of those scripts remove Microsoft Defender.
Anyone can open the archive with the password to read what it contains.

The archive holds every file under `package/` except build output:

| Path | Contents |
| --- | --- |
| `synergy.json` | The manifest, described below. |
| `Executables/SynergyModules/` | The Windows PowerShell scripts, modules, data and binaries that Synergy installs to `%windir%\SynergyModules`. |
| `Executables/SynergyDesktop/` | The SynergyDesktop folder that Synergy installs to `%windir%\SynergyDesktop`. |
| `Executables/Themes/` | The Synergy themes that Synergy installs to `%windir%\Resources\Themes`. |
| `Images/` | Artwork for options, such as browser logos. |

Synergy Manager checks a downloaded package against the SHA-256 digest GitHub publishes for the release file.
It unpacks a package into a folder named after its version and digest, which it never writes to again, and runs [the front door](front-door.md) from there.

## The manifest

`synergy.json` describes the package to Synergy Manager and the installer.
It's UTF-8 JSON without a byte order mark.

| Field | Type | Meaning |
| --- | --- | --- |
| `schemaVersion` | number | The manifest's format. This page describes version `1`. |
| `version` | string | The SynergyOS version, as `major.minor.patch` with an optional `-suffix` of letters, digits, dots and dashes. |
| `minimumManagerVersion` | string | The lowest Synergy Manager version that can install the package, as `major.minor.patch`. |
| `name` | string | The product name, `SynergyOS`. |
| `website` | string | The project website, as an `https://` URL. |
| `supportedBuilds` | array | The Windows 11 releases the package installs on, each `{ "build": <number>, "release": "<name>" }`. Only `build` is checked; `release` names it for readers. |
| `updatableFrom` | array of strings | The Synergy versions this package can update in place. |
| `requirements` | array of strings | The checks the front door runs before it installs, from the table below. |
| `estimatedMinutes` | number | How long an install usually takes, which Synergy Manager shows. |
| `choices` | array | The questions an install asks, in the order Synergy Manager asks them. |

### Synergy Manager version

Every manifest must set `minimumManagerVersion`.
Synergy Manager refuses a package whose `minimumManagerVersion` is newer than its own version, or whose `schemaVersion` is newer than the format it reads.
It then offers to download the latest Synergy Manager.
The front door checks only that the field is `major.minor.patch`, because Synergy Manager makes the comparison.

Raise `minimumManagerVersion` only when the package relies on something that only a newer Synergy Manager provides.
Raising it for any other reason turns away users whose Synergy Manager could install the package.

Synergy Manager also shows a notice when a newer Synergy Manager is released, so users can update it before a package requires it.

### Requirements

| Id | Blocks the install when |
| --- | --- |
| `windows-security-off` | A Windows Security protection switch is on, or can't be read and the install wasn't told the user checked it. |
| `no-third-party-antivirus` | Another antivirus app is registered with Windows Security. |
| `plugged-in` | The PC is running on battery. |

The front door always checks the Windows build, edition, account and pending restarts, whatever the manifest lists.
A requirement id it doesn't recognise stops the install.

### Choices

| Field | Required | Meaning |
| --- | --- | --- |
| `id` | Yes | A stable name for the question, such as `defender`. |
| `kind` | Yes | `single` takes exactly one option; `multiple` takes any number, including none. |
| `default` | For `single` | The option chosen until the user picks another. |
| `dependsOn` | No | An option id. The choice is asked, and its options accepted, only when that option is chosen. |
| `description` | No | English text that explains the question. |
| `learnMore` | No | An `https://` link to documentation about the question. |
| `options` | Yes | Each option as `{ "id": "<option>", "label": "<English text>" }`, with an optional `"image": "<stem>"` and, in a `multiple` choice, an optional `"default": true`. |

An option's `image` names a PNG in `Images/` without its extension, using letters, digits, `-` and `_` only.

An option with `"default": true` starts ticked on a new install.
Only options of a `multiple` choice take it; a `single` choice names its default with the choice's `default` field.
Updates and reinstalls start from the choices the PC shows instead, so a default never changes a choice the PC already has.
Synergy Manager 0.6.1 and earlier ignore the field and start these options unticked.

Synergy Manager shows its own translated label and description for every option and choice it knows by id.
It falls back to the manifest's English text only for ids it doesn't know, such as options a newer package adds.

Option ids are recorded in Synergy's install records, its toggle records and Synergy Manager's saved choices, so an id keeps its meaning forever.
If an option comes to mean something different, give it a new id.

The front door accepts a set of options only when:

- every option is declared in the manifest;
- every `single` choice that's asked has exactly one option chosen;
- no option belongs to a choice that isn't asked, because its `dependsOn` option isn't chosen.

## The version recorded in Windows

During an install, Synergy writes `Synergy v<version>` to Windows' registered organisation and to the OEM model name, which `winver` and Settings show.
Releases before Synergy 0.6 wrote `Synergy Playbook v<version>` instead, so code that reads the installed version accepts both forms.
The [machine state document](install-state.md#the-machine-state-document) remains the main record of what's installed.

Releases before Synergy 0.4.1 wrote `SynergyOS v<version>` to the OEM model name only.
Synergy Manager reads that form only where Synergy's files remain without any other record, to name a release no package updates.
The front door and updates don't accept it.

## Compatibility

Synergy Manager installs Synergy 0.6.0 and later.
Earlier releases came as Playbook packages, which Synergy Manager doesn't open; it updates those installs with the current package instead, as [Updating Synergy](upgrading.md) describes.
