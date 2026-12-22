use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use crate::paths;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Game {
    pub schema: u32,
    pub id: String,
    pub title: String,
    pub sort_title: String,
    pub platform: String,
    pub release_year: u32,
    pub hidden: bool,
    pub favorite: bool,
    pub tags: Vec<String>,
    /// Set by a store install or an add; empty for an import or a scan, which enter the library unnoticed.
    pub added_at: String,
    pub removed_at: String,
    pub source: Source,
    pub launch: Launch,
    pub desktop: Desktop,
    pub metadata: Metadata,
    #[serde(skip_serializing_if = "Version::is_empty")]
    pub version: Version,
    #[serde(skip_serializing_if = "Saves::is_empty")]
    pub saves: Saves,
    pub modules: BTreeMap<String, toml::Table>,
    /// The game-scope settings of the source it came from, by source id.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub sources: BTreeMap<String, toml::Table>,
    /// The machine's controls while the game runs, by control id (`tdp = "9"`): a Steam Deck's per-game profile.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub system: BTreeMap<String, String>,
    /// Parked data (lutris, repack pins…): kept verbatim so nothing is lost.
    #[serde(flatten)]
    pub extra: BTreeMap<String, toml::Value>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Source {
    pub kind: String,
    /// The store's own id of the game, in the store `kind` names.
    #[serde(alias = "gog_id")]
    pub id: String,
    pub dir: String,
    pub build_id: String,
    pub dlcs: Vec<String>,
    pub lutris_slug: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Launch {
    pub runner: String,
    pub runner_exe: String,
    pub runner_build: String,
    /// For an emulator, the ROM, image or folder.
    pub exe: String,
    pub args: Vec<String>,
    pub working_dir: String,
    pub prefix: String,
    pub proton: String,
    pub arch: String,
    pub esync: Option<bool>,
    pub fsync: Option<bool>,
    pub ntsync: Option<bool>,
    pub wayland: Option<bool>,
    pub hdr: Option<bool>,
    pub discrete_gpu: Option<bool>,
    pub dlss_upgrade: Option<crate::config::Toggle>,
    pub fsr4_upgrade: Option<crate::config::Toggle>,
    pub xess_upgrade: Option<crate::config::Toggle>,
    pub optiscaler: Option<bool>,
    pub debug_log: Option<bool>,
    pub sony_pad: String,
    pub dll_overrides: BTreeMap<String, String>,
    pub env: BTreeMap<String, String>,
    /// Runs the program: `gamemoderun`, `taskset -c 0-7`…, innermost, after gamescope.
    pub wrapper: String,
    pub pre_command: String,
    pub post_command: String,
    pub umu_id: String,
    pub store: String,
    pub mangohud: Option<bool>,
    pub pause_on_home: Option<bool>,
    pub gamescope: Option<bool>,
    pub gamescope_args: String,
    pub gamescope_resolution: String,
    pub gamescope_refresh: String,
    pub gamescope_scaler: String,
    pub gamescope_filter: String,
    pub gamescope_sharpness: Option<u32>,
    pub gamescope_adaptive_sync: Option<crate::config::Toggle>,
    pub fps_limit: String,
    pub options: BTreeMap<String, toml::Value>,
}

#[derive(Default, Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Desktop {
    pub hide_cursor: Option<bool>,
}

#[derive(Default, Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Metadata {
    pub sgdb_id: u64,
    pub gamesdb_id: u64,
    pub steam_appid: u64,
    pub developers: Vec<String>,
    pub publishers: Vec<String>,
    pub genres: Vec<String>,
    pub summary: String,
    pub description: String,
    pub metacritic: u32,
    pub players: u32,
    /// The PlayStation pads Steam's store page lists (`dualsense`, `dualshock`, `none`); empty: no Steam page read yet.
    pub playstation: String,
}

#[derive(Default, Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Version {
    /// Wins over what the files say.
    pub pin: String,
    /// `@<file>` reads that file's version instead of the program's, `@<file>:<regex>` the regex's first group in it; the file is looked for from the program's folder up.
    pub probe: String,
    /// The ROM name's `[0100…]` wins.
    pub switch_title_id: String,
    /// The upstream build taken as the installed one: a Steam build id, a Switch title version.
    pub seen: String,
    /// The installed version when `seen` was taken: another one later means the game was updated to upstream's newest.
    pub seen_installed: String,
    pub r#final: bool,
}

impl Version {
    fn is_empty(&self) -> bool {
        *self == Version::default()
    }
}

