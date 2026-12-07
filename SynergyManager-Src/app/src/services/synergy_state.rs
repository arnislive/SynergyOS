//! Reads the machine state document that a Synergy install leaves behind at
//! `%windir%\SynergyOS\state.json` (owned by the Synergy.State PowerShell module).

use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use chrono::{DateTime, Local};
use serde::Deserialize;

use super::{files, registry};

/// The version an existing SynergyOS install is treated as when its files are
/// present but no version marker survives. 1.0.0 is the in-place upgrade
/// baseline: any 1.x install can apply a 1.x package over itself.
const DEFAULT_INSTALLED_VERSION: &str = "1.0.0";

/// Whether a version belongs to the 1.x line, whose packages install in place
/// over one another without requiring a Windows reinstall.
fn is_1_x(version: &str) -> bool {
    version.split('.').next().is_some_and(|major| major == "1")
}

/// How an install was done, from the state document's `mode`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum InstallMode {
    Fresh,
    Upgrade,
    Reapply,
    /// Synergy put back on a Windows that rebuilt itself while Synergy Manager
    /// moved it to a newer release.
    Rebase,
    #[default]
    Unknown,
}

impl InstallMode {
    pub fn parse(mode: Option<&str>) -> InstallMode {
        match mode.map(str::to_ascii_lowercase).as_deref() {
            Some("fresh") => InstallMode::Fresh,
            Some("upgrade") => InstallMode::Upgrade,
            Some("reapply") => InstallMode::Reapply,
            Some("rebase") => InstallMode::Rebase,
            _ => InstallMode::Unknown,
        }
    }
}

/// The parts of `state.json` the app shows. Unknown fields are ignored, so
/// documents written by older or newer Synergy releases, with fields this app
/// doesn't read, still load.
#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SynergyState {
    pub schema_version: u32,
    pub installed_version: Option<String>,
    pub installed_at: Option<String>,
    #[serde(default)]
    pub options: Vec<String>,
    #[serde(default)]
    pub history: Vec<HistoryEntry>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HistoryEntry {
    pub version: Option<String>,
    pub mode: Option<String>,
    pub completed_at: Option<String>,
    /// The options of each choice this install tried to apply that the PC
    /// didn't have as asked once it had run, as its completion read them: the
    /// ones it asked for and the ones it recorded instead. `None` when the
    /// completion couldn't read the PC, or came before it said.
    #[serde(default)]
    pub not_applied: Option<Vec<String>>,
}

impl SynergyState {
    /// Whether the document records a finished install: capture writes one
    /// before the install finishes.
    pub fn has_completed_install(&self) -> bool {
        self.installed_version.as_ref().is_some_and(|version| !version.trim().is_empty())
            && self.installed_at_local().is_some()
    }

    /// When the install finished, in the user's local zone.
    pub fn installed_at_local(&self) -> Option<DateTime<Local>> {
        parse_timestamp(self.installed_at.as_deref()?)
    }
}

impl HistoryEntry {
    pub fn install_mode(&self) -> InstallMode {
        InstallMode::parse(self.mode.as_deref())
    }

    pub fn completed_at_local(&self) -> Option<DateTime<Local>> {
        parse_timestamp(self.completed_at.as_deref()?)
    }
}

/// An RFC 3339 timestamp from the state document, in the user's local zone.
pub fn parse_timestamp(iso: &str) -> Option<DateTime<Local>> {
    Some(DateTime::parse_from_rfc3339(iso).ok()?.with_timezone(&Local))
}

/// The machine state document. Debug builds accept `SYNERGY_STATE_FILE` for design
/// review, so the installed and update-available states can be rendered on a
/// PC without Synergy.
pub fn state_path() -> PathBuf {
    if cfg!(debug_assertions)
        && let Some(path) = std::env::var_os("SYNERGY_STATE_FILE")
    {
        return PathBuf::from(path);
    }
    super::system::windows_dir().join(r"SynergyOS\state.json")
}

/// `Ok(None)` when Synergy has never been installed here.
pub fn read() -> Result<Option<SynergyState>> {
    read_at(&state_path())
}

fn read_at(path: &Path) -> Result<Option<SynergyState>> {
    let state: Option<SynergyState> = files::read_json(path)?;
    if let Some(state) = &state
        && state.schema_version != 1
    {
        anyhow::bail!(
            "the Synergy state document uses schema {}, which this app does not understand",
            state.schema_version
        );
    }
    Ok(state)
}

