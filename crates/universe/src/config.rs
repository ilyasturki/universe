use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use crate::paths;

/// A switch left to detection unless set: `auto`, `on` or `off`; a bool reads as on/off, and it is written as the word.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Toggle {
    #[default]
    Auto,
    On,
    Off,
}

impl Toggle {
    pub const CHOICES: [&'static str; 3] = ["auto", "on", "off"];

    pub fn parse(s: &str) -> Option<Toggle> {
        match s.trim() {
            "auto" => Some(Toggle::Auto),
            "on" | "true" => Some(Toggle::On),
            "off" | "false" => Some(Toggle::Off),
            _ => None,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Toggle::Auto => "auto",
            Toggle::On => "on",
            Toggle::Off => "off",
        }
    }

    pub fn or(self, auto: impl FnOnce() -> bool) -> bool {
        match self {
            Toggle::Auto => auto(),
            Toggle::On => true,
            Toggle::Off => false,
        }
    }
}

impl From<bool> for Toggle {
    fn from(on: bool) -> Toggle {
        if on {
            Toggle::On
        } else {
            Toggle::Off
        }
    }
}

impl Serialize for Toggle {
    fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        s.serialize_str(self.as_str())
    }
}

impl<'de> Deserialize<'de> for Toggle {
    fn deserialize<D: serde::Deserializer<'de>>(d: D) -> Result<Toggle, D::Error> {
        #[derive(Deserialize)]
        #[serde(untagged)]
        enum Raw {
            Bool(bool),
            Text(String),
        }
        match Raw::deserialize(d)? {
            Raw::Bool(b) => Ok(b.into()),
            Raw::Text(t) => Toggle::parse(&t).ok_or_else(|| serde::de::Error::custom(format!("expected auto, on or off, not '{t}'"))),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Config {
    pub schema: u32,
    pub paths: Paths,
    pub launch: LaunchDefaults,
    pub desktop: DesktopConfig,
    pub proton: BTreeMap<String, String>,
    /// [runners.<id>]: `exe`, `args`, and the runner's options.
    pub runners: BTreeMap<String, toml::Table>,
    pub modules: ModulesConfig,
    pub sources: SourcesConfig,
    pub keys: Keys,
    pub controller: crate::controller::ControllerConfig,
    pub system: SystemConfig,
    pub components: ComponentsConfig,
    pub saves: SavesConfig,
    pub extensions: ExtensionsConfig,
    pub voice: VoiceConfig,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct VoiceConfig {
    /// The microphone's node name; empty is the system's default.
    pub input: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct ExtensionsConfig {
    /// An https:// URL or a file; empty is the registry's.
    pub index: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct SavesConfig {
    /// A backup of the game's saves after each session.
    pub auto_backup: bool,
    /// Backups kept per game, the oldest going first.
    pub keep: u32,
}

impl Default for SavesConfig {
    fn default() -> Self {
        SavesConfig { auto_backup: true, keep: 5 }
    }
}

impl SavesConfig {
    /// ludusavi takes 1 to 255 full backups.
    pub fn validate_keep(value: &str) -> crate::Result<u32> {
        match value.trim().parse::<u32>() {
            Ok(n) if (1..=255).contains(&n) => Ok(n),
            _ => Err(crate::Error::Invalid(format!("saves.keep must be a number of backups from 1 to 255, not '{value}'"))),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct ComponentsConfig {
    pub auto_update: bool,
    /// A URL or a file; empty is the project's `catalogue` branch.
    pub catalogue: String,
}

impl Default for ComponentsConfig {
    fn default() -> Self {
        ComponentsConfig { auto_update: true, catalogue: String::new() }
    }
}

/// The machine's controls as last set, put back when the launcher starts outside Steam; "" leaves one as the system has it.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct SystemConfig {
    /// Watts.
    pub tdp: String,
    /// "auto" or MHz.
    pub gpu: String,
    /// Hz.
    pub refresh: String,
    /// "on" or "off".
    pub fan: String,
}

impl SystemConfig {
    /// A control's kept value; none for the backlight, which the system keeps.
    pub fn get(&self, id: &str) -> Option<&str> {
        match id {
            "tdp" => Some(&self.tdp),
            "gpu" => Some(&self.gpu),
            "refresh" => Some(&self.refresh),
            "fan" => Some(&self.fan),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Paths {
    pub games_root: String,
    pub prefixes_root: String,
    pub saves_root: String,
    pub recordings_root: String,
    /// The ROM folders picked by hand: a ROM import reads them for every installed emulator.
    pub rom_folders: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct LaunchDefaults {
    pub proton: String,
    pub esync: bool,
    pub fsync: bool,
    pub ntsync: bool,
    pub wayland: bool,
    pub hdr: bool,
    pub discrete_gpu: bool,
    pub dlss_upgrade: Toggle,
    pub fsr4_upgrade: Toggle,
    pub xess_upgrade: Toggle,
    pub optiscaler: bool,
    pub debug_log: bool,
    pub sony_pad: String,
    pub mangohud: bool,
    pub pause_on_home: bool,
    pub gamescope: bool,
    pub gamescope_args: String,
    pub gamescope_bin: String,
    pub gamescope_resolution: String,
    pub gamescope_refresh: String,
    pub gamescope_scaler: String,
    pub gamescope_filter: String,
    pub gamescope_sharpness: Option<u32>,
    pub gamescope_adaptive_sync: Toggle,
    pub fps_limit: String,
    pub env: BTreeMap<String, String>,
    pub umu_run: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct DesktopConfig {
    pub profile: String,
    pub hide_cursor: bool,
    pub cursor_extension: String,
    pub keep_awake: bool,
    pub whats_new: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct ModulesConfig {
    pub enabled: Vec<String>,
    #[serde(flatten)]
    pub settings: BTreeMap<String, toml::Table>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct SourcesConfig {
    pub enabled: Vec<String>,
    #[serde(flatten)]
    pub settings: BTreeMap<String, toml::Table>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Keys {
    pub sgdb: String,
    pub sgdb_file: String,
    pub prefer_sgdb: bool,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            schema: SCHEMA as u32,
            paths: Paths::default(),
            launch: LaunchDefaults::default(),
            desktop: DesktopConfig::default(),
            proton: BTreeMap::new(),
            runners: BTreeMap::new(),
            modules: ModulesConfig::default(),
            sources: SourcesConfig::default(),
            keys: Keys::default(),
            controller: crate::controller::ControllerConfig::default(),
            system: SystemConfig::default(),
            components: ComponentsConfig::default(),
            saves: SavesConfig::default(),
            extensions: ExtensionsConfig::default(),
            voice: VoiceConfig::default(),
        }
    }
}

impl Default for Paths {
    fn default() -> Self {
        Paths {
            games_root: paths::user_dir("GAMES", "Games").to_string_lossy().into(),
            prefixes_root: paths::data_home().join("prefixes").to_string_lossy().into(),
            saves_root: paths::data_home().join("saves").to_string_lossy().into(),
            recordings_root: paths::user_dir("VIDEOS", "Videos").join("universe").to_string_lossy().into(),
            rom_folders: Vec::new(),
        }
    }
}

impl Default for LaunchDefaults {
    fn default() -> Self {
        LaunchDefaults {
            proton: "proton-ge".into(),
            esync: true,
            fsync: true,
            ntsync: true,
            wayland: true,
            hdr: false,
            discrete_gpu: true,
            dlss_upgrade: Toggle::Off,
            fsr4_upgrade: Toggle::Off,
            xess_upgrade: Toggle::Off,
            optiscaler: false,
            debug_log: false,
            sony_pad: "auto".into(),
            mangohud: false,
            pause_on_home: true,
            gamescope: true,
            gamescope_args: String::new(),
            gamescope_bin: "gamescope".into(),
            gamescope_resolution: "auto".into(),
            gamescope_refresh: "auto".into(),
            gamescope_scaler: String::new(),
            gamescope_filter: String::new(),
            gamescope_sharpness: None,
            gamescope_adaptive_sync: Toggle::Auto,
            fps_limit: "auto".into(),
            env: BTreeMap::new(),
            umu_run: "umu-run".into(),
        }
    }
}

impl Default for DesktopConfig {
    fn default() -> Self {
        DesktopConfig { profile: "auto".into(), hide_cursor: true, cursor_extension: String::new(), keep_awake: true, whats_new: true }
    }
}

impl Default for SourcesConfig {
    fn default() -> Self {
        SourcesConfig { enabled: vec!["gog".into()], settings: BTreeMap::new() }
    }
}

impl Default for Keys {
    fn default() -> Self {
        Keys { sgdb: String::new(), sgdb_file: "~/.config/steamgriddb/api_key".into(), prefer_sgdb: false }
    }
}

/// umu-run's `PROTONPATH` codename for a family it can download; `None` leaves it to its own UMU-Proton.
pub fn umu_codename(name: &str) -> Option<&'static str> {
    let flat: String = name.chars().filter(|c| c.is_ascii_alphanumeric()).collect::<String>().to_ascii_lowercase();
    matches!(flat.as_str(), "protonge" | "geproton" | "gelatest").then_some("GE-Proton")
}

/// Words in either order, letters only, then a version: `proton-ge` ↔ `GE-Proton10-4`.
pub(crate) fn of_family(dir: &str, family: &str) -> bool {
    let words: Vec<String> = family.split(['-', '_']).map(|w| w.to_ascii_lowercase()).filter(|w| !w.is_empty()).collect();
    if words.is_empty() || words.iter().any(|w| w.chars().any(|c| !c.is_ascii_alphabetic())) {
        return false;
    }
    let flat: String = dir.chars().filter(|c| c.is_ascii_alphanumeric()).collect::<String>().to_ascii_lowercase();
    [words.concat(), words.iter().rev().map(String::as_str).collect()]
        .iter()
        .any(|p| flat.strip_prefix(p.as_str()).is_some_and(|rest| rest.chars().next().is_none_or(|c| c.is_ascii_digit())))
}

fn newest_of_family(dirs: &[PathBuf], name: &str) -> Option<PathBuf> {
    let name_of = |p: &PathBuf| p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    dirs.iter()
        .filter_map(|d| std::fs::read_dir(d).ok())
        .flatten()
        .flatten()
        .filter(|e| e.path().is_dir())
        .map(|e| e.path())
        .filter(|p| of_family(&name_of(p), name))
        .max_by(|a, b| version_key(&name_of(a)).cmp(&version_key(&name_of(b))))
}

/// A name split into text and number runs, so `GE-Proton10-4` sorts above `GE-Proton9-27`.
pub(crate) fn version_key(name: &str) -> Vec<(u64, String)> {
    let name = name.to_ascii_lowercase();
    let mut out = Vec::new();
    let mut chars = name.chars().peekable();
    while let Some(&c) = chars.peek() {
        let mut run = String::new();
        let digit = c.is_ascii_digit();
        while let Some(&c) = chars.peek() {
            if c.is_ascii_digit() != digit {
                break;
            }
            run.push(c);
            chars.next();
        }
        out.push(if digit { (run.parse().unwrap_or(u64::MAX), String::new()) } else { (0, run) });
    }
    out
}

impl Config {
    pub fn load() -> crate::Result<Config> {
        Self::load_from(&paths::config_file())
    }

    pub fn load_from(path: &Path) -> crate::Result<Config> {
        match std::fs::read_to_string(path) {
            Ok(s) => toml::from_str(&s).map_err(|e| crate::Error::Invalid(format!("{}: {e}", path.display()))),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Config::default()),
            Err(e) if e.kind() == std::io::ErrorKind::InvalidData => Err(crate::Error::Invalid(format!("{}: {e}", path.display()))),
            Err(e) => Err(crate::Error::Io(format!("{}: {e}", path.display()))),
        }
    }

    pub fn recordings_root(&self) -> PathBuf {
        paths::expand(&self.paths.recordings_root)
    }
    pub fn games_root(&self) -> PathBuf {
        paths::expand(&self.paths.games_root)
    }
    pub fn prefixes_root(&self) -> PathBuf {
        paths::expand(&self.paths.prefixes_root)
    }
    pub fn saves_root(&self) -> PathBuf {
        paths::expand(&self.paths.saves_root)
    }

    /// Resolves a Proton name (or path) to a directory; proton/<name> under data_home wins, then [proton], then a path,
    /// then the name under each tool directory, then the newest build of the name's family in any of them
    /// (`proton-ge` is Steam's and Heroic's `GE-Proton10-4`).
    pub fn proton_path(&self, name: &str) -> Option<PathBuf> {
        let own = paths::expand(name);
        let dirs = self.proton_dirs();
        let candidates =
            [Some(paths::data_home().join("proton").join(name)), self.proton.get(name).map(|p| paths::expand(p)), own.is_absolute().then_some(own)];
        let p = candidates.into_iter().flatten().chain(dirs.iter().map(|d| d.join(name))).find(|p| p.exists()).or_else(|| newest_of_family(&dirs, name))?;
        Some(std::fs::canonicalize(&p).unwrap_or(p))
    }

    pub(crate) fn proton_homes(&self) -> Vec<(PathBuf, &'static str)> {
        let home = paths::home();
        let data = paths::xdg("XDG_DATA_HOME", ".local/share");
        vec![
            (paths::data_home().join("proton"), "local"),
            (data.join("lutris/runners/wine"), "lutris"),
            (home.join(".local/share/Steam/compatibilitytools.d"), "steam"),
            (data.join("Steam/compatibilitytools.d"), "steam"),
            (data.join("umu/compatibilitytools"), "umu"),
            (home.join(".var/app/com.valvesoftware.Steam/data/Steam/compatibilitytools.d"), "steam"),
            (home.join(".config/heroic/tools/proton"), "heroic"),
            (home.join(".var/app/com.heroicgameslauncher.hgl/config/heroic/tools/proton"), "heroic"),
        ]
    }

    /// Universe's builds rank right after `proton/`.
    fn proton_dirs(&self) -> Vec<PathBuf> {
        let mut dirs: Vec<PathBuf> = self.proton_homes().into_iter().map(|(d, _)| d).collect();
        dirs.splice(1..1, crate::components::proton_dirs());
        dirs
    }

    /// The names a game's `proton` can take here: `[proton]`'s, then every build in the tool directories (a folder holding a `proton` script).
    pub fn proton_names(&self) -> Vec<String> {
        let builds = self
            .proton_dirs()
            .into_iter()
            .filter_map(|d| std::fs::read_dir(d).ok())
            .flatten()
            .flatten()
            .filter(|e| e.path().join("proton").is_file())
            .map(|e| e.file_name().to_string_lossy().into_owned());
        let names: std::collections::BTreeSet<String> = self.proton.keys().cloned().chain(builds).collect();
        names.into_iter().collect()
    }

    pub fn sgdb_key(&self) -> Option<String> {
        if !self.keys.sgdb.is_empty() {
            return Some(self.keys.sgdb.clone());
        }
        if self.keys.sgdb_file.is_empty() {
            return None;
        }
        std::fs::read_to_string(paths::expand(&self.keys.sgdb_file)).ok().map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
    }

    pub fn to_json(&self) -> serde_json::Value {
        let mut v = serde_json::to_value(self).unwrap_or(serde_json::Value::Null);
        if let Some(p) = v.get_mut("paths").and_then(|p| p.as_object_mut()) {
            for (_, val) in p.iter_mut() {
                if let Some(s) = val.as_str() {
                    *val = serde_json::Value::String(paths::expand(s).to_string_lossy().into());
                }
            }
        }
        v["config_file"] = serde_json::Value::String(paths::config_file().to_string_lossy().into());
        v["config_writable"] = serde_json::Value::Bool(Self::writable(&paths::config_file()));
        v["config_owner"] = Self::owner(&paths::config_file()).into();
        v["set"] = Self::file_set();
        v["data_home"] = serde_json::Value::String(paths::data_home().to_string_lossy().into());
        v["protons"] = self.proton_names().into();
        v["os"] = crate::distro::detect().as_str().into();
        v
    }

    /// The keys the file sets itself, as written: what a frontend tells a chosen value from a default by.
    pub fn file_set() -> serde_json::Value {
        std::fs::read_to_string(paths::config_file())
            .ok()
            .and_then(|s| s.parse::<toml::Table>().ok())
            .map(|t| crate::modules::toml_to_json(&toml::Value::Table(t)))
            .unwrap_or_else(|| serde_json::json!({}))
    }

    pub fn set_key(path: &Path, key: &str, value: &str) -> crate::Result<()> {
        let text = match std::fs::read_to_string(path) {
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => String::new(),
            read => read.map_err(|e| crate::Error::Io(format!("{}: {e}", path.display())))?,
        };
        let mut doc = document(&text)?;
        crate::game::set_dotted(&mut doc, key, value)?;
        let held = text;
        let text = doc.to_string();
        if let Err(e) = toml::from_str::<Config>(&text) {
            return Err(crate::Error::Invalid(match toml::from_str::<Config>(&held) {
                Err(bad) => format!("{} already holds a bad {}: {}", path.display(), bad_key(&held, &bad).unwrap_or_else(|| "value".into()), bad.message()),
                Ok(_) => format!("{key} = {value}: {}", e.message()),
            }));
        }
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        // Opened first: a rename alone would go through on a read-only file, and `replace` follows only a link whose target exists.
        let opened = std::fs::OpenOptions::new().write(true).create(true).truncate(false).open(path);
        opened.and_then(|_| replace(path, text.as_bytes(), None)).map_err(|e| match e.kind() {
            std::io::ErrorKind::PermissionDenied | std::io::ErrorKind::ReadOnlyFilesystem if Self::owner(path) == HOME_MANAGER => crate::Error::Invalid(
                format!("{} is read-only: home-manager's programs.universe.settings owns it; set it to null to change settings here", path.display()),
            ),
            std::io::ErrorKind::PermissionDenied | std::io::ErrorKind::ReadOnlyFilesystem => {
                crate::Error::Invalid(format!("{} is read-only: make it writable to change settings here", path.display()))
            }
            _ => e.into(),
        })
    }

    pub fn writable(path: &Path) -> bool {
        std::fs::metadata(path).map(|m| !m.permissions().readonly()).unwrap_or(true)
    }

    /// Who writes the file when the core may not: `home-manager` for a link into the Nix store, its
    /// `programs.universe.settings`; empty for a file of the user's own.
    pub fn owner(path: &Path) -> &'static str {
        owner_under(path, &std::env::var_os("NIX_STORE_DIR").map_or_else(|| "/nix/store".into(), std::path::PathBuf::from))
    }
}

pub const HOME_MANAGER: &str = "home-manager";

/// The config.toml layout this Universe writes; a file without `schema` is 1.
pub const SCHEMA: i64 = 2;

/// Brings an older config.toml up to `SCHEMA` in place, once. 2: the all-games `[modules.controls] layout = "xbox"` goes, each
/// pad's own layout taking its place. A missing file stays missing; one the core may not write (home-manager's) stays as it is.
pub fn migrate(path: &Path) -> crate::Result<bool> {
    let Ok(text) = std::fs::read_to_string(path) else { return Ok(false) };
    let mut doc: toml_edit::DocumentMut = text.parse().map_err(|e: toml_edit::TomlError| crate::Error::Invalid(e.to_string()))?;
    if doc.get("schema").and_then(|v| v.as_integer()).unwrap_or(1) >= SCHEMA {
        return Ok(false);
    }
    if !Config::writable(path) || Config::owner(path) == HOME_MANAGER {
        tracing::info!("{} is read-only: left at its schema, its [modules.controls] layout kept", path.display());
        return Ok(false);
    }
    if let Some(controls) = doc.get_mut("modules").and_then(|m| m.get_mut("controls")).and_then(|c| c.as_table_like_mut()) {
        if controls.get("layout").and_then(|v| v.as_str()) == Some("xbox") {
            controls.remove("layout");
        }
    }
    doc["schema"] = toml_edit::value(SCHEMA);
    replace(path, doc.to_string().as_bytes(), None)?;
    Ok(true)
}

/// Through a symlink to its target, so a config kept in a dotfiles repository stays linked; by a rename, so a process opening
/// the file at the same moment reads the old one or the new one whole, or in place when no rename can replace it. `read`, the target's metadata when it was read, leaves a file changed since as it is.
pub(crate) fn replace(path: &Path, text: &[u8], read: Option<&std::fs::Metadata>) -> std::io::Result<()> {
    use std::io::{ErrorKind, Write};
    static WRITES: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    let target = std::fs::canonicalize(path)?;
    let name = target.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let n = WRITES.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let tmp = target.with_file_name(format!(".{name}.{}.{n}.tmp", std::process::id()));
    let by_rename = match std::fs::File::create(&tmp) {
        Err(e) if matches!(e.kind(), ErrorKind::PermissionDenied | ErrorKind::ReadOnlyFilesystem) => None,
        Err(e) => return Err(e),
        Ok(mut f) => {
            let renamed = f
                .write_all(text)
                .and_then(|()| f.sync_all())
                .and_then(|()| unchanged(&target, read))
                .and_then(|now| std::fs::set_permissions(&tmp, now.permissions()))
                .and_then(|()| std::fs::rename(&tmp, &target));
            if renamed.is_err() {
                let _ = std::fs::remove_file(&tmp);
            }
            match renamed {
                Err(e) if matches!(e.kind(), ErrorKind::ResourceBusy | ErrorKind::CrossesDevices) => None,
                renamed => Some(renamed),
            }
        }
    };
    if let Some(renamed) = by_rename {
        return renamed;
    }
    unchanged(&target, read)?;
    in_place(&target, text)
}

fn unchanged(target: &Path, read: Option<&std::fs::Metadata>) -> std::io::Result<std::fs::Metadata> {
    use std::os::unix::fs::MetadataExt;
    let now = std::fs::metadata(target)?;
    if let Some(was) = read {
        if (was.dev(), was.ino(), was.len(), was.modified()?) != (now.dev(), now.ino(), now.len(), now.modified()?) {
            return Err(std::io::Error::other(format!("{} changed while being rewritten", target.display())));
        }
    }
    Ok(now)
}

fn in_place(target: &Path, text: &[u8]) -> std::io::Result<()> {
    use std::io::{Read, Seek, Write};
    let mut file = std::fs::OpenOptions::new().read(true).write(true).open(target)?;
    let mut held = Vec::new();
    file.read_to_end(&mut held)?;
    let mut put = |bytes: &[u8]| -> std::io::Result<()> {
        file.rewind()?;
        file.write_all(bytes)?;
        file.set_len(bytes.len() as u64)?;
        file.sync_all()
    };
    let wrote = put(text);
    if wrote.is_err() {
        if let Err(e) = put(&held) {
            tracing::error!("{}: its old bytes could not be put back: {e}", target.display());
        }
    }
    wrote
}

/// A file the core read but cannot take (not text, not TOML, a value its keys refuse) and may rewrite; a missing, unreadable or read-only one is not.
pub fn broken(path: &Path) -> bool {
    std::fs::read(path).is_ok_and(|bytes| !takes(&bytes)) && rewritable(path)
}

fn rewritable(path: &Path) -> bool {
    Config::writable(path) && Config::owner(path) != HOME_MANAGER
}

fn takes(bytes: &[u8]) -> bool {
    std::str::from_utf8(bytes).is_ok_and(|text| toml::from_str::<Config>(text).is_ok())
}

/// The kept `<name>.broken-<date>[-n]` copy's path, or `None` when the file loads again and is left as it is.
pub fn start_on_defaults(path: &Path) -> crate::Result<Option<PathBuf>> {
    use std::io::Write;
    let io = |e: std::io::Error| crate::Error::Io(format!("{}: {e}", path.display()));
    let read = std::fs::metadata(path).map_err(io)?;
    let held = std::fs::read(path).map_err(io)?;
    if takes(&held) {
        return Ok(None);
    }
    if !rewritable(path) {
        return Err(crate::Error::Invalid(format!("{} is read-only: it can only be fixed where it is written", path.display())));
    }
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let stem = format!("{name}.broken-{}", chrono::Local::now().format("%Y-%m-%d"));
    let (kept, mut file) = (1..)
        .map(|n| path.with_file_name(if n == 1 { stem.clone() } else { format!("{stem}-{n}") }))
        .find_map(|kept| match std::fs::OpenOptions::new().write(true).create_new(true).open(&kept) {
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => None,
            opened => Some(opened.map(|f| (kept, f))),
        })
        .expect("an unbounded range")
        .map_err(io)?;
    if let Err(e) = file.set_permissions(read.permissions()).and_then(|()| file.write_all(&held)).and_then(|()| file.sync_all()) {
        let _ = std::fs::remove_file(&kept);
        return Err(crate::Error::Io(format!("{}: {e}", kept.display())));
    }
    if let Err(e) = replace(path, defaults_keeping_controller(&held)?.as_bytes(), Some(&read)) {
        let _ = std::fs::remove_file(&kept);
        return Err(crate::Error::Io(format!("{}: {e}", path.display())));
    }
    tracing::info!("{} was broken: kept as {}, started on the defaults", path.display(), kept.display());
    Ok(Some(kept))
}

/// The defaults, with the broken file's `[controller]` as written when that table alone loads: a pad mapped only by it keeps working.
fn defaults_keeping_controller(held: &[u8]) -> crate::Result<String> {
    let mut fresh = document("")?;
    if let Some(controller) = String::from_utf8_lossy(held).parse::<toml_edit::DocumentMut>().ok().and_then(|old| old.get("controller").cloned()) {
        let mut kept = fresh.clone();
        kept["controller"] = controller;
        if toml::from_str::<Config>(&kept.to_string()).is_ok() {
            fresh = kept;
        }
    }
    Ok(fresh.to_string())
}

/// A config.toml the core starts is current: a later start reads it as `SCHEMA`, not as one to migrate.
pub fn document(text: &str) -> crate::Result<toml_edit::DocumentMut> {
    let mut doc: toml_edit::DocumentMut = text.parse().map_err(|e: toml_edit::TomlError| crate::Error::Invalid(e.to_string()))?;
    if text.trim().is_empty() {
        doc["schema"] = toml_edit::value(SCHEMA);
    }
    Ok(doc)
}

/// The dotted key whose value `error` points at in `text`.
fn bad_key(text: &str, error: &toml::de::Error) -> Option<String> {
    fn walk(table: &dyn toml_edit::TableLike, prefix: &str, at: usize) -> Option<String> {
        table.iter().find_map(|(k, item)| {
            let path = if prefix.is_empty() { k.to_string() } else { format!("{prefix}.{k}") };
            let inner = match item {
                toml_edit::Item::ArrayOfTables(tables) => tables.iter().find_map(|t| walk(t, &path, at)),
                _ => item.as_table_like().and_then(|t| walk(t, &path, at)),
            };
            inner.or_else(|| item.span().filter(|s| s.contains(&at)).map(|_| path))
        })
    }
    let at = error.span()?.start;
    walk(toml_edit::Document::parse(text).ok()?.as_table(), "", at)
}

/// None for a key config.toml takes, a field of its own or an entry of one of its maps; else the refusal, naming the closest key.
pub fn unknown_key(key: &str) -> Option<String> {
    use serde_json::Value;
    fn leaves(v: &Value, prefix: &str, out: &mut Vec<String>) {
        match v {
            Value::Object(m) if !m.is_empty() => {
                m.iter().for_each(|(k, v)| leaves(v, &if prefix.is_empty() { k.clone() } else { format!("{prefix}.{k}") }, out))
            }
            _ => out.push(prefix.to_string()),
        }
    }
    let schema = serde_json::to_value(Config::default()).ok()?;
    let parts: Vec<&str> = key.split('.').collect();
    let mut node = &schema;
    for (i, part) in parts.iter().enumerate() {
        match node {
            Value::Object(m) if m.is_empty() => return None,
            Value::Object(m) => match m.get(*part) {
                Some(next) => node = next,
                // [modules.<id>] and [sources.<id>]: each extension's own table.
                None if i == 1 && matches!(parts[0], "modules" | "sources") => return None,
                None => break,
            },
            _ => break,
        }
        if i == parts.len() - 1 {
            return None;
        }
    }
    let mut known = Vec::new();
    leaves(&schema, "", &mut known);
    let closest = known.into_iter().map(|k| (strsim::jaro_winkler(key, &k), k)).max_by(|a, b| a.0.total_cmp(&b.0)).filter(|(score, _)| *score > 0.8);
    Some(match closest {
        Some((_, k)) => format!("unknown key {key}: did you mean {k}?"),
        None => format!("unknown key {key}"),
    })
}

fn owner_under(path: &Path, store: &Path) -> &'static str {
    let linked = std::fs::symlink_metadata(path).is_ok_and(|m| m.file_type().is_symlink());
    if linked && std::fs::canonicalize(path).is_ok_and(|p| p.starts_with(store)) {
        HOME_MANAGER
    } else {
        ""
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // The user's own file, comments and order as they wrote them.
    const SCHEMA_1: &str = "schema = 1\n\n[launch]\nproton = \"proton-ge\" # GE for everything\n\n[modules.controls]\n# set long ago\nshoulders = \"standard\"\nlayout = \"xbox\"\n\n[controller.buttons.xbox-elite]\nnorth = [\"BTN_WEST\"]\n";

    #[test]
    fn schema_1_drops_the_all_games_xbox_layout_once_and_keeps_the_rest_as_written() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("config.toml");
        std::fs::write(&path, SCHEMA_1).unwrap();
        assert!(migrate(&path).unwrap());
        let after = std::fs::read_to_string(&path).unwrap();
        assert_eq!(after, SCHEMA_1.replace("schema = 1", "schema = 2").replace("layout = \"xbox\"\n", ""));
        assert!(!migrate(&path).unwrap(), "once");
        Config::set_key(&path, "modules.controls.layout", "xbox").unwrap();
        assert!(!migrate(&path).unwrap());
        assert_eq!(Config::load_from(&path).unwrap().modules.settings["controls"]["layout"].as_str(), Some("xbox"), "chosen again under schema 2, it stays");

        std::fs::write(&path, "[modules.controls]\nlayout = \"positional\"\n").unwrap();
        assert!(migrate(&path).unwrap(), "no schema is 1");
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "schema = 2\n[modules.controls]\nlayout = \"positional\"\n",
            "A on the right everywhere still means that"
        );

        let fresh = dir.path().join("fresh.toml");
        assert!(!migrate(&fresh).unwrap() && !fresh.exists(), "a missing file stays missing");
        Config::set_key(&fresh, "modules.controls.layout", "xbox").unwrap();
        assert!(!migrate(&fresh).unwrap(), "a file the core started is current");
    }

    #[test]
    fn a_read_only_or_linked_config_is_migrated_only_where_the_core_may_write() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        // `just fresh` with FRESH=hm: home-manager's read-only file.
        let hm = dir.path().join("hm.toml");
        let text = "schema = 1\n[modules.controls]\nlayout = \"xbox\"\n";
        std::fs::write(&hm, text).unwrap();
        std::fs::set_permissions(&hm, std::fs::Permissions::from_mode(0o444)).unwrap();
        assert!(!migrate(&hm).unwrap());
        assert_eq!(std::fs::read_to_string(&hm).unwrap(), text);

        let dotfiles = dir.path().join("dotfiles");
        std::fs::create_dir_all(&dotfiles).unwrap();
        std::fs::write(dotfiles.join("config.toml"), SCHEMA_1).unwrap();
        let linked = dir.path().join("linked.toml");
        std::os::unix::fs::symlink(dotfiles.join("config.toml"), &linked).unwrap();
        assert!(migrate(&linked).unwrap());
        assert!(std::fs::symlink_metadata(&linked).unwrap().file_type().is_symlink(), "the link stays a link");
        assert!(std::fs::read_to_string(dotfiles.join("config.toml")).unwrap().starts_with("schema = 2\n"));
        assert_eq!(std::fs::read_dir(&dotfiles).unwrap().count(), 1, "no temporary file left");
    }

    #[test]
    fn a_config_linked_into_the_store_is_home_managers() {
        let dir = tempfile::tempdir().unwrap();
        let store = dir.path().join("store");
        std::fs::create_dir_all(&store).unwrap();
        std::fs::write(store.join("universe-config.toml"), "schema = 1\n").unwrap();
        let linked = dir.path().join("linked.toml");
        std::os::unix::fs::symlink(store.join("universe-config.toml"), &linked).unwrap();
        let own = dir.path().join("own.toml");
        std::fs::write(&own, "schema = 1\n").unwrap();
        assert_eq!(owner_under(&linked, &store), HOME_MANAGER);
        assert_eq!(owner_under(&own, &store), "", "a file of the user's own, read-only or not");
        assert_eq!(owner_under(&dir.path().join("absent.toml"), &store), "");
    }

    #[test]
    fn defaults_parse_and_override() {
        let c: Config = toml::from_str("[launch]\nproton = \"proton-em\"\n[modules]\nenabled = [\"capture\"]\n[modules.capture]\ncodec = \"hevc\"\n[sources]\nenabled = []\n[sources.gog]\nplatform = \"linux\"\n").unwrap();
        assert_eq!(c.launch.proton, "proton-em");
        assert!(c.launch.esync);
        assert_eq!(c.modules.enabled, vec!["capture"]);
        assert_eq!(c.modules.settings["capture"]["codec"].as_str(), Some("hevc"));
        assert!(c.sources.enabled.is_empty());
        assert_eq!(c.sources.settings["gog"]["platform"].as_str(), Some("linux"));
        assert_eq!(Config::default().sources.enabled, vec!["gog"]);
        assert!(c.paths.games_root.ends_with("/Games"), "{}", c.paths.games_root);
        assert!(c.paths.prefixes_root.ends_with("/prefixes"));
        assert!(c.paths.saves_root.ends_with("/saves"));
        assert_eq!(c.saves, SavesConfig { auto_backup: true, keep: 5 }, "a backup after each session, the last five kept");
        assert!(SavesConfig::validate_keep("0").is_err() && SavesConfig::validate_keep("256").is_err() && SavesConfig::validate_keep("3").is_ok());
    }

    #[test]
    fn nothing_runs_unasked_out_of_the_box() {
        let c = Config::default();
        assert!(c.modules.enabled.is_empty(), "a module is opt-in");
        assert!(!c.launch.mangohud, "the HUD stays hidden until shown");
        assert_eq!(
            (c.launch.dlss_upgrade, c.launch.fsr4_upgrade, c.launch.xess_upgrade),
            (Toggle::Off, Toggle::Off, Toggle::Off),
            "a DLL swap is opt-in, as the vendors ship it"
        );
        assert_eq!(c.launch.gamescope_adaptive_sync, Toggle::Auto);
    }

    #[test]
    fn a_toggle_reads_a_bool_or_a_word_and_writes_the_word() {
        let c: Config = toml::from_str("[launch]\ndlss_upgrade = true\nfsr4_upgrade = \"off\"\nxess_upgrade = \"auto\"\n").unwrap();
        assert_eq!((c.launch.dlss_upgrade, c.launch.fsr4_upgrade, c.launch.xess_upgrade), (Toggle::On, Toggle::Off, Toggle::Auto));
        let text = toml::to_string(&c.launch).unwrap();
        assert!(text.contains("dlss_upgrade = \"on\"\n") && text.contains("fsr4_upgrade = \"off\"\n") && text.contains("xess_upgrade = \"auto\"\n"), "{text}");
        assert!(toml::from_str::<Config>("[launch]\ndlss_upgrade = \"maybe\"\n").is_err());
        assert!(Toggle::On.or(|| false) && !Toggle::Off.or(|| true) && Toggle::Auto.or(|| true));
    }

    #[test]
    fn a_proton_name_finds_the_newest_build_of_its_family() {
        let dir = tempfile::tempdir().unwrap();
        for d in ["GE-Proton9-27", "GE-Proton10-4", "GE-Proton10-12", "proton-cachyos-10.0-20250901", "Proton 10.0", "gecko"] {
            std::fs::create_dir(dir.path().join(d)).unwrap();
        }
        std::fs::write(dir.path().join("GE-Proton11-1"), b"a file, not a build").unwrap();
        let dirs = vec![dir.path().to_path_buf()];
        assert_eq!(newest_of_family(&dirs, "proton-ge").unwrap(), dir.path().join("GE-Proton10-12"), "numbers sort as numbers");
        assert_eq!(newest_of_family(&dirs, "proton-cachyos").unwrap(), dir.path().join("proton-cachyos-10.0-20250901"));
        assert!(newest_of_family(&dirs, "proton-em").is_none());
        assert!(newest_of_family(&dirs, "proton-gecko").is_none(), "a family is followed by its version");
        assert!(newest_of_family(&dirs, "/opt/proton").is_none(), "a path is no family");
    }

    #[test]
    fn a_missing_proton_is_one_umu_downloads() {
        assert_eq!(umu_codename("proton-ge"), Some("GE-Proton"));
        assert_eq!(umu_codename("GE-Proton"), Some("GE-Proton"));
        assert_eq!(umu_codename("proton-cachyos"), None, "no codename: umu's own UMU-Proton");
        assert!(Config::default().proton.is_empty(), "no Proton paths of one machine shipped");
    }

    #[test]
    fn proton_names_list_the_builds_found_and_the_configs() {
        let _env = paths::test_env();
        for d in ["GE-Proton10-4", "wine-ge-8-26"] {
            std::fs::create_dir_all(paths::data_home().join("proton").join(d)).unwrap();
        }
        std::fs::write(paths::data_home().join("proton/GE-Proton10-4/proton"), b"#!/usr/bin/env python3\n").unwrap();
        let mut c = Config::default();
        c.proton.insert("mine".into(), "/opt/mine".into());
        let names = c.proton_names();
        assert!(names.contains(&"GE-Proton10-4".to_string()) && names.contains(&"mine".to_string()), "{names:?}");
        assert!(!names.contains(&"wine-ge-8-26".to_string()), "a Wine build is no Proton");
    }
}