#[derive(Default, Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Saves {
    /// ludusavi's title for the game: found once from its store ids and title, or set by hand.
    pub name: String,
}

impl Saves {
    fn is_empty(&self) -> bool {
        self.name.is_empty()
    }
}

impl Default for Game {
    fn default() -> Self {
        Game {
            schema: 1,
            id: String::new(),
            title: String::new(),
            sort_title: String::new(),
            platform: String::new(),
            release_year: 0,
            hidden: false,
            favorite: false,
            tags: vec![],
            added_at: String::new(),
            removed_at: String::new(),
            source: Source::default(),
            launch: Launch::default(),
            desktop: Desktop::default(),
            metadata: Metadata::default(),
            version: Version::default(),
            saves: Saves::default(),
            modules: BTreeMap::new(),
            sources: BTreeMap::new(),
            system: BTreeMap::new(),
            extra: BTreeMap::new(),
        }
    }
}

impl Default for Source {
    fn default() -> Self {
        Source { kind: "manual".into(), id: String::new(), dir: String::new(), build_id: String::new(), dlcs: vec![], lutris_slug: String::new() }
    }
}

impl Default for Launch {
    fn default() -> Self {
        Launch {
            runner: String::new(),
            runner_exe: String::new(),
            runner_build: String::new(),
            exe: String::new(),
            args: vec![],
            working_dir: String::new(),
            prefix: String::new(),
            proton: String::new(),
            arch: "win64".into(),
            esync: None,
            fsync: None,
            ntsync: None,
            wayland: None,
            hdr: None,
            discrete_gpu: None,
            dlss_upgrade: None,
            fsr4_upgrade: None,
            xess_upgrade: None,
            optiscaler: None,
            debug_log: None,
            sony_pad: String::new(),
            dll_overrides: BTreeMap::new(),
            env: BTreeMap::new(),
            wrapper: String::new(),
            pre_command: String::new(),
            post_command: String::new(),
            umu_id: String::new(),
            store: String::new(),
            mangohud: None,
            pause_on_home: None,
            gamescope: None,
            gamescope_args: String::new(),
            gamescope_resolution: String::new(),
            gamescope_refresh: String::new(),
            gamescope_scaler: String::new(),
            gamescope_filter: String::new(),
            gamescope_sharpness: None,
            gamescope_adaptive_sync: None,
            fps_limit: String::new(),
            options: BTreeMap::new(),
        }
    }
}

impl Game {
    pub fn new(title: &str) -> Game {
        Game { id: crate::slug::slug(title), title: title.to_string(), ..Default::default() }
    }

    /// The game is new to the library as of now: HOME lists it first until something is played after it.
    pub fn mark_added(&mut self) {
        self.added_at = chrono::Local::now().to_rfc3339();
        self.removed_at.clear();
        self.hidden = false;
    }

    pub fn imported_from_lutris(&self) -> bool {
        self.extra.contains_key("lutris") || !self.source.lutris_slug.is_empty()
    }

    pub fn dir(&self) -> PathBuf {
        paths::game_dir(&self.id)
    }
    pub fn toml_path(&self) -> PathBuf {
        self.dir().join("game.toml")
    }
    pub fn sessions_path(&self) -> PathBuf {
        self.dir().join("sessions.jsonl")
    }
    pub fn journal_dir(&self) -> PathBuf {
        self.dir().join("journal")
    }
    pub fn media_dir(&self) -> PathBuf {
        self.dir().join("media")
    }
    pub fn picked_dir(&self) -> PathBuf {
        self.media_dir().join("picked")
    }
    pub fn screenshots_dir(&self) -> PathBuf {
        self.dir().join("screenshots")
    }

    pub fn exe_path(&self) -> PathBuf {
        paths::expand(&self.launch.exe)
    }
    pub fn game_root(&self) -> PathBuf {
        if !self.source.dir.is_empty() {
            return paths::expand(&self.source.dir);
        }
        self.exe_path().parent().map(|p| p.to_path_buf()).unwrap_or_default()
    }
    pub fn working_dir(&self) -> PathBuf {
        if !self.launch.working_dir.is_empty() {
            return paths::expand(&self.launch.working_dir);
        }
        // Some titles exit cleanly in 1-2 s when launched from anywhere but the exe's own directory.
        self.exe_path().parent().map(|p| p.to_path_buf()).unwrap_or_default()
    }