/// What is installed, for deciding whether a package may install here. An
/// install in progress is `Resume`, never `Installed`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum InstallIdentity {
    Fresh,
    Installed(String),
    /// An unfinished install of this version, and what it began with.
    Resume(String, Unfinished),
    /// Synergy's files, with nothing that records a finished install or names
    /// its version. The reader treats this evidence as a 1.0.0 install so an
    /// in-place upgrade can proceed; this variant remains for defensive states
    /// and tests.
    #[allow(dead_code)]
    Unrecorded,
}

/// What an unfinished install began with.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Unfinished {
    /// The options it was started with, once its plan is running or any of
    /// its steps has completed: from then on the install keeps them.
    pub held: Option<Vec<String>>,
    /// It goes through every choice again (`-ChooseAgain`) rather than
    /// keeping them as the PC had them. Held with the options; until then a
    /// capture that starts again takes the request's.
    pub choose_again: bool,
    /// How it installs, which a capture that starts again keeps too, as the
    /// front door reads it from the same record.
    pub mode: InstallMode,
}

/// How active.json records `-ChooseAgain`, as the install state checks it. A
/// record from before it has none, which keeps the choices.
fn choose_again(choices: Option<&serde_json::Value>) -> Option<bool> {
    match choices {
        None => Some(false),
        Some(choices) if choices == "Keep" => Some(false),
        Some(choices) if choices == "ChooseAgain" => Some(true),
        Some(_) => None,
    }
}

impl InstallIdentity {
    pub fn allows(&self, manifest: &super::package::Manifest) -> bool {
        match self {
            Self::Fresh => true,
            Self::Resume(target, _) => target == &manifest.version,
            Self::Installed(version) => {
                version == &manifest.version
                    || manifest.updatable_from.contains(version)
                    || (is_1_x(version) && is_1_x(&manifest.version))
            }
            Self::Unrecorded => false,
        }
    }
}

/// Reads the install identity in the front door's order: an install in
/// progress, then state.json, then the version markers in the registry,
/// which are all that Synergy releases before 0.6 recorded. The front door
/// checks again before changing anything.
pub fn read_install_identity() -> Result<InstallIdentity> {
    let path = state_path();
    let fixture = cfg!(debug_assertions) && std::env::var_os("SYNERGY_STATE_FILE").is_some();
    read_identity_at(
        &path,
        || {
            if fixture {
                return Ok(Vec::new());
            }
            let mut versions = read_version_markers()?;
            if versions.is_empty() {
                // A Windows that rebuilt itself during Synergy Manager's move can
                // lose the markers; the record of the move kept the version.
                versions.extend(super::update_access::rebase_version());
            }
            Ok(versions)
        },
        || {
            if fixture {
                return Ok(false);
            }
            let windows = path.parent().and_then(|root| root.parent()).context("Windows directory")?;
            synergy_files_exist(windows)
        },
        || {
            if fixture {
                return Ok(None);
            }
            let [(model_key, model_name), (organisation_key, organisation_name)] = MARKERS;
            let model = read_marker(model_key, model_name);
            let organisation = read_marker(organisation_key, organisation_name);
            log::warn!(
                "Synergy's files are on this PC without a record of a finished install; version markers: \
                 {model_name} {}, {organisation_name} {}",
                describe_marker(&model),
                describe_marker(&organisation)
            );
            Ok(model?.as_deref().and_then(earlier_marker_version))
        },
    )
}

/// Whether Windows carries Synergy's installed files: the current
/// `SynergyModules\Scripts` tree or the `SynergyDesktop` folder that every
/// in-place install refreshes. The latter lets an existing install whose
/// version stamp was lost upgrade instead of being refused.
fn synergy_files_exist(windows: &Path) -> Result<bool> {
    Ok(windows.join("SynergyModules/Scripts").try_exists()? || windows.join("SynergyDesktop").try_exists()?)
}

