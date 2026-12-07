# Tester builds

This page explains how release candidates of Synergy Manager are built and checked.
It's for maintainers who build candidates and testers who verify them.

A tester build is `SynergyManager.exe` compiled with the `embedded-package` feature.
It carries exactly one Synergy package inside the executable and installs nothing else, so every tester of a candidate runs the same bytes, and no candidate can turn into a different package.
The feature fixes [what the build disables](#what-the-build-disables) at compile time; everything else is the same code as the stable build released once the candidate is accepted.

Each candidate has an RC id (release-candidate id) of the form `<version>-rc.<n>`, which testers see in the app and in file names.

## How it's produced

On Linux, with the toolchain from the [Linux desktop cross-build](../../docs/building.md#linux-desktop-cross-build), run this from any folder:

```sh
tools/release/build-rc.sh --rc <n> [--allow-dirty]
```

`build-rc.sh` stops before building anything if the `[package]` version in `app/Cargo.toml` differs from the version in `package/synergy.json`.
Otherwise it:

1. Builds the production Synergy package, `SynergyOS-<version>-rc.<n>.synergypkg`, with `tools/build/Build-Package.ps1` and every eligibility check intact.
   `<version>` comes from `package/synergy.json`.
   - With no uncommitted changes, it builds from an export of the commit's `package/`, so untracked and ignored files in the checkout stay out, and `tools/build/Test-Package.ps1` verifies the package against that export.
   - With `--allow-dirty` and uncommitted changes, both use the working tree.
   - Synergy Optimizer is never bundled: every candidate downloads the latest official setup from <https://optimizer.arnislive.com> at install time.
2. Confirms that the third-party notices are current with `tools/Export-DependencyNotices.ps1 -Check`, then compiles the app with a static C runtime: `cargo xwin build --release --locked --target x86_64-pc-windows-msvc --features embedded-package`.
3. Puts these files in `SynergyManager-<rc id>-windows-x64.zip`:
   - the executable;
   - the same Synergy package as a separate file, byte for byte, which testers don't need to install;
   - `LICENSE.txt`, `THIRD-PARTY-NOTICES.txt` and `GPUI-LICENSE-APACHE.txt`;
   - `README-RC.txt`, which is `tools/release/README-RC.txt` with the RC id and the commit filled in.
4. Lists the ZIP, the package and the executable in `SHA256SUMS.txt`, in the release workflow's format.
5. Moves the finished working folder to `artifacts/rc/<version>-rc.<n>/` in one step, so a failed run leaves an earlier candidate untouched.

The script refuses uncommitted changes unless you pass `--allow-dirty`.
With it, the recorded commit (in **About**, diagnostics and `README-RC.txt`) ends in `-dirty`, and the candidate isn't publishable.
Nothing is tagged or uploaded: the maintainer posts the ZIP and the checksum lines by hand.

On Windows, `tools/Build-Release.ps1 -RcId <id> -EmbedPackage <path>` builds the same executable, without the ZIP, for local checks ([development](development.md#tester-builds)).

### Environment variables

With the feature on, `build.rs` fails if either variable is missing or invalid, so a tester build is never produced by accident.

| Variable | Meaning |
| --- | --- |
| `SYNERGY_EMBED_PACKAGE` | The path of a readable Synergy package (`.synergypkg`) to embed. |
| `SYNERGY_RC_ID` | The RC id, such as `<version>-rc.<n>`: the version in `app/Cargo.toml`, then `-rc.` and a number from 1 to 65535 with no leading zero, in letters, digits, dots and dashes only. |

`build.rs` also records the tree's short Git commit as `SYNERGY_SOURCE_COMMIT`, ending in `-dirty` when there are changes, or `unknown` without Git.
`build-rc.sh` sets `XWIN_CACHE_DIR`, `XWIN_ACCEPT_LICENSE`, `XWIN_SDK_VERSION` and `XWIN_CRT_VERSION` for cargo-xwin ([building Synergy](../../docs/building.md)).

## What the build disables

Compared with the stable build, a tester build:

- never asks GitHub for releases or downloads a package (`Environment.check_updates` is false), so it never says that a newer Synergy Manager is available;
- has no package file picker, and ignores `--package` and package path arguments;
- installs only its bundled package, which it writes once to the app's Downloads folder as `Synergy-<rc id>.synergypkg` and unpacks through the normal package cache, keyed by the package's digest;
- doesn't resume a draft or recovered session that names another package;
- creates ISOs and USB drives from the bundled package only;
- doesn't consult Microsoft's Windows release page for an ISO.

A tester build counts as its base version when a package asks for a minimum Synergy Manager version (`minimumManagerVersion`), so a candidate for `<version>` opens every package that Synergy Manager `<version>` opens.

For this PC, a tester build checks a revision that its bundled release catalog doesn't list on Microsoft's page, as the front door does (`src/services/windows_release.rs`).
Get ready then refuses a Release Preview build that the front door would refuse, instead of passing it.
An ISO carries no branch name, so an unlisted image revision passes only if it's newer than every catalogued revision of its build.

## Where the RC id appears

| Place | Detail |
| --- | --- |
| Under the title bar | On every page. |
| **Settings** > **About** | With the source commit and the bundled package's SHA-256. |
| Version resource | As text in `FileVersion` and `ProductVersion`; the numeric `FILEVERSION` and `PRODUCTVERSION` use the candidate number as their fourth part, so candidates differ in Explorer's **Details** tab. |
| Diagnostic exports | As `rcId` in the manifest. |
| Files | In the Downloads file name, the ZIP name and `README-RC.txt`. |

For example, `<major>.<minor>.<patch>-rc.<n>` becomes the numeric version `<major>.<minor>.<patch>.<n>`.

## Verification

During the build, these checks run automatically:

- `Test-Package.ps1` passes for the package before it's embedded;
- `Export-DependencyNotices.ps1 -Check` passes;
- `cargo build --locked` succeeds with the feature;
- `SHA256SUMS.txt` is produced from the files testers receive.

CI (`.github/workflows/app.yml`) also runs the tests and Clippy with the feature against a LocalTest package, on every change under `app/` or to the `package/` files compiled into the app ([development](development.md#ci)).

After the build, check by hand that:

- `7z l SynergyManager.exe`, or Explorer's **Properties** > **Details**, shows the icon, `SynergyOS` as the company and the RC id in the version fields;
- the checksum lines match what was posted.

### Checks for each candidate

Run these by hand for each candidate, on a disposable installation of a [supported Windows release](../../docs/windows-release-policy.md#supported-releases).

- **Launch.** Without a Visual C++ runtime installed, the app opens, shows the RC id under the title bar and in **About**, and offers no download or file picker.
- **Install.** Complete all four steps, including the UAC relaunch, the protection switches, the restart countdown and the completion window after the restart.
- **Servicing.** Run **Get ready** with pending Windows and Store updates, and check that updating finishes, including a restart that preparation asks for and the app's resumption after sign-in.
- **Completion entry.** After an install, choose **Restart later**, then sign out and in.
  No window opens, `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\SynergyInstallCompletion` remains, and Home, opened by hand, shows "Your PC needs to restart" with **Restart now**.
  After a restart, the completion window opens, and the value is gone about 20 seconds after sign-in.
- **Recovery.** Reopening the app while the installer runs picks the session up.
  Declining the UAC prompt that begins the flow abandons it, and declining a relaunch from inside the flow keeps the flow and its draft.
- **ISO.** Create an ISO from the bundled package in each of the three modes, and check the before-desktop handoff ([Creating a Synergy ISO](iso-creation.md)).
- **Diagnostics.** **Export diagnostics** in **Settings** > **Help** and `SynergyManager.exe --export-diagnostics` both produce a ZIP under `%LOCALAPPDATA%\SynergyOS\App\Diagnostics` with the right `rcId`.
  **Send a report** collects its diagnostics as the page opens, without a separate step.
- **Reports.** The report service and website run the privacy notice version the candidate sends (`PRIVACY_VERSION` in `src/services/reports.rs`).
  The service refuses any other version, so the app, the service and the website deploy together.
  The app's privacy text and the website's say the same, the use of AI services included.

The [release verification matrix](../../docs/release-verification-matrix.md) lists the evidence the final release needs.
