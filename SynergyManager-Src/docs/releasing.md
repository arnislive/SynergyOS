# Releasing Synergy

This guide takes a maintainer from a version bump to a published Synergy release.
It assumes you can build on Windows as [Building the Synergy package](building.md) describes, and that you can push tags to the repository.

A release is a GitHub release with three files: `SynergyManager.exe`, `SynergyOS-<version>.synergypkg` and `SHA256SUMS.txt`.
The [package format](package-format.md) describes the `.synergypkg` file.
Synergy Manager offers the newest published release to every user, so publishing is the last step, after the evidence is in.

## Steps

1. **Bump the version.**
   On a branch, run the version script with all three numbers:

   ```powershell
   pwsh tools/build/Set-SynergyVersion.ps1 -Version <version>
   ```

   It sets `version` in `package/synergy.json`, adds the previous version to `updatableFrom`, and sets the same version in `app/Cargo.toml` and `app/Cargo.lock`.
   If `synergy.json` already has the version, the script only brings the other files in line with it.
   Tester builds and the release workflow both stop when Synergy Manager's version and `synergy.json` disagree.
   Review `supportedBuilds` and `updatableFrom` in the diff, and check `minimumManagerVersion`, which the script leaves as it is.
   Raise it by hand only when the package relies on something that only this release's Synergy Manager provides, as the [package format](package-format.md#synergy-manager-version) explains.
   If the [release catalog](windows-release-policy.md#updating-the-catalog) is behind Microsoft's page, refresh it in the same branch.
   Open the release pull request with these changes; it's where you record the evidence.

2. **Refresh the README screenshots.**
   If the **Get ready** page has changed since the last release, capture it again on the release branch.
   The script builds nothing, so build the debug Synergy Manager first:

   ```powershell
   cd app
   cargo build --locked
   pwsh -NoProfile -File tools/Update-ReadmeScreenshots.ps1
   ```

   The script opens the debug build on the **Get ready** page in each theme and writes `docs/images/synergy-manager-get-ready-light.png` and `docs/images/synergy-manager-get-ready-dark.png`, which the READMEs show.
   Add both images to the release pull request.

3. **Build the release files.**
   Build the Synergy package with every eligibility gate, then the stable Synergy Manager:

   ```powershell
   pwsh -NoProfile -File tools/build/Build-Package.ps1 -FileName 'SynergyOS-<version>' -NoExplorer
   pwsh -NoProfile -File app/tools/Build-Release.ps1
   ```

   The package goes to `package/` and Synergy Manager to `app/target/x86_64-pc-windows-msvc/release/SynergyManager.exe`.
   Don't use `-LocalTest` or `-Removals` for a release: both strip the checks that refuse unsupported PCs.
   To give testers a candidate, build a [tester build](building.md#tester-builds) from the same commit instead.

4. **Verify the package.**
   `Test-Package.ps1` checks the archive against the source tree and exits 1 if any check fails:

   ```powershell
   pwsh -NoProfile -File tools/build/Test-Package.ps1 -Path 'package/SynergyOS-<version>.synergypkg'
   ```

   [Verifying a build](building.md#verifying-a-build) lists what it checks.

5. **Run the checks.**
   Every check in the [testing guide](testing.md) must pass on the release commit: PSScriptAnalyzer, the Windows PowerShell 5.1 parse gate, both Pester suites, the generators with `-Validate`, and the Synergy Manager tests, formatting and Clippy.
   CI runs them on every push, so a green run on the commit you'll tag covers this step.

6. **Run the VM and device checks.**
   Work through the [release verification matrix](release-verification-matrix.md) and the [release checks](testing.md#release-checks) for the areas the release changed.
   Use the files from steps 3 and 4, or a tester build of the same commit, and start each run from a clean checkpoint.

7. **Record the evidence.**
   Add the results to the release pull request with the hashes of the files you tested, as the [matrix](release-verification-matrix.md#where-the-evidence-goes) describes.
   Before merging, check the proposed contents as [publication contents](publication.md#before-a-release) describes.
   A maintainer listed in `.github/CODEOWNERS` approves and merges the pull request.

8. **Tag the release.**
   Tag the merged commit with `v` and the version, and push the tag:

   ```powershell
   git tag v<version>
   git push origin v<version>
   ```

   The tag starts `.github/workflows/release.yml`.
   It stops unless the tag is `v<major>.<minor>.<patch>` and matches `version` in `package/synergy.json`, and unless `SynergyManager.exe` reports the same version.
   It builds the stable Synergy Manager and the Synergy package, verifies the package with `Test-Package.ps1`, and writes `SHA256SUMS.txt`.
   It then attests the package and `SynergyManager.exe` and creates a draft release through the `release` environment, which must set the variable `SYNERGY_RELEASE_ENABLED` to `true`.

9. **Publish.**
   Download the draft's files and check each one against `SHA256SUMS.txt` and its attestation:

   ```powershell
   gh attestation verify SynergyManager.exe --repo arnislive/SynergyOS
   ```

   The release workflow builds the files again from the tag, so they aren't byte for byte the files your VM runs used.
   Repeat the fresh install from the matrix with the draft's `SynergyManager.exe`, using **Open package file** on the **Get ready** page to open the draft's `.synergypkg`.
   Add the hashes to the release pull request.
   Write the release notes, then publish the draft.

> [!WARNING]
> Publishing makes the release GitHub's latest release, and Synergy Manager offers it to every user straight away.
> Don't publish a draft whose evidence is incomplete.

## Related pages

- [Building the Synergy package](building.md) covers build options, tester builds and the Linux cross-build.
- [Testing](testing.md) covers each automated check and the lab VM run.
- [Publication contents](publication.md) covers what belongs in Git and the review before a release.
- [Release verification matrix](release-verification-matrix.md) lists the evidence each release needs.