/// `earlier` reads the version a Synergy release before 0.4.1 left in the
/// OEM model name, and runs only where Synergy's files are all that's left.
fn read_identity_at(
    path: &Path,
    legacy: impl FnOnce() -> Result<Vec<String>>,
    synergy_files_exist: impl FnOnce() -> Result<bool>,
    earlier: impl FnOnce() -> Result<Option<String>>,
) -> Result<InstallIdentity> {
    let root = path.parent().context("Synergy state directory")?;
    if let Some(doc) = files::read_json::<serde_json::Value>(&root.join("Install/active.json"))? {
        let invalid = |field: &str| format!("the active Synergy installation record has an invalid {field}");
        anyhow::ensure!(doc["schemaVersion"] == 1, invalid("schemaVersion"));
        let target = doc["targetVersion"]
            .as_str()
            .filter(|s| !s.trim().is_empty())
            .with_context(|| invalid("targetVersion"))?;
        let mode = InstallMode::parse(doc["mode"].as_str());
        anyhow::ensure!(mode != InstallMode::Unknown, invalid("mode"));
        let status = doc["status"]
            .as_str()
            .filter(|status| ["Capturing", "Running"].contains(status))
            .with_context(|| invalid("status"))?;
        let choose_again = choose_again(doc.get("choices")).with_context(|| invalid("choices"))?;
        // The same test Set-SynergyInstallOptions uses to hold a resume to its
        // original options.
        let held =
            status == "Running" || doc["completedSteps"].as_array().is_some_and(|steps| !steps.is_empty());
        let held = held
            .then(|| serde_json::from_value::<Vec<String>>(doc["options"].clone()))
            .transpose()
            .context("read original Synergy installation choices")?;
        return Ok(InstallIdentity::Resume(target.to_owned(), Unfinished { held, choose_again, mode }));
    }
    let state = read_at(path)?;
    let version =
        state.as_ref().and_then(|s| s.installed_version.as_deref()).filter(|s| !s.trim().is_empty());
    if let Some(version) = version {
        return Ok(InstallIdentity::Installed(version.to_owned()));
    }
    let mut versions = legacy()?;
    versions.sort();
    versions.dedup();
    anyhow::ensure!(versions.len() <= 1, "installed Synergy version markers disagree");
    if let Some(version) = versions.pop() {
        return Ok(InstallIdentity::Installed(version));
    }
    if !synergy_files_exist()? {
        return Ok(InstallIdentity::Fresh);
    }
    // Files without a version are still an existing install: treat them as the
    // 1.0.0 baseline so a 1.x package can reapply in place.
    Ok(match earlier()? {
        Some(version) => InstallIdentity::Installed(version),
        None => InstallIdentity::Installed(DEFAULT_INSTALLED_VERSION.to_owned()),
    })
}

/// Windows' OEM model name and registered organisation, where every Synergy
/// install records its version.
const MARKERS: [(&str, &str); 2] = [
    (r"SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation", "Model"),
    (r"SOFTWARE\Microsoft\Windows NT\CurrentVersion", "RegisteredOrganization"),
];

/// A version marker as the registry holds it, `None` when it isn't there.
fn read_marker(key: &str, name: &str) -> Result<Option<String>> {
    match windows_registry::LOCAL_MACHINE.open(key).and_then(|key| key.get_string(name)) {
        Ok(value) => Ok(Some(value)),
        Err(error) if error.code().0 == registry::NOT_FOUND => Ok(None),
        Err(error) => Err(error).context("read the Synergy version markers"),
    }
}

/// The Synergy versions in the [`MARKERS`].
fn read_version_markers() -> Result<Vec<String>> {
    let mut versions = Vec::new();
    for (key, name) in MARKERS {
        if let Some(version) = read_marker(key, name)?.as_deref().and_then(marker_version) {
            versions.push(version);
        }
    }
    Ok(versions)
}

/// The release that first wrote the `Synergy Playbook v<version>` marker.
const FIRST_PLAYBOOK_MARKER: (u64, u64, u64) = (0, 4, 1);

/// The version in the OEM model name as Synergy releases before 0.4.1 wrote it,
/// `SynergyOS v<version>`. Only those releases wrote this form, so one naming a
/// later version isn't Synergy's, and none names a version a package updates
/// from.
fn earlier_marker_version(value: &str) -> Option<String> {
    let version = value.strip_prefix("SynergyOS v")?;
    let parts: Vec<_> = version.split('.').collect();
    let numeric =
        parts.len() == 3 && parts.iter().all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit()));
    let earlier = super::releases::SynergyVersion::parse(version)
        .is_some_and(|parsed| parsed.core < FIRST_PLAYBOOK_MARKER);
    (numeric && earlier).then(|| version.to_owned())
}

