//! Automatic Synergy Manager updates: check the latest GitHub release, download
//! the manager asset, replace the running executable after it exits, and start
//! the new build again.
//!
//! The replacement runs in a detached Windows PowerShell helper. The helper
//! waits for this process, keeps a backup, verifies the downloaded SHA-256,
//! replaces the executable, and relaunches it. A user-writable install (for
//! example Downloads) needs no elevation; an install under Program Files asks
//! for administrator permission through UAC.

use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, bail};

use crate::services::manager_version::ManagerVersion;
use crate::services::releases::{self, Asset, Release};
use crate::services::settings;
use crate::services::system;

/// The manager asset published on every release.
pub const ASSET_NAME: &str = "SynergyManager.exe";

/// The lock keeps two windows from replacing the same executable at once.
const LOCK_STALE: Duration = Duration::from_secs(15 * 60);

/// After a failed replacement, leave the old build running instead of retrying
/// on every reopen, which would otherwise become a crash/reopen loop.
const FAILED_UPDATE_COOLDOWN: Duration = Duration::from_secs(30 * 60);
const FAILED_UPDATE_MARKER: &str = "update.failed";

const APPLY_SCRIPT: &str = r#"param(
    [Parameter(Mandatory = $true)][int]$ProcessId,
    [Parameter(Mandatory = $true)][string]$Target,
    [Parameter(Mandatory = $true)][string]$Source,
    [Parameter(Mandatory = $true)][string]$ExpectedSha256,
    [Parameter(Mandatory = $true)][string]$Log,
    [Parameter(Mandatory = $true)][string]$Lock,
    [Parameter(Mandatory = $true)][string]$FailureMarker
)

$ErrorActionPreference = 'Stop'

function Write-UpdateLog([string]$Message) {
    try {
        $folder = [IO.Path]::GetDirectoryName($Log)
        if (-not [IO.Directory]::Exists($folder)) {
            [void][IO.Directory]::CreateDirectory($folder)
        }
        Add-Content -LiteralPath $Log -Value ((Get-Date).ToString('o') + ' ' + $Message) -Encoding UTF8
    }
    catch {
        # Logging must never stop the update.
    }
}

function Invoke-WithRetry([scriptblock]$Action, [string]$Description) {
    # A just-exited image, antivirus and the shell can hold the executable or
    # the update file for a moment. Retrying turns those transient locks into
    # a successful update instead of restarting the old build in a loop.
    for ($attempt = 1; $attempt -le 20; $attempt++) {
        try {
            & $Action
            return
        }
        catch {
            if ($attempt -eq 20) {
                throw "$Description failed after 20 attempts: $($_.Exception.Message)"
            }
            Start-Sleep -Milliseconds 500
        }
    }
}

function Start-SynergyManager {
    # When the helper is elevated, Explorer starts the app in the signed-in
    # user's context, so the normal app data follows the user, not the
    # administrator token used for the file replacement.
    $windows = if ($env:SystemRoot) { $env:SystemRoot } else { [Environment]::GetFolderPath('Windows') }
    $explorer = [IO.Path]::Combine($windows, 'explorer.exe')
    if ([IO.File]::Exists($explorer)) {
        try {
            Start-Process -FilePath $explorer -ArgumentList ('"' + $Target + '"') -ErrorAction Stop | Out-Null
            return
        }
        catch {
            Write-UpdateLog ("Explorer could not start the app: " + $_.Exception.Message)
        }
    }
    Start-Process -FilePath $Target -WorkingDirectory ([IO.Path]::GetDirectoryName($Target)) -ErrorAction Stop | Out-Null
}