    pub fn load(path: &Path) -> crate::Result<Game> {
        let s = std::fs::read_to_string(path)?;
        let mut g: Game = toml::from_str(&s)?;
        if g.id.is_empty() {
            g.id = path.parent().and_then(|p| p.file_name()).map(|s| s.to_string_lossy().into()).unwrap_or_default();
        }
        // A Lutris import before 0.0.13 wrote `lutris` as its kind: Lutris is no store, and the file keeps it until a save.
        if g.source.kind == "lutris" {
            g.source.kind = "manual".into();
            g.extra.entry("lutris".into()).or_insert_with(|| toml::Value::Table(toml::Table::new()));
        }
        Ok(g)
    }

    pub fn save(&self) -> crate::Result<()> {
        std::fs::create_dir_all(self.dir())?;
        let text = toml::to_string_pretty(self).map_err(|e| crate::Error::Invalid(e.to_string()))?;
        atomic_write(&self.toml_path(), text.as_bytes())
    }

    pub fn is_installed(&self) -> bool {
        !self.launch.exe.is_empty() && self.exe_path().exists()
    }

    pub fn runner_id(&self) -> String {
        if self.launch.runner.is_empty() {
            return "proton".into();
        }
        crate::runners::canonical(&self.launch.runner)
    }

    /// Empty for a runner Universe has no spec for.
    pub fn runner_kind(&self) -> &'static str {
        crate::runners::spec(&self.runner_id()).map(|s| s.kind.as_str()).unwrap_or_default()
    }
}

pub fn atomic_write(path: &Path, bytes: &[u8]) -> crate::Result<()> {
    static WRITES: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let n = WRITES.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let tmp = path.with_file_name(format!(".{name}.{}.{n}.tmp", std::process::id()));
    let written = std::fs::write(&tmp, bytes).and_then(|()| std::fs::rename(&tmp, path));
    if written.is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    Ok(written?)
}

fn parse_value(value: &str) -> toml_edit::Value {
    // A well-formed list first: splitting on commas would cut a quoted item that holds one.
    if let Ok(list @ toml_edit::Value::Array(_)) = value.parse::<toml_edit::Value>() {
        return list;
    }
    if let Some(list) = value.strip_prefix('[').and_then(|v| v.strip_suffix(']')) {
        let mut arr = toml_edit::Array::new();
        for item in list.split(',').map(str::trim).filter(|s| !s.is_empty()) {
            arr.push(item.trim_matches('"'));
        }
        return toml_edit::Value::Array(arr);
    }
    if let Ok(b) = value.parse::<bool>() {
        return b.into();
    }
    if let Ok(i) = value.parse::<i64>() {
        return i.into();
    }
    if let Ok(f) = value.parse::<f64>() {
        if value.contains('.') {
            return f.into();
        }
    }
    value.into()
}

/// "" removes the key; lists as "a,b" for known list keys or "[a,b]", `launch.args` as shell words.
pub fn set_dotted(doc: &mut toml_edit::DocumentMut, key: &str, value: &str) -> crate::Result<()> {
    let parts: Vec<&str> = key.split('.').collect();
    if parts.iter().any(|p| p.is_empty()) {
        return Err(crate::Error::Invalid(format!("bad key {key}")));
    }
    let list_keys = ["tags", "dlcs", "enabled", "rom_folders"];
    let mut table: &mut toml_edit::Table = doc.as_table_mut();
    for p in &parts[..parts.len() - 1] {
        if !table.contains_key(p) || !table[p].is_table() {
            let mut t = toml_edit::Table::new();
            t.set_implicit(true);
            table[p] = toml_edit::Item::Table(t);
        }
        table = table[p].as_table_mut().unwrap();
    }
    let last = parts[parts.len() - 1];
    if value.is_empty() {
        table.remove(last);
        return Ok(());
    }
    // [runners.<id>] args is a shell-quoted string, not a list; [modules.<id>] enabled is a bool, only modules.enabled and sources.enabled list.
    let is_list = list_keys.contains(&last) && !key.starts_with("runners.") && (last != "enabled" || key == "modules.enabled" || key == "sources.enabled");
    // A rate is a string that may be a number: `auto` or `60`.
    let is_rate = key.starts_with("launch.")
        && crate::launch_keys::find(last).is_some_and(|k| matches!(k.kind, crate::launch_keys::Kind::Refresh | crate::launch_keys::Kind::Fps));
    // A string map's entry stays text: `launch.env.MANGOHUD = "1"`, not the integer the struct cannot read; `options` are typed by the runner.
    let is_text_map = parts.len() == 3
        && parts[0] == "launch"
        && parts[1] != "options"
        && crate::launch_keys::find(parts[1]).is_some_and(|k| k.kind == crate::launch_keys::Kind::Map);
    // [system] holds text too: a GPU clock is `auto` or `800`.
    let is_system = parts[0] == "system";
    // A build is a version, which `2606` or `2.8` would otherwise turn into a number.
    let is_build = key == "launch.runner_build" || (parts.len() == 3 && parts[0] == "runners" && last == "build");
    let is_store_id = matches!(key, "source.id" | "source.build_id" | "saves.name");
    // `1.2`, a Steam build id or a Switch title id `0100…` would otherwise turn into a number.
    let is_version = parts[0] == "version" && last != "final";
    let is_words = parts.len() == 2 && parts[0] == "launch" && crate::launch_keys::find(last).is_some_and(|k| k.kind == crate::launch_keys::Kind::Words);
    let v = if is_words {
        let words = shell_words::split(value).map_err(|e| crate::Error::Invalid(format!("{key}: {e}")))?;
        toml_edit::Value::Array(words.into_iter().collect())
    } else if is_list && !value.starts_with('[') {
        parse_value(&format!("[{value}]"))
    } else if is_rate || is_text_map || is_system || is_build || is_store_id || is_version {
        value.into()
    } else {
        parse_value(value)
    };
    table[last] = toml_edit::value(v);
    Ok(())
}