/// A version marker as the log shows it. A PC maker's model name, or the
/// organisation someone registered Windows to, can identify the PC or its
/// owner, so only a value shaped like a Synergy version shows as it is.
/// `Get-SynergyInstallReport.ps1` shows the markers the same way.
fn describe_marker(value: &Result<Option<String>>) -> String {
    static SYNERGY_SHAPED: std::sync::OnceLock<regex::Regex> = std::sync::OnceLock::new();
    let synergy_shaped = SYNERGY_SHAPED.get_or_init(|| {
        regex::Regex::new(r"(?i)\Asynergy(?:os)?(?: playbook)? v?[0-9][0-9a-z.+-]{0,31}\z")
            .expect("a valid pattern")
    });
    match value {
        Ok(None) => "not set".to_owned(),
        Ok(Some(value)) if synergy_shaped.is_match(value) => format!("\"{value}\""),
        Ok(Some(value)) if value.is_empty() => "empty".to_owned(),
        Ok(Some(_)) => "set to something other than a Synergy version".to_owned(),
        Err(error) => format!("unreadable ({error:#})"),
    }
}

/// The version in a marker: `Synergy v<version>`, or `Synergy Playbook
/// v<version>` as releases before Synergy 0.6 wrote it, the `v` optional in
/// either and the words in any case.
fn marker_version(value: &str) -> Option<String> {
    let after = |prefix: &str| {
        value.get(..prefix.len()).filter(|start| start.eq_ignore_ascii_case(prefix))?;
        value.get(prefix.len()..)
    };
    let version = after("Synergy Playbook ").or_else(|| after("Synergy "))?;
    let version = version.strip_prefix(['v', 'V']).unwrap_or(version);
    let parts: Vec<_> = version.split('.').collect();
    (parts.len() == 3 && parts.iter().all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit())))
        .then(|| version.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn declared_upgrade_sources_and_same_version_reapply_are_distinct_from_other_installs() {
        let manifest = super::super::package::parse(
            r#"{"schemaVersion": 1, "version": "0.6.0", "minimumManagerVersion": "0.6.0", "updatableFrom": ["0.4.1", "0.5.0"]}"#,
        )
        .unwrap();
        for version in ["0.4.1", "0.5.0", "0.6.0"] {
            assert!(InstallIdentity::Installed(version.into()).allows(&manifest));
        }
        for version in ["0.3.2", "0.5.0-hotfix", "0.5.1", "0.7.0", "unknown"] {
            assert!(!InstallIdentity::Installed(version.into()).allows(&manifest));
        }
        assert!(InstallIdentity::Fresh.allows(&manifest));
        assert!(InstallIdentity::Resume("0.6.0".into(), Unfinished::default()).allows(&manifest));
        assert!(!InstallIdentity::Resume("0.5.0".into(), Unfinished::default()).allows(&manifest));
    }

    /// Start-SynergyInstallState writes active.json, so every mode it accepts
    /// must be one the app reads as itself, and nothing else may be read.
    #[test]
    fn every_mode_the_install_state_writes_is_one_the_app_reads() {
        let module = include_str!(
            "../../../package/Executables/SynergyModules/Scripts/Modules/Synergy.InstallState/Synergy.InstallState.psm1"
        );
        let start =
            &module[module.find("function Start-SynergyInstallState").expect("Start-SynergyInstallState")..];
        let list = &start[start.find("[ValidateSet(").expect("its mode list") + "[ValidateSet(".len()..];
        let modes: Vec<&str> =
            list[..list.find(')').unwrap()].split(',').map(|mode| mode.trim().trim_matches('\'')).collect();
        assert!(modes.len() >= 4, "{modes:?}");
        let temp = super::super::test_support::TempDir::new("install-modes");
        let state = temp.path().join("state.json");
        let active = temp.path().join("Install/active.json");
        std::fs::create_dir_all(active.parent().unwrap()).unwrap();
        let identity = |mode: &str| {
            let doc = serde_json::json!({
                "schemaVersion": 1, "targetVersion": "0.6.0", "mode": mode, "status": "Capturing",
            });
            std::fs::write(&active, doc.to_string()).unwrap();
            read_identity_at(
                &state,
                || panic!("must use active state"),
                || panic!("must use active state"),
                || panic!("must use active state"),
            )
        };
        for mode in modes.iter().flat_map(|mode| [mode.to_string(), mode.to_ascii_lowercase()]) {
            let parsed = InstallMode::parse(Some(&mode));
            assert!(format!("{parsed:?}").eq_ignore_ascii_case(&mode), "{mode} reads as {parsed:?}");
            assert_eq!(
                identity(&mode).unwrap(),
                InstallIdentity::Resume("0.6.0".into(), Unfinished { mode: parsed, ..Unfinished::default() }),
                "{mode}"
            );
        }
        assert_eq!(InstallMode::parse(Some("Repair")), InstallMode::Unknown);
        assert!(identity("Repair").is_err());
    }

    /// Start-SynergyInstallState records its `-Choices` in active.json, so each
    /// value it accepts must be one the app reads, and nothing else may be.
    #[test]
    fn every_choice_the_install_state_records_is_one_the_app_reads() {
        let module = include_str!(
            "../../../package/Executables/SynergyModules/Scripts/Modules/Synergy.InstallState/Synergy.InstallState.psm1"
        );
        let start =
            &module[module.find("function Start-SynergyInstallState").expect("Start-SynergyInstallState")..];
        let before = &start[..start.find("[string]$Choices").expect("its -Choices parameter")];
        let list =
            &before[before.rfind("[ValidateSet(").expect("its choices list") + "[ValidateSet(".len()..];
        let values: Vec<&str> =
            list[..list.find(')').unwrap()].split(',').map(|value| value.trim().trim_matches('\'')).collect();
        assert_eq!(values, ["Keep", "ChooseAgain"]);
        for value in &values {
            assert_eq!(
                choose_again(Some(&serde_json::json!(value))),
                Some(*value == "ChooseAgain"),
                "{value}"
            );
        }
        assert_eq!(
            choose_again(Some(&serde_json::json!("keep"))),
            None,
            "the install state compares exactly"
        );
    }

    /// ConvertFrom-SynergyVersionMarker reads the markers for the front door and
    /// the update worker with this pattern, case-insensitively as PowerShell
    /// matches; the cases below follow it.
    #[test]
    fn version_markers_read_as_the_front_door_reads_them() {
        assert!(
            super::super::preparation::LIBRARY
                .contains(r"-match '^Synergy (?:Playbook )?v?(\d+\.\d+\.\d+)$'"),
            "the scripts' marker pattern changed; read markers here as they do"
        );
        for value in ["Synergy Playbook v0.4.1", "Synergy Playbook 0.4.1", "synergy playbook V0.4.1"] {
            assert_eq!(marker_version(value).as_deref(), Some("0.4.1"), "{value}");
        }
        for value in ["Synergy v0.6.0", "Synergy 0.6.0", "SYNERGY V0.6.0"] {
            assert_eq!(marker_version(value).as_deref(), Some("0.6.0"), "{value}");
        }
        for value in [
            "Synergy Playbook 0.5.0-hotfix",
            "Synergy Playbook 0.5",
            "Synergy Playbook 0.5.1 ",
            "Synergy v0.6.0-rc.1",
            "Synergy Playbook",
            "Synergy Package v0.6.0",
            "SynergyOS v0.6.0",
            "Other",
        ] {
            assert_eq!(marker_version(value), None, "{value}");
        }
    }

    #[test]
    fn identity_files_preserve_active_then_state_then_legacy_precedence() {
        let temp = super::super::test_support::TempDir::new("eligibility");
        let state = temp.path().join("state.json");
        let active = temp.path().join("Install/active.json");
        std::fs::create_dir_all(active.parent().unwrap()).unwrap();
        std::fs::write(&state, r#"{"schemaVersion":1,"installedVersion":"0.3.2"}"#).unwrap();
        std::fs::write(
            &active,
            r#"{"schemaVersion":1,"targetVersion":"0.6.0","mode":"Fresh","status":"Capturing"}"#,
        )
        .unwrap();
        let no_legacy = || -> Result<Vec<String>> { panic!("must not read legacy evidence") };
        let no_files = || -> Result<bool> { panic!("must not look for Synergy's files") };
        let no_earlier = || -> Result<Option<String>> { panic!("must not read the earlier marker") };
        assert_eq!(
            read_identity_at(&state, no_legacy, no_files, no_earlier).unwrap(),
            InstallIdentity::Resume(
                "0.6.0".into(),
                Unfinished { mode: InstallMode::Fresh, ..Unfinished::default() }
            )
        );
        std::fs::remove_file(&active).unwrap();
        assert_eq!(
            read_identity_at(&state, no_legacy, no_files, no_earlier).unwrap(),
            InstallIdentity::Installed("0.3.2".into())
        );
        std::fs::write(&state, r#"{"schemaVersion":1,"options":["choice"]}"#).unwrap();
        assert_eq!(
            read_identity_at(&state, || Ok(vec!["0.5.0".into(), "0.5.0".into()]), no_files, no_earlier)
                .unwrap(),
            InstallIdentity::Installed("0.5.0".into())
        );
        assert!(
            read_identity_at(&state, || Ok(vec!["0.5.0".into(), "0.4.1".into()]), no_files, no_earlier)
                .is_err()
        );
        assert_eq!(
            read_identity_at(&state, || Ok(vec![]), || Ok(false), no_earlier).unwrap(),
            InstallIdentity::Fresh
        );
        assert!(
            read_identity_at(&state, || anyhow::bail!("registry access denied"), no_files, no_earlier)
                .is_err()
        );
        std::fs::write(&active, "broken").unwrap();
        assert!(read_identity_at(&state, no_legacy, no_files, no_earlier).is_err());
        std::fs::remove_file(&active).unwrap();
        std::fs::write(&state, "broken").unwrap();
        assert!(read_identity_at(&state, no_legacy, no_files, no_earlier).is_err());
    }

    /// Synergy's files with nothing that names a finished install become the
    /// 1.0.0 in-place upgrade baseline, so a 1.x package can reapply over them.
    /// A marker or a file check that can't be read still leaves it unknown.
    #[test]
    fn synergy_files_without_a_version_become_the_1_0_0_baseline() {
        let temp = super::super::test_support::TempDir::new("unrecorded");
        let state = temp.path().join("state.json");
        let read = |earlier: Result<Option<String>>| {
            read_identity_at(&state, || Ok(vec![]), || Ok(true), move || earlier)
        };
        assert_eq!(read(Ok(Some("0.4.0".into()))).unwrap(), InstallIdentity::Installed("0.4.0".into()));
        assert_eq!(read(Ok(None)).unwrap(), InstallIdentity::Installed("1.0.0".into()));
        assert!(read(Err(anyhow::anyhow!("registry access denied"))).is_err());
        assert!(
            read_identity_at(&state, || Ok(vec![]), || anyhow::bail!("access denied"), || Ok(None)).is_err()
        );
        // A partial state document from an install that never finished is no record.
        std::fs::write(&state, r#"{"schemaVersion":1,"options":["choice"]}"#).unwrap();
        assert_eq!(read(Ok(None)).unwrap(), InstallIdentity::Installed("1.0.0".into()));
        // Without Synergy's files the marker is never read: a fresh PC stays fresh.
        let fresh =
            read_identity_at(&state, || Ok(vec![]), || Ok(false), || panic!("must not read the marker"));
        assert_eq!(fresh.unwrap(), InstallIdentity::Fresh);

        let manifest = super::super::package::Manifest::builtin();
        assert!(!InstallIdentity::Unrecorded.allows(&manifest));
        for version in ["0.3.0", "0.3.1", "0.4.0"] {
            assert!(!InstallIdentity::Installed(version.into()).allows(&manifest), "{version}");
        }
        for version in ["1.0.0", "1.0.7", "1.9.9"] {
            assert!(InstallIdentity::Installed(version.into()).allows(&manifest), "{version}");
        }
    }

    /// The install detector recognises both trees an existing Synergy leaves:
    /// the scripts under SynergyModules and the refreshed SynergyDesktop folder.
    #[test]
    fn synergy_desktop_or_the_scripts_tree_is_an_existing_install() {
        let temp = super::super::test_support::TempDir::new("synergy-files");
        let windows = temp.path();
        assert!(!synergy_files_exist(windows).unwrap());
        std::fs::create_dir_all(windows.join("SynergyDesktop")).unwrap();
        assert!(synergy_files_exist(windows).unwrap());
        std::fs::remove_dir_all(windows.join("SynergyDesktop")).unwrap();
        std::fs::create_dir_all(windows.join("SynergyModules/Scripts")).unwrap();
        assert!(synergy_files_exist(windows).unwrap());
    }

    /// Only the form releases before 0.4.1 wrote, naming one of them, reads
    /// as a version; `marker_version` and the front door never read it.
    #[test]
    fn the_earlier_marker_names_only_the_releases_that_wrote_it() {
        for (value, version) in
            [("SynergyOS v0.3.0", "0.3.0"), ("SynergyOS v0.3.1", "0.3.1"), ("SynergyOS v0.4.0", "0.4.0")]
        {
            assert_eq!(earlier_marker_version(value).as_deref(), Some(version), "{value}");
            assert_eq!(marker_version(value), None, "{value}");
        }
        for value in [
            "SynergyOS v0.4.1",
            "SynergyOS v0.5.0",
            "SynergyOS v0.6.0",
            "SynergyOS v1.0.0",
            "SynergyOS 22H2",
            "SynergyOS v0.4",
            "SynergyOS v0.4.0-beta",
            "SynergyOS v0.4.0 ",
            "synergyos v0.4.0",
            "SynergyOS 0.4.0",
            "Synergy Playbook v0.4.0",
            "SynergyOS v0.3.99999999999999999999",
            "System Product Name",
        ] {
            assert_eq!(earlier_marker_version(value), None, "{value}");
        }
    }

    /// The log shows a marker as it is only when it looks like a Synergy
    /// version; a model name or an organisation shows only as set.
    #[test]
    fn the_log_shows_only_synergy_shaped_markers() {
        let shown = |value: &str| describe_marker(&Ok(Some(value.to_owned())));
        for value in [
            "SynergyOS v0.4.0",
            "SynergyOS 22H2",
            "Synergy Playbook v0.5.0",
            "Synergy Playbook 0.5.0-hotfix",
            "Synergy v0.6.1",
            "synergy playbook V0.4.1",
        ] {
            assert_eq!(shown(value), format!("\"{value}\""), "{value}");
        }
        for value in [
            "System Product Name",
            "Contoso Ltd",
            "Synergy Copco",
            "Synergy Playbook SynergyVersionUndefined",
            "SynergyOS v0.4.0\nsecond line",
            "SynergyOS v0.4.0 for Jane",
        ] {
            assert_eq!(shown(value), "set to something other than a Synergy version", "{value}");
        }
        assert_eq!(shown(""), "empty");
        assert_eq!(describe_marker(&Ok(None)), "not set");
        assert_eq!(describe_marker(&Err(anyhow::anyhow!("access denied"))), "unreadable (access denied)");
    }

    /// A plan that runs, or one recovered to Capturing with steps already
    /// done, keeps its original options; so does the app.
    #[test]
    fn a_started_install_recovers_exact_choices_and_rejects_missing_or_invalid_choices() {
        let temp = super::super::test_support::TempDir::new("resume-choices");
        let state = temp.path().join("state.json");
        let active = temp.path().join("Install/active.json");
        std::fs::create_dir_all(active.parent().unwrap()).unwrap();
        let read = |status: &str, steps: serde_json::Value, options: &serde_json::Value| {
            let doc = serde_json::json!({
                "schemaVersion": 1, "targetVersion": "0.6.0", "mode": "Fresh", "status": status,
                "completedSteps": steps, "options": options,
            });
            std::fs::write(&active, doc.to_string()).unwrap();
            read_identity_at(
                &state,
                || panic!("must use active state"),
                || panic!("must use active state"),
                || panic!("must use active state"),
            )
        };
        for (status, steps) in
            [("Running", serde_json::json!([])), ("Capturing", serde_json::json!(["Features"]))]
        {
            for options in [
                serde_json::json!(["auto-updates-disable", "disable-power-saving"]),
                serde_json::Value::Null,
                serde_json::json!([42]),
            ] {
                let result = read(status, steps.clone(), &options);
                if options[0].is_string() {
                    assert_eq!(
                        result.unwrap(),
                        InstallIdentity::Resume(
                            "0.6.0".into(),
                            Unfinished {
                                held: Some(vec![
                                    "auto-updates-disable".into(),
                                    "disable-power-saving".into()
                                ]),
                                choose_again: false,
                                mode: InstallMode::Fresh,
                            }
                        ),
                        "{status}"
                    );
                } else {
                    assert!(result.is_err(), "{status} {options}");
                }
            }
        }
        // Until then the choices can still change, whatever they were.
        assert_eq!(
            read("Capturing", serde_json::json!([]), &serde_json::Value::Null).unwrap(),
            InstallIdentity::Resume(
                "0.6.0".into(),
                Unfinished { mode: InstallMode::Fresh, ..Unfinished::default() }
            )
        );
        assert!(read("Completed", serde_json::json!(["Features"]), &serde_json::json!([])).is_err());
    }

    /// An unfinished install says whether it chose again, held or not. A
    /// record from before the choice existed keeps the choices, and one the
    /// install state would refuse is refused here too.
    #[test]
    fn an_unfinished_install_says_whether_it_chose_again() {
        let temp = super::super::test_support::TempDir::new("resume-choose-again");
        let state = temp.path().join("state.json");
        let active = temp.path().join("Install/active.json");
        std::fs::create_dir_all(active.parent().unwrap()).unwrap();
        let read = |status: &str, choices: Option<serde_json::Value>| {
            let mut doc = serde_json::json!({
                "schemaVersion": 1, "targetVersion": "0.6.0", "mode": "Reapply", "status": status,
                "completedSteps": [], "options": ["defender-enable"],
            });
            if let Some(choices) = choices {
                doc["choices"] = choices;
            }
            std::fs::write(&active, doc.to_string()).unwrap();
            read_identity_at(
                &state,
                || panic!("must use active state"),
                || panic!("must use active state"),
                || panic!("must use active state"),
            )
        };
        let held = |choose_again| {
            InstallIdentity::Resume(
                "0.6.0".into(),
                Unfinished {
                    held: Some(vec!["defender-enable".into()]),
                    choose_again,
                    mode: InstallMode::Reapply,
                },
            )
        };
        assert_eq!(read("Running", None).unwrap(), held(false), "a record from before -ChooseAgain");
        assert_eq!(read("Running", Some("Keep".into())).unwrap(), held(false));
        assert_eq!(read("Running", Some("ChooseAgain".into())).unwrap(), held(true));
        // Until a step has run, nothing is held, but the way it began is still read.
        let unheld = |choose_again| {
            InstallIdentity::Resume(
                "0.6.0".into(),
                Unfinished { held: None, choose_again, mode: InstallMode::Reapply },
            )
        };
        assert_eq!(read("Capturing", Some("ChooseAgain".into())).unwrap(), unheld(true));
        assert_eq!(read("Capturing", Some("Keep".into())).unwrap(), unheld(false));
        assert_eq!(read("Capturing", None).unwrap(), unheld(false));
        for invalid in [
            serde_json::Value::Null,
            serde_json::json!("chooseagain"),
            serde_json::json!(true),
            serde_json::json!(["Keep"]),
        ] {
            assert!(read("Running", Some(invalid.clone())).is_err(), "{invalid}");
            assert!(read("Capturing", Some(invalid.clone())).is_err(), "{invalid}");
        }
    }

    /// Capture writes state.json before the install has finished; only a
    /// version and a valid time of completion make it an installed PC.
    #[test]
    fn only_a_versioned_timestamped_state_is_an_installed_pc() {
        for (version, timestamp, installed) in [
            (None, None, false),
            (Some("0.6.0"), None, false),
            (Some("0.6.0"), Some("invalid"), false),
            (Some(""), Some("2026-09-07T14:00:00Z"), false),
            (Some("0.6.0"), Some("2026-09-07T14:00:00Z"), true),
        ] {
            let state: SynergyState = serde_json::from_value(serde_json::json!({
                "schemaVersion": 1, "installedVersion": version, "installedAt": timestamp,
            }))
            .unwrap();
            assert_eq!(state.has_completed_install(), installed, "{version:?} {timestamp:?}");
        }
    }

    /// Records carry fields the app doesn't read, such as `mode`, and older
    /// releases' `isOobe` and `isInteractive`; they still load.
    #[test]
    fn a_state_with_fields_the_app_does_not_read_still_loads() {
        let state: SynergyState = serde_json::from_value(serde_json::json!({
            "schemaVersion": 1, "installedVersion": "0.6.0", "installedAt": "2026-09-07T14:00:00Z",
            "mode": "Fresh", "isOobe": true, "isInteractive": false, "options": ["defender-enable"],
        }))
        .unwrap();
        assert!(state.has_completed_install());
        assert_eq!(state.options, ["defender-enable"]);
    }
}