$backup = $null
$moved = $false
try {
    Write-UpdateLog "Waiting for Synergy Manager process $ProcessId to exit."
    $deadline = (Get-Date).AddMinutes(2)
    while ($true) {
        if ($null -eq (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)) {
            break
        }
        if ((Get-Date) -gt $deadline) {
            throw "Timed out waiting for the previous Synergy Manager process to exit."
        }
        Start-Sleep -Milliseconds 300
    }
    Start-Sleep -Milliseconds 600

    $targetDirectory = [IO.Path]::GetDirectoryName($Target)
    if (-not [IO.Directory]::Exists($targetDirectory)) {
        throw "The Synergy Manager folder is missing at '$targetDirectory'."
    }

    $backup = [IO.Path]::Combine($targetDirectory, 'SynergyManager.exe.old-' + [Guid]::NewGuid().ToString('N'))
    if ([IO.File]::Exists($Target)) {
        Invoke-WithRetry { Move-Item -LiteralPath $Target -Destination $backup -Force -ErrorAction Stop } 'Moving the previous Synergy Manager aside'
        $moved = $true
    }

    Invoke-WithRetry { Copy-Item -LiteralPath $Source -Destination $Target -Force -ErrorAction Stop } 'Copying the downloaded Synergy Manager'
    $actual = (Get-FileHash -LiteralPath $Target -Algorithm SHA256 -ErrorAction Stop).Hash
    if (-not [string]::Equals($actual, $ExpectedSha256, [StringComparison]::OrdinalIgnoreCase)) {
        throw "The installed Synergy Manager does not match the downloaded file."
    }

    Start-SynergyManager
    Write-UpdateLog "Installed and relaunched Synergy Manager from '$Target'."
    if ($moved -and [IO.File]::Exists($backup)) {
        Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $Source -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $FailureMarker -Force -ErrorAction SilentlyContinue
    exit 0
}
catch {
    Write-UpdateLog ("Update failed: " + $_.Exception.Message)
    if ($moved -and $backup -and [IO.File]::Exists($backup)) {
        Invoke-WithRetry {
            if ([IO.File]::Exists($Target)) {
                Remove-Item -LiteralPath $Target -Force -ErrorAction SilentlyContinue
            }
            Move-Item -LiteralPath $backup -Destination $Target -Force -ErrorAction SilentlyContinue
        } 'Restoring the previous Synergy Manager'
    }
    if ([IO.File]::Exists($Target)) {
        try {
            Start-SynergyManager
        }
        catch {
            Write-UpdateLog ("Could not restart the previous Synergy Manager: " + $_.Exception.Message)
        }
    }
    # The marker stays so the restarted old build waits before trying again.
    exit 1
}
finally {
    Remove-Item -LiteralPath $Lock -Force -ErrorAction SilentlyContinue
}
"#;

#[derive(Clone, Debug)]
pub struct Prepared {
    pub version: String,
    pub executable: PathBuf,
    pub sha256: String,
}

/// The manager asset in a release. Package assets use a different name, so
/// this never confuses the two.
pub fn manager_asset(release: &Release) -> Option<&Asset> {
    release.assets.iter().find(|asset| asset.name.eq_ignore_ascii_case(ASSET_NAME))
}

/// `std::fs::canonicalize` returns extended-length paths such as
/// `\\?\C:\...`. Windows PowerShell's `Join-Path` refuses those with a
/// "drive is null" error, so the helper gets the ordinary path instead.
fn plain_path(path: &Path) -> PathBuf {
    let text = path.as_os_str().to_string_lossy();
    if let Some(rest) = text.strip_prefix(r"\\?\UNC\") {
        PathBuf::from(format!(r"\\{rest}"))
    } else if let Some(rest) = text.strip_prefix(r"\\?\") {
        PathBuf::from(rest)
    } else {
        path.to_path_buf()
    }
}

fn failure_marker_path() -> PathBuf {
    settings::AppPaths::from_process().updates().join(FAILED_UPDATE_MARKER)
}

fn failure_is_recent(path: &Path) -> bool {
    let Ok(metadata) = std::fs::metadata(path) else { return false };
    // A marker from an update this build already completed by hand must not
    // suppress the next check.
    if std::fs::read_to_string(path).is_ok_and(|text| text.trim() == env!("CARGO_PKG_VERSION")) {
        let _ = std::fs::remove_file(path);
        return false;
    }
    let recent = metadata
        .modified()
        .ok()
        .and_then(|modified| SystemTime::now().duration_since(modified).ok())
        .is_some_and(|age| age < FAILED_UPDATE_COOLDOWN);
    if !recent {
        let _ = std::fs::remove_file(path);
    }
    recent
}

/// Whether a failed replacement is recent enough that reopening the app
/// should not retry it immediately and fall back into a crash/reopen loop.
pub fn update_blocked_by_recent_failure() -> bool {
    failure_is_recent(&failure_marker_path())
}

pub fn clear_update_failure() {
    let _ = std::fs::remove_file(failure_marker_path());
}

/// Checks for a newer manager and downloads the published executable.
///
/// The result is `None` when this build is already the latest one, or when
/// the latest asset is byte-for-byte the running executable.
pub fn prepare_latest(current_exe: &Path) -> Result<Option<Prepared>> {
    let release = releases::fetch_latest().context("check the latest Synergy Manager release")?;
    let current = ManagerVersion::current();
    if !current.older_than(release.version()) {
        return Ok(None);
    }

    let asset = manager_asset(&release)
        .with_context(|| format!("the latest release {} has no {ASSET_NAME} asset", release.version()))?;
    if !asset.browser_download_url.starts_with("https://") {
        bail!("the latest Synergy Manager asset is not an HTTPS download");
    }

    let directory = settings::AppPaths::from_process().updates().join(release.version());
    std::fs::create_dir_all(&directory)
        .with_context(|| format!("create the update folder {}", directory.display()))?;

    let downloaded = match releases::cached_in(&directory, asset) {
        Some(path) => path,
        None => releases::download_into(&directory, asset, || false, |_, _| {})
            .with_context(|| format!("download {}", asset.name))?,
    };
    let sha256 = releases::sha256_file(&downloaded)?;
    if let Some(expected) = asset.sha256() {
        anyhow::ensure!(
            sha256.eq_ignore_ascii_case(expected),
            "the downloaded Synergy Manager does not match the digest GitHub published"
        );
    }

    if let Ok(current_sha256) = releases::sha256_file(current_exe)
        && current_sha256.eq_ignore_ascii_case(&sha256)
    {
        return Ok(None);
    }

    Ok(Some(Prepared { version: release.version().to_owned(), executable: downloaded, sha256 }))
}

/// Starts the detached helper that waits for this process, replaces the
/// executable, and relaunches it. Returns once the helper is running; the
/// caller can then quit.
pub fn launch(prepared: &Prepared, current_exe: &Path) -> Result<()> {
    let current_exe =
        plain_path(&std::fs::canonicalize(current_exe).unwrap_or_else(|_| current_exe.to_path_buf()));
    let target_directory =
        current_exe.parent().context("the running Synergy Manager has no parent folder")?;
    let updates = settings::AppPaths::from_process().updates();
    std::fs::create_dir_all(&updates)
        .with_context(|| format!("create the update folder {}", updates.display()))?;

    let lock = updates.join("update.lock");
    acquire_lock(&lock)?;

    let script = updates.join(format!("apply-{}.ps1", prepared.version));
    std::fs::write(&script, APPLY_SCRIPT)
        .with_context(|| format!("write the update helper {}", script.display()))?;
    let log = updates.join("update.log");
    let failure_marker = updates.join(FAILED_UPDATE_MARKER);

    let powershell =
        system::windows_dir().join("System32").join("WindowsPowerShell").join("v1.0").join("powershell.exe");
    if !powershell.is_file() {
        let _ = std::fs::remove_file(&lock);
        bail!("Windows PowerShell is missing at {}", powershell.display());
    }
    if let Err(error) = std::fs::write(&failure_marker, &prepared.version) {
        let _ = std::fs::remove_file(&lock);
        return Err(anyhow::anyhow!("write {}: {error}", failure_marker.display()));
    }

    let arguments = vec![
        "-NoLogo".to_owned(),
        "-NoProfile".to_owned(),
        "-ExecutionPolicy".to_owned(),
        "Bypass".to_owned(),
        "-WindowStyle".to_owned(),
        "Hidden".to_owned(),
        "-File".to_owned(),
        script.to_string_lossy().into_owned(),
        "-ProcessId".to_owned(),
        std::process::id().to_string(),
        "-Target".to_owned(),
        current_exe.to_string_lossy().into_owned(),
        "-Source".to_owned(),
        prepared.executable.to_string_lossy().into_owned(),
        "-ExpectedSha256".to_owned(),
        prepared.sha256.clone(),
        "-Log".to_owned(),
        log.to_string_lossy().into_owned(),
        "-Lock".to_owned(),
        lock.to_string_lossy().into_owned(),
        "-FailureMarker".to_owned(),
        failure_marker.to_string_lossy().into_owned(),
    ];
    let command_line = quote_arguments(&arguments);

    let started = if system::is_elevated() || directory_writable(target_directory) {
        Command::new(&powershell)
            .args(&arguments)
            .spawn()
            .map(|_| ())
            .with_context(|| format!("start the Synergy Manager update helper {}", script.display()))
    } else {
        system::start_elevated_process(&powershell, &command_line)
    };

    if let Err(error) = &started {
        let _ = std::fs::remove_file(&lock);
        let _ = std::fs::remove_file(&failure_marker);
        log::warn!("Could not start the Synergy Manager updater: {error:#}");
    }
    started
}

fn quote_arguments(arguments: &[String]) -> String {
    arguments
        .iter()
        .map(|argument| {
            if argument.contains(' ') || argument.contains('\t') || argument.contains('"') {
                format!("\"{}\"", argument.replace('"', "\\\""))
            } else {
                argument.clone()
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// A lock older than [`LOCK_STALE`] is left by a crashed update and is replaced.
fn acquire_lock(path: &Path) -> Result<()> {
    if let Ok(metadata) = std::fs::metadata(path)
        && metadata
            .modified()
            .ok()
            .and_then(|modified| SystemTime::now().duration_since(modified).ok())
            .is_some_and(|age| age < LOCK_STALE)
    {
        bail!("another Synergy Manager update is already running")
    }
    let _ = std::fs::remove_file(path);
    let unique = SystemTime::now().duration_since(UNIX_EPOCH).map(|time| time.as_nanos()).unwrap_or(0);
    std::fs::write(path, format!("{}\n{unique}\n", std::process::id()))
        .with_context(|| format!("write {}", path.display()))?;
    Ok(())
}

/// Whether a folder allows this process to create the replacement file.
fn directory_writable(folder: &Path) -> bool {
    let unique = SystemTime::now().duration_since(UNIX_EPOCH).map(|time| time.as_nanos()).unwrap_or(0);
    let probe = folder.join(format!(".synergy-update-test-{}-{unique}", std::process::id()));
    match std::fs::write(&probe, b"") {
        Ok(()) => {
            let _ = std::fs::remove_file(probe);
            true
        }
        Err(_) => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn release(tag: &str, assets: Vec<Asset>) -> Release {
        Release { tag_name: tag.into(), body: String::new(), html_url: String::new(), assets }
    }

    fn asset(name: &str) -> Asset {
        Asset {
            id: 1,
            name: name.into(),
            size: 1,
            browser_download_url: format!("https://example.test/{name}"),
            digest: Some(format!("sha256:{}", "a".repeat(64))),
            updated_at: String::new(),
        }
    }

    #[test]
    fn the_manager_asset_is_found_by_name() {
        let found = release("v1.0.0", vec![asset("SynergyOS-1.0.0.synergypkg"), asset("SynergyManager.exe")]);
        assert_eq!(manager_asset(&found).map(|asset| asset.name.as_str()), Some("SynergyManager.exe"));
        assert!(manager_asset(&release("v1.0.0", vec![asset("SynergyManager.exe.bak")])).is_none());
    }

    #[test]
    fn arguments_with_spaces_are_quoted_for_the_helper() {
        let arguments =
            vec!["-File".into(), r"C:\Users\A User\update.ps1".into(), "-ProcessId".into(), "7".into()];
        assert_eq!(quote_arguments(&arguments), r#"-File "C:\Users\A User\update.ps1" -ProcessId 7"#);
    }

    #[test]
    fn extended_length_paths_are_made_plain_for_windows_powershell() {
        assert_eq!(
            plain_path(Path::new(r"\\?\C:\Users\A\SynergyManager.exe")),
            PathBuf::from(r"C:\Users\A\SynergyManager.exe")
        );
        assert_eq!(
            plain_path(Path::new(r"\\?\UNC\server\share\SynergyManager.exe")),
            PathBuf::from(r"\\server\share\SynergyManager.exe")
        );
        assert_eq!(
            plain_path(Path::new(r"C:\Users\A\SynergyManager.exe")),
            PathBuf::from(r"C:\Users\A\SynergyManager.exe")
        );
    }

    #[test]
    fn a_recent_update_failure_is_held_back_and_an_old_one_is_cleared() {
        let folder = std::env::temp_dir().join(format!("synergy-update-failure-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        let marker = folder.join("update.failed");
        std::fs::write(&marker, "9.9.9").unwrap();
        assert!(failure_is_recent(&marker), "a fresh failure is respected");
        let old = SystemTime::now() - FAILED_UPDATE_COOLDOWN - Duration::from_secs(1);
        let file = std::fs::OpenOptions::new().write(true).open(&marker).unwrap();
        file.set_modified(old).unwrap();
        drop(file);
        assert!(!failure_is_recent(&marker), "an old failure is retried");
        assert!(!marker.exists(), "the old marker is cleared");
        let _ = std::fs::remove_dir_all(&folder);
    }

    #[test]
    fn a_writable_folder_is_detected_without_leaving_a_probe() {
        let folder = std::env::temp_dir().join(format!("synergy-update-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        assert!(directory_writable(&folder));
        assert_eq!(std::fs::read_dir(&folder).unwrap().count(), 0);
        let _ = std::fs::remove_dir_all(&folder);
    }

    #[test]
    fn a_stale_or_live_update_lock_is_handled() {
        let folder = std::env::temp_dir().join(format!("synergy-update-lock-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        let lock = folder.join("update.lock");
        acquire_lock(&lock).unwrap();
        assert!(acquire_lock(&lock).is_err(), "a live lock is respected");
        std::thread::sleep(Duration::from_millis(5));
        let old = SystemTime::now() - LOCK_STALE - Duration::from_secs(1);
        let file = std::fs::OpenOptions::new().write(true).open(&lock).unwrap();
        file.set_modified(old).unwrap();
        drop(file);
        acquire_lock(&lock).unwrap();
        let _ = std::fs::remove_dir_all(&folder);
    }

    #[test]
    fn the_helper_script_contains_the_required_safety_steps() {
        for expected in [
            "ExpectedSha256",
            "Get-FileHash",
            "SynergyManager.exe.old-",
            "Start-SynergyManager",
            "Remove-Item -LiteralPath $Lock",
            "[IO.Path]::Combine",
            "Invoke-WithRetry",
            "$FailureMarker",
            "Remove-Item -LiteralPath $FailureMarker",
        ] {
            assert!(APPLY_SCRIPT.contains(expected), "missing {expected}");
        }
    }
}