pub fn set_key(game_toml: &Path, key: &str, value: &str) -> crate::Result<Game> {
    let text = std::fs::read_to_string(game_toml)?;
    let mut doc: toml_edit::DocumentMut = text.parse().map_err(|e: toml_edit::TomlError| crate::Error::Invalid(e.to_string()))?;
    let top = key.split('.').next().unwrap_or("");
    let allowed = [
        "title",
        "sort_title",
        "platform",
        "release_year",
        "hidden",
        "favorite",
        "tags",
        "source",
        "launch",
        "desktop",
        "metadata",
        "version",
        "saves",
        "modules",
        "sources",
        "system",
    ];
    if !allowed.contains(&top) {
        return Err(crate::Error::Invalid(format!("unknown key {key}")));
    }
    // A game.toml from before the rename holds `gog_id`: next to `id` it would no longer parse.
    let key = if key == "source.gog_id" { "source.id" } else { key };
    if key == "source.id" {
        if let Some(source) = doc.get_mut("source").and_then(|s| s.as_table_like_mut()) {
            source.remove("gog_id");
        }
    }
    set_dotted(&mut doc, key, value)?;
    let g: Game = toml::from_str(&doc.to_string())?;
    atomic_write(game_toml, doc.to_string().as_bytes())?;
    Ok(g)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = r#"
schema = 1
id = "the-technomancer"
title = "The Technomancer"
platform = "windows"
release_year = 2016

[source]
kind = "gog"
gog_id = "1972906591"
dir = "/mnt/games/PC/The Technomancer"
build_id = "52654527801265271"

[launch]
exe = "/mnt/games/PC/The Technomancer/TheTechnomancer.exe"
prefix = "/mnt/games/gog/the-technomancer"
proton = "proton-ge"
env = { WINE_CPU_TOPOLOGY = "4:0,1,2,3" }
mangohud = true

[desktop]
hide_cursor = true

[modules.capture]
enabled = true
cursor = false

[lutris]
configpath = "the-technomancer-1780794348"
"#;

    #[test]
    fn parses_plan_sample() {
        let g: Game = toml::from_str(SAMPLE).unwrap();
        assert_eq!(g.id, "the-technomancer");
        assert_eq!(g.source.kind, "gog");
        assert_eq!(g.launch.env["WINE_CPU_TOPOLOGY"], "4:0,1,2,3");
        assert_eq!(g.launch.mangohud, Some(true));
        assert_eq!(g.launch.esync, None);
        assert_eq!(g.modules["capture"]["cursor"].as_bool(), Some(false));
        assert!(g.extra.contains_key("lutris"));
        let back = toml::to_string_pretty(&g).unwrap();
        let g2: Game = toml::from_str(&back).unwrap();
        assert_eq!(g, g2);
    }

    #[test]
    fn set_dotted_edits() {
        let mut doc: toml_edit::DocumentMut = SAMPLE.parse().unwrap();
        set_dotted(&mut doc, "launch.proton", "proton-em").unwrap();
        set_dotted(&mut doc, "modules.capture.cursor", "true").unwrap();
        set_dotted(&mut doc, "modules.capture.enabled", "false").unwrap();
        set_dotted(&mut doc, "tags", "rpg,indie").unwrap();
        set_dotted(&mut doc, "launch.env.FOO", "bar").unwrap();
        set_dotted(&mut doc, "launch.env.MANGOHUD", "1").unwrap();
        set_dotted(&mut doc, "launch.env.DXVK_ASYNC", "true").unwrap();
        set_dotted(&mut doc, "launch.dll_overrides.d3d11", "n,b").unwrap();
        set_dotted(&mut doc, "launch.mangohud", "").unwrap();
        set_dotted(&mut doc, "launch.fps_limit", "45").unwrap();
        set_dotted(&mut doc, "launch.gamescope_refresh", "30").unwrap();
        let g: Game = toml::from_str(&doc.to_string()).unwrap();
        assert_eq!((g.launch.fps_limit.as_str(), g.launch.gamescope_refresh.as_str()), ("45", "30"), "a rate typed as a number stays the string field it is");
        assert_eq!(g.launch.proton, "proton-em");
        assert_eq!(g.modules["capture"]["cursor"].as_bool(), Some(true));
        assert_eq!(g.modules["capture"]["enabled"].as_bool(), Some(false));
        assert_eq!(g.tags, vec!["rpg", "indie"]);
        assert_eq!(g.launch.env["FOO"], "bar");
        assert_eq!(
            (g.launch.env["MANGOHUD"].as_str(), g.launch.env["DXVK_ASYNC"].as_str(), g.launch.dll_overrides["d3d11"].as_str()),
            ("1", "true", "n,b"),
            "a map's entry is text whatever it looks like"
        );
        assert_eq!(g.launch.mangohud, None);
        assert_eq!(g.source.id, "1972906591", "`gog_id` reads as the store's id");
        assert!(doc.to_string().contains("gog_id = \"1972906591\""));
        set_dotted(&mut doc, "runners.dolphin.args", "--config Dolphin.Display.Fullscreen=True").unwrap();
        assert_eq!(doc["runners"]["dolphin"]["args"].as_str(), Some("--config Dolphin.Display.Fullscreen=True"));
        let dir = tempfile::tempdir().unwrap();
        let p = dir.path().join("game.toml");
        std::fs::write(&p, "title = \"F-Zero GX\"\n\n[launch]\nrunner = \"dolphin\"\n\n[launch.options]\nbatch = true\n").unwrap();
        set_key(&p, "launch.options.batch", "false").unwrap();
        assert_eq!(Game::load(&p).unwrap().launch.options["batch"].as_bool(), Some(false));

        std::fs::write(&p, SAMPLE).unwrap();
        assert_eq!(set_key(&p, "source.id", "42").unwrap().source.id, "42", "the old key goes, or both would clash");
        assert_eq!(set_key(&p, "source.gog_id", "43").unwrap().source.id, "43");
        let text = std::fs::read_to_string(&p).unwrap();
        assert!(!text.contains("gog_id") && text.contains("id = \"43\""), "{text}");

        set_key(&p, "version.pin", "1.2").unwrap();
        set_key(&p, "version.seen", "24129078").unwrap();
        let g = set_key(&p, "version.switch_title_id", "0100000000010000").unwrap();
        assert_eq!(
            (g.version.pin.as_str(), g.version.seen.as_str(), g.version.switch_title_id.as_str()),
            ("1.2", "24129078", "0100000000010000"),
            "a version stays text"
        );
        assert!(set_key(&p, "version.final", "true").unwrap().version.r#final);
    }

    #[test]
    fn runner_id_canonical_or_proton() {
        let g: Game = toml::from_str(SAMPLE).unwrap();
        assert_eq!(g.runner_id(), "proton");
        let set: Game = toml::from_str("id = \"x\"\n[launch]\nrunner = \"citra\"\n").unwrap();
        assert_eq!(set.runner_id(), "azahar");
        assert_eq!(Game::new("n").runner_id(), "proton");
    }

    #[test]
    fn writers_racing_on_one_file_each_land_whole() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("achievements.json");
        let writers: Vec<_> = (0..8)
            .map(|w| {
                let path = path.clone();
                std::thread::spawn(move || (0..200).try_for_each(|_| atomic_write(&path, format!("writer {w}").repeat(64).as_bytes())))
            })
            .collect();
        for w in writers {
            w.join().unwrap().expect("no writer loses its file to another's rename");
        }
        let text = std::fs::read_to_string(&path).unwrap();
        assert!((0..8).any(|w| text == format!("writer {w}").repeat(64)), "one write, whole");
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1, "no tmp file left behind");
    }
}
