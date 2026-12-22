//! Games under the folders the emulators themselves are configured with.
use std::collections::{BTreeSet, HashSet};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};

use serde::Serialize;

use crate::config::Config;
use crate::game::Game;
use crate::paths;
use crate::runners::{self, Kind, RunnerSpec};

/// Folder names that hold an emulator's patches, saves and system files rather than games, at any depth.
const NOT_GAMES: &[&str] = &["updates", "dlc", "mods", "firmware", "amiibo", "backups", "downloads", "prefixes", "saves", "textures", "shaders"];
/// Eden and the forks sharing its CLI keep `qt-config.ini` under their own name.
pub const EDEN_CONFIGS: &[&str] = &["eden", "citron", "sudachi", "suyu", "yuzu"];
/// Azahar moves `lime3ds-emu` and `citra-emu` into `azahar-emu` on its first start.
const AZAHAR_CONFIGS: &[&str] = &["azahar-emu", "lime3ds-emu", "citra-emu"];
/// Eden's and Azahar's virtual entries in `Paths\gamedirs`.
const VIRTUAL_DIRS: &[&str] = &["SDMC", "UserNAND", "SysNAND", "INSTALLED", "SYSTEM"];
/// A `.bin` / `.img` / `.raw` beside one of these is a track of it, not a game.
const CUE_SHEETS: &[&str] = &["cue", "gdi", "m3u"];
const TRACKS: &[&str] = &["bin", "img", "raw"];

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct Folder {
    pub runner: String,
    pub dir: String,
    pub recursive: bool,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct Found {
    pub id: String,
    pub title: String,
    pub runner: String,
    pub path: String,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct Skipped {
    pub path: String,
    pub reason: String,
}

/// `imported`: what `import` adds, or added; `skipped`: files it left out and why (a title already in the library under another file, a twin).
#[derive(Debug, Clone, Default, Serialize)]
pub struct Report {
    pub folders: Vec<Folder>,
    pub imported: Vec<Found>,
    pub skipped: Vec<Skipped>,
    pub applied: bool,
}

/// The folders each installed emulator lists in its own configuration.
pub fn folders(config: &Config) -> Vec<Folder> {
    folders_under(config, &paths::xdg("XDG_CONFIG_HOME", ".config"), &paths::xdg("XDG_DATA_HOME", ".local/share"))
}

/// One folder of the user's, for every installed emulator.
fn picked(config: &Config, dir: &Path) -> impl Iterator<Item = Folder> {
    let dir: String = dir.to_string_lossy().into();
    let installed: Vec<_> = runners::RUNNERS.iter().filter(|s| s.kind == Kind::Emulator && !runners::locate(s, config).program.is_empty()).collect();
    installed.into_iter().map(move |s| Folder { runner: s.id.into(), dir: dir.clone(), recursive: true })
}

fn folders_under(config: &Config, cfg: &Path, data: &Path) -> Vec<Folder> {
    let mut out = Vec::new();
    for spec in runners::RUNNERS.iter().filter(|s| s.kind == Kind::Emulator) {
        let program = runners::locate(spec, config).program;
        if program.is_empty() {
            continue;
        }
        let dirs: Vec<(PathBuf, bool)> = match spec.id {
            "eden" => qt_config(cfg, EDEN_CONFIGS).map(|p| qt_gamedirs(&p)).unwrap_or_default(),
            "azahar" => qt_config(cfg, AZAHAR_CONFIGS).map(|p| qt_gamedirs(&p)).unwrap_or_default(),
            "dolphin" => dolphin_paths(&cfg.join("dolphin-emu/Dolphin.ini")),
            "ryujinx" => json_dirs(&cfg.join("Ryujinx/Config.json"), "game_dirs").into_iter().map(|d| (d, true)).collect(),
            "rpcs3" => rpcs3_dirs(&cfg.join("rpcs3")),
            "pcsx2" => ini_game_list(&cfg.join("PCSX2/inis/PCSX2.ini")),
            "duckstation" => {
                ini_game_list(&data.join("duckstation/settings.ini")).into_iter().chain(ini_game_list(&cfg.join("duckstation/settings.ini"))).collect()
            }
            "cemu" => xml_entries(&cfg.join("Cemu/settings.xml"), "GamePaths").into_iter().map(|d| (d, true)).collect(),
            "shadps4" => toml_dirs(&cfg.join("shadPS4/config.toml"), "GUI", "installDirs").into_iter().map(|d| (d, false)).collect(),
            "kytyps5" => kyty_dirs(&cfg.join("Kyty/Kyty.ini")).into_iter().map(|d| (d, true)).collect(),
            "sharpemu" => runners::home(spec, Path::new(&program), data)
                .map(|home| json_dirs(&home.dir.join("gui-settings.json"), "GameFolders"))
                .unwrap_or_default()
                .into_iter()
                .map(|d| (d, true))
                .collect(),
            "flycast" => ini_value(&cfg.join("flycast/emu.cfg"), "config", "Dreamcast.ContentPath")
                .map(|v| v.split(';').filter(|s| !s.trim().is_empty()).map(|s| (PathBuf::from(s.trim()), true)).collect())
                .unwrap_or_default(),
            _ => Vec::new(),
        };
        let mut seen = BTreeSet::new();
        for (dir, recursive) in dirs {
            let dir = paths::expand(&dir.to_string_lossy());
            if dir.is_dir() && seen.insert(dir.clone()) {
                out.push(Folder { runner: spec.id.into(), dir: dir.to_string_lossy().into(), recursive });
            }
        }
    }
    for dir in config.paths.rom_folders.iter().map(|d| paths::expand(d)).filter(|d| d.is_dir()) {
        out.extend(picked(config, &dir));
    }
    out
}

/// The games under the folders that are not in the library yet: `existing` is every game's file. A file is offered
/// to the first runner whose folder holds it; a title already taken by another file is skipped, and so is a twin.
pub fn scan(config: &Config, existing: &[PathBuf]) -> Report {
    scan_under(config, existing, &paths::xdg("XDG_CONFIG_HOME", ".config"), &paths::xdg("XDG_DATA_HOME", ".local/share"))
}

fn scan_under(config: &Config, existing: &[PathBuf], cfg: &Path, data: &Path) -> Report {
    read_folders(folders_under(config, cfg, data), existing)
}

/// The games of every installed emulator under one folder the user points at, as the emulators' own lists are read.
pub fn scan_dir(config: &Config, existing: &[PathBuf], dir: &Path) -> Report {
    read_folders(picked(config, dir).collect(), existing)
}

fn read_folders(folders: Vec<Folder>, existing: &[PathBuf]) -> Report {
    let mut known: HashSet<FileKey> = existing.iter().filter_map(|p| FileKey::of(p)).collect();
    let mut report = Report { folders: folders.clone(), ..Default::default() };
    let mut titles: std::collections::BTreeMap<String, String> = std::collections::BTreeMap::new();
    for folder in &folders {
        let Some(spec) = runners::spec(&folder.runner) else { continue };
        let mut games = Vec::new();
        collect(spec, Path::new(&folder.dir), folder.recursive, &mut games);
        // A plain name first: the base game before its tagged update or patch of the same title.
        games.sort_by_cached_key(|p| (tagged(p), p.clone()));
        for path in games {
            let Some(key) = FileKey::of(&path) else { continue };
            if !known.insert(key) {
                continue;
            }
            let title = title_for(spec, &path);
            let g = Game::new(&title);
            let shown = path.to_string_lossy().to_string();
            if g.id.is_empty() || title.is_empty() {
                report.skipped.push(Skipped { path: shown, reason: "no title could be made from the name".into() });
            } else if g.toml_path().exists() {
                report.skipped.push(Skipped { path: shown, reason: format!("{} is already in the library under another file", g.id) });
            } else if let Some(first) = titles.get(&g.id) {
                report.skipped.push(Skipped { path: shown, reason: format!("same title as {first}") });
            } else {
                titles.insert(g.id.clone(), shown.clone());
                report.imported.push(Found { id: g.id, title, runner: spec.id.into(), path: shown });
            }
        }
    }
    report
}

/// Device and inode: the same file under a bind mount or a symlink counts once.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
struct FileKey(u64, u64);

impl FileKey {
    fn of(p: &Path) -> Option<FileKey> {
        let m = std::fs::metadata(p).ok()?;
        Some(FileKey(m.dev(), m.ino()))
    }
}

fn tagged(p: &Path) -> bool {
    let stem = p.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    crate::core::title_of(p) != stem
}

fn skipped_dir(name: &str) -> bool {
    name.starts_with('.') || NOT_GAMES.contains(&name.to_ascii_lowercase().as_str())
}

fn extension(p: &Path) -> String {
    p.extension().map(|e| e.to_string_lossy().to_ascii_lowercase()).unwrap_or_default()
}

fn entries(dir: &Path) -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = std::fs::read_dir(dir).map(|rd| rd.flatten().map(|e| e.path()).collect()).unwrap_or_default();
    v.sort();
    v
}

/// The game files of `spec` under `dir`: folder games for RPCS3, the PlayStation 4 and 5 and Cemu's `code/*.rpx`, files by extension otherwise.
fn collect(spec: &RunnerSpec, dir: &Path, recursive: bool, out: &mut Vec<PathBuf>) {
    match spec.id {
        "rpcs3" => {
            if let Some(eboot) = ps3_eboot(dir) {
                out.push(eboot);
                return;
            }
            for sub in entries(dir).into_iter().filter(|p| p.is_dir()) {
                if let Some(eboot) = ps3_eboot(&sub) {
                    out.push(eboot);
                }
            }
        }
        "shadps4" => {
            for sub in entries(dir).into_iter().filter(|p| p.is_dir() && !patch_dir(p)) {
                if sub.join("eboot.bin").is_file() && sub.join("sce_sys/param.sfo").is_file() {
                    out.push(sub.join("eboot.bin"));
                }
            }
        }
        "kytyps5" | "sharpemu" => ps5_dumps(dir, out),
        _ => collect_files(spec, dir, recursive, out),
    }
}

fn collect_files(spec: &RunnerSpec, dir: &Path, recursive: bool, out: &mut Vec<PathBuf>) {
    let items = entries(dir);
    let has_sheet = items.iter().any(|p| p.is_file() && CUE_SHEETS.contains(&extension(p).as_str()));
    for p in items {
        let name = p.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
        if p.is_dir() {
            if recursive && !skipped_dir(&name) {
                collect_files(spec, &p, true, out);
            }
            continue;
        }
        let ext = extension(&p);
        if !spec.extensions.contains(&ext.as_str()) || (has_sheet && TRACKS.contains(&ext.as_str())) {
            continue;
        }
        // A Wii U title is its code/*.rpx; an .rpx elsewhere is a system title or a tool.
        if spec.id == "cemu" && ext == "rpx" && dir.file_name().is_none_or(|n| n != "code") {
            continue;
        }
        out.push(p);
    }
}

/// A PlayStation 4 or 5 update or patch dumped beside its game: `CUSA00001-UPDATE`.
fn patch_dir(dir: &Path) -> bool {
    let name = dir.file_name().map(|n| n.to_string_lossy().to_ascii_uppercase()).unwrap_or_default();
    name.ends_with("-UPDATE") || name.ends_with("-PATCH")
}

/// PlayStation 5 dumps at any depth, as Kyty walks them: a folder holding `eboot.bin` (a game only with `sce_sys/param.json`), whose
/// own folders are the game's, and `.zar` archives.
fn ps5_dumps(dir: &Path, out: &mut Vec<PathBuf>) {
    if dir.join("eboot.bin").is_file() {
        if dir.join("sce_sys/param.json").is_file() && !patch_dir(dir) {
            out.push(dir.join("eboot.bin"));
        }
        return;
    }
    for p in entries(dir) {
        let name = p.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
        if p.is_dir() && !p.is_symlink() && !skipped_dir(&name) {
            ps5_dumps(&p, out);
        } else if p.is_file() && extension(&p) == "zar" {
            out.push(p);
        }
    }
}

fn ps3_eboot(dir: &Path) -> Option<PathBuf> {
    [dir.join("PS3_GAME/USRDIR/EBOOT.BIN"), dir.join("USRDIR/EBOOT.BIN")].into_iter().find(|p| p.is_file())
}

fn title_for(spec: &RunnerSpec, path: &Path) -> String {
    let named = match spec.id {
        "rpcs3" => path.parent().and_then(|p| p.parent()).and_then(|p| {
            sfo_title(&p.join("PARAM.SFO")).or_else(|| {
                let root = if p.file_name().is_some_and(|n| n == "PS3_GAME") { p.parent()? } else { p };
                Some(crate::core::title_of(root))
            })
        }),
        "shadps4" => path.parent().and_then(|p| sfo_title(&p.join("sce_sys/param.sfo")).or_else(|| Some(crate::core::title_of(p)))),
        "kytyps5" | "sharpemu" if extension(path) == "bin" => path
            .parent()
            .map(|p| ps5_param(&p.join("sce_sys/param.json")).map(|(title, _)| title).filter(|t| !t.is_empty()).unwrap_or_else(|| crate::core::title_of(p))),
        "cemu" if extension(path) == "rpx" => path.parent().and_then(|p| p.parent()).and_then(|title| {
            xml_text(&std::fs::read_to_string(title.join("meta/meta.xml")).unwrap_or_default(), "longname_en")
                .map(|s| s.split_whitespace().collect::<Vec<_>>().join(" "))
                .filter(|s| !s.is_empty())
                .or_else(|| Some(crate::core::title_of(title)))
        }),
        _ => None,
    };
    named.unwrap_or_else(|| crate::core::title_of(path))
}

fn sfo_title(path: &Path) -> Option<String> {
    sfo_value(path, "TITLE").map(|s| s.split_whitespace().collect::<Vec<_>>().join(" ")).filter(|s| !s.is_empty())
}

/// A text entry of a PARAM.SFO (PS3 and PS4 alike), `TITLE` or `TITLE_ID`: a key table, a data table and an index of `(key, format, len, max, data)` entries.
pub(crate) fn sfo_value(path: &Path, wanted: &str) -> Option<String> {
    let b = std::fs::read(path).ok()?;
    let u32_at = |o: usize| b.get(o..o + 4).map(|x| u32::from_le_bytes([x[0], x[1], x[2], x[3]]) as usize);
    let u16_at = |o: usize| b.get(o..o + 2).map(|x| u16::from_le_bytes([x[0], x[1]]) as usize);
    if b.get(0..4) != Some(b"\0PSF") {
        return None;
    }
    let (keys, data, n) = (u32_at(8)?, u32_at(12)?, u32_at(16)?);
    for i in 0..n.min(64) {
        let e = 20 + i * 16;
        let (key_off, len, data_off) = (u16_at(e)?, u32_at(e + 4)?, u32_at(e + 12)?);
        let key = b.get(keys + key_off..)?.split(|c| *c == 0).next()?;
        if key == wanted.as_bytes() {
            let raw = b.get(data + data_off..data + data_off + len)?;
            let s = String::from_utf8_lossy(raw.split(|c| *c == 0).next()?).trim().to_string();
            return if s.is_empty() { None } else { Some(s) };
        }
    }
    None
}

/// A PlayStation 5 `sce_sys/param.json`'s title (the default language's, else en-US's, else any) and title id (else the one inside
/// `contentId`), as Kyty reads them.
pub(crate) fn ps5_param(path: &Path) -> Option<(String, String)> {
    let v: serde_json::Value = serde_json::from_str(&read(path)).ok()?;
    let text = |v: &serde_json::Value, k: &str| v.get(k).and_then(|x| x.as_str()).map(str::trim).filter(|s| !s.is_empty()).map(String::from);
    let title = v
        .get("localizedParameters")
        .and_then(|l| {
            let default = text(l, "defaultLanguage").unwrap_or_default();
            let named = [default.as_str(), "en-US"].into_iter().find_map(|lang| l.get(lang).and_then(|t| text(t, "titleName")));
            named.or_else(|| l.as_object()?.values().find_map(|t| text(t, "titleName")))
        })
        .map(|t| t.split_whitespace().collect::<Vec<_>>().join(" "))
        .unwrap_or_default();
    let content_id = |c: String| (c.is_ascii() && c.len() == 36 && &c[6..7] == "-" && &c[16..17] == "_").then(|| c[7..16].to_string());
    let id = text(&v, "titleId").or_else(|| text(&v, "contentId").and_then(content_id)).unwrap_or_default();
    Some((title, id))
}

pub(crate) fn read(path: &Path) -> String {
    std::fs::read_to_string(path).unwrap_or_default()
}

/// A Qt `.ini`'s `[section]` `key=value` pairs, the values unquoted.
fn ini_pairs(text: &str) -> Vec<(String, String, String)> {
    ini_raw_pairs(text).into_iter().map(|(s, k, v)| (s, k, v.strip_prefix('"').and_then(|v| v.strip_suffix('"')).unwrap_or(&v).to_string())).collect()
}

fn ini_raw_pairs(text: &str) -> Vec<(String, String, String)> {
    let mut section = String::new();
    let mut out = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if let Some(name) = line.strip_prefix('[').and_then(|l| l.strip_suffix(']')) {
            section = name.replace("%20", " ");
        } else if let Some((k, v)) = line.split_once('=') {
            out.push((section.clone(), k.trim().to_string(), v.trim().to_string()));
        }
    }
    out
}

/// A QSettings string list as its `.ini` writes it: `/a, "/b, c"`, `\"` and `\xHHHH` escaped, `@Invalid()` for none.
fn qt_string_list(raw: &str) -> Vec<String> {
    if raw == "@Invalid()" {
        return Vec::new();
    }
    let (mut out, mut item, mut quoted) = (Vec::new(), String::new(), false);
    let mut chars = raw.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '"' => quoted = !quoted,
            ',' if !quoted => out.push(std::mem::take(&mut item)),
            '\\' => match chars.next() {
                Some('x') => {
                    let mut code = 0u32;
                    while let Some(d) = chars.peek().and_then(|d| d.to_digit(16)) {
                        code = code.saturating_mul(16).saturating_add(d);
                        chars.next();
                    }
                    item.extend(char::from_u32(code));
                }
                Some(other) => item.push(other),
                None => {}
            },
            c => item.push(c),
        }
    }
    out.push(item);
    out.into_iter().map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).collect()
}

/// Kyty's `[Launcher] game_dirs`, else the single `game_dir` it wrote before.
fn kyty_dirs(path: &Path) -> Vec<PathBuf> {
    let pairs = ini_raw_pairs(&read(path));
    let list = |key: &str| pairs.iter().find(|(s, k, _)| s == "Launcher" && k == key).map(|(_, _, v)| qt_string_list(v)).unwrap_or_default();
    let dirs = list("game_dirs");
    let dirs = if dirs.is_empty() { list("game_dir") } else { dirs };
    dirs.into_iter().map(PathBuf::from).collect()
}

pub(crate) fn ini_value(path: &Path, section: &str, key: &str) -> Option<String> {
    ini_pairs(&read(path)).into_iter().find(|(s, k, _)| s == section && k == key).map(|(_, _, v)| v)
}

/// The first `<config home>/<name>/qt-config.ini` that exists.
pub(crate) fn qt_config(cfg: &Path, names: &[&str]) -> Option<PathBuf> {
    names.iter().map(|n| cfg.join(n).join("qt-config.ini")).find(|p| p.is_file())
}

/// yuzu's `[UI] Paths\gamedirs\N\path` with its `deep_scan`.
fn qt_gamedirs(path: &Path) -> Vec<(PathBuf, bool)> {
    let pairs = ini_pairs(&read(path));
    let mut out = Vec::new();
    for (s, k, v) in &pairs {
        if s != "UI" || !k.starts_with("Paths\\gamedirs\\") || !k.ends_with("\\path") || VIRTUAL_DIRS.contains(&v.as_str()) {
            continue;
        }
        let deep_key = k.replace("\\path", "\\deep_scan");
        let deep = pairs.iter().find(|(s, kk, _)| s == "UI" && *kk == deep_key).map(|(_, _, v)| v == "true").unwrap_or(false);
        out.push((PathBuf::from(v), deep));
    }
    out
}

/// Dolphin's `[General] ISOPathN`, all recursive when `RecursiveISOPaths` is.
fn dolphin_paths(path: &Path) -> Vec<(PathBuf, bool)> {
    let pairs = ini_pairs(&read(path));
    let recursive = pairs.iter().any(|(s, k, v)| s == "General" && k == "RecursiveISOPaths" && v.eq_ignore_ascii_case("true"));
    pairs
        .iter()
        .filter(|(s, k, _)| s == "General" && k.starts_with("ISOPath") && k[7..].chars().all(|c| c.is_ascii_digit()) && k.len() > 7)
        .map(|(_, _, v)| (PathBuf::from(v), recursive))
        .collect()
}

/// PCSX2's and DuckStation's `[GameList]`: `RecursivePaths` and `Paths`, one line per folder.
fn ini_game_list(path: &Path) -> Vec<(PathBuf, bool)> {
    ini_pairs(&read(path))
        .into_iter()
        .filter(|(s, k, _)| s == "GameList" && (k == "RecursivePaths" || k == "Paths"))
        .map(|(_, k, v)| (PathBuf::from(v), k == "RecursivePaths"))
        .collect()
}

fn json_dirs(path: &Path, key: &str) -> Vec<PathBuf> {
    serde_json::from_str::<serde_json::Value>(&read(path))
        .ok()
        .and_then(|v| v.get(key).and_then(|a| a.as_array()).cloned())
        .unwrap_or_default()
        .iter()
        .filter_map(|v| v.as_str().map(PathBuf::from))
        .collect()
}

fn toml_dirs(path: &Path, table: &str, key: &str) -> Vec<PathBuf> {
    read(path)
        .parse::<toml::Table>()
        .ok()
        .and_then(|t| t.get(table)?.get(key)?.as_array().cloned())
        .unwrap_or_default()
        .iter()
        .filter_map(|v| v.as_str().map(PathBuf::from))
        .collect()
}

pub(crate) fn xml_text(text: &str, tag: &str) -> Option<String> {
    let open = format!("<{tag}");
    let start = text.find(&open)?;
    let body = &text[start + open.len()..];
    let body = &body[body.find('>')? + 1..];
    let end = body.find(&format!("</{tag}>"))?;
    Some(body[..end].replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">").replace("&apos;", "'").replace("&quot;", "\""))
}

/// Cemu's `<GamePaths><Entry>…</Entry></GamePaths>`.
fn xml_entries(path: &Path, tag: &str) -> Vec<PathBuf> {
    let Some(block) = xml_text(&read(path), tag) else { return Vec::new() };
    let mut out = Vec::new();
    let mut rest = block.as_str();
    while let Some(entry) = xml_text(rest, "Entry") {
        out.push(PathBuf::from(entry.trim()));
        let Some(end) = rest.find("</Entry>") else { break };
        rest = &rest[end + "</Entry>".len()..];
    }
    out
}

/// RPCS3's `games.yml` (`SERIAL: folder`, disc games added to it) and the HDD games under `dev_hdd0/game`.
fn rpcs3_dirs(rpcs3: &Path) -> Vec<(PathBuf, bool)> {
    let mut out: Vec<(PathBuf, bool)> = read(&rpcs3.join("games.yml"))
        .lines()
        .filter_map(|l| l.split_once(": "))
        .map(|(_, dir)| (PathBuf::from(dir.trim().trim_end_matches('/')), false))
        .collect();
    let hdd = rpcs3.join("dev_hdd0/game");
    if hdd.is_dir() {
        out.push((hdd, false));
    }
    out
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    fn touch(p: &Path) {
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(p, b"").unwrap();
    }

    fn sfo(title: &str) -> Vec<u8> {
        sfo_of(&[("TITLE", title)])
    }

    /// A PARAM.SFO holding `entries`, text values each.
    pub(crate) fn sfo_of(entries: &[(&str, &str)]) -> Vec<u8> {
        let (mut keys, mut data, mut index) = (Vec::new(), Vec::new(), Vec::new());
        for (key, value) in entries {
            let value = format!("{value}\0").into_bytes();
            index.extend_from_slice(&(keys.len() as u16).to_le_bytes());
            index.extend_from_slice(&0x0204u16.to_le_bytes());
            index.extend_from_slice(&(value.len() as u32).to_le_bytes());
            index.extend_from_slice(&(value.len() as u32).to_le_bytes());
            index.extend_from_slice(&(data.len() as u32).to_le_bytes());
            keys.extend_from_slice(key.as_bytes());
            keys.push(0);
            data.extend_from_slice(&value);
        }
        let keys_at = 20 + index.len();
        let data_at = keys_at + keys.len();
        let mut b = Vec::new();
        b.extend_from_slice(b"\0PSF");
        b.extend_from_slice(&0x0101u32.to_le_bytes());
        b.extend_from_slice(&(keys_at as u32).to_le_bytes());
        b.extend_from_slice(&(data_at as u32).to_le_bytes());
        b.extend_from_slice(&(entries.len() as u32).to_le_bytes());
        b.extend_from_slice(&index);
        b.extend_from_slice(&keys);
        b.extend_from_slice(&data);
        b
    }

    #[test]
    fn qt_gamedirs_skip_the_virtual_ones_and_read_deep_scan() {
        let dir = tempfile::tempdir().unwrap();
        let ini = dir.path().join("qt-config.ini");
        std::fs::write(
            &ini,
            "[UI]\nPaths\\gamedirs\\1\\path=SDMC\nPaths\\gamedirs\\2\\path=/roms/switch\nPaths\\gamedirs\\2\\deep_scan=false\nPaths\\gamedirs\\3\\path=/roms/deep\nPaths\\gamedirs\\3\\deep_scan=true\n",
        )
        .unwrap();
        assert_eq!(qt_gamedirs(&ini), vec![(PathBuf::from("/roms/switch"), false), (PathBuf::from("/roms/deep"), true)]);
        assert_eq!(qt_config(dir.path(), &["missing"]), None);
    }

    #[test]
    fn azahar_reads_azahar_emu_over_a_leftover_citra_emu() {
        let dir = tempfile::tempdir().unwrap();
        for name in ["citra-emu", "azahar-emu"] {
            std::fs::create_dir(dir.path().join(name)).unwrap();
            std::fs::write(dir.path().join(name).join("qt-config.ini"), "").unwrap();
        }
        assert_eq!(qt_config(dir.path(), AZAHAR_CONFIGS), Some(dir.path().join("azahar-emu/qt-config.ini")));
    }

    #[test]
    fn the_emulators_own_folder_lists() {
        let dir = tempfile::tempdir().unwrap();
        let d = dir.path();
        std::fs::write(d.join("Dolphin.ini"), "[General]\nISOPath0 = /roms/wii\nISOPaths = 2\nISOPath1 = /roms/gc\nRecursiveISOPaths = True\n").unwrap();
        assert_eq!(dolphin_paths(&d.join("Dolphin.ini")), vec![(PathBuf::from("/roms/wii"), true), (PathBuf::from("/roms/gc"), true)]);
        std::fs::write(d.join("PCSX2.ini"), "[GameList]\nRecursivePaths = /roms/ps2\nPaths = /roms/flat\n").unwrap();
        assert_eq!(ini_game_list(&d.join("PCSX2.ini")), vec![(PathBuf::from("/roms/ps2"), true), (PathBuf::from("/roms/flat"), false)]);
        std::fs::write(
            d.join("settings.xml"),
            "<content>\n  <GamePaths>\n    <Entry>/roms/wiiu</Entry>\n    <Entry>/roms/wiiu2</Entry>\n  </GamePaths>\n</content>",
        )
        .unwrap();
        assert_eq!(xml_entries(&d.join("settings.xml"), "GamePaths"), vec![PathBuf::from("/roms/wiiu"), PathBuf::from("/roms/wiiu2")]);
        std::fs::write(d.join("Config.json"), r#"{"game_dirs": ["/roms/switch"], "autoload_dirs": []}"#).unwrap();
        assert_eq!(json_dirs(&d.join("Config.json"), "game_dirs"), vec![PathBuf::from("/roms/switch")]);
        std::fs::write(d.join("config.toml"), "[GUI]\ninstallDirs = [\"/roms/ps4\"]\n").unwrap();
        assert_eq!(toml_dirs(&d.join("config.toml"), "GUI", "installDirs"), vec![PathBuf::from("/roms/ps4")]);
        std::fs::write(d.join("games.yml"), "BLES00142: /roms/ps3/Simpsons/\nBLES00416: /roms/ps3/Bolt/").unwrap();
        assert_eq!(rpcs3_dirs(d), vec![(PathBuf::from("/roms/ps3/Simpsons"), false), (PathBuf::from("/roms/ps3/Bolt"), false)]);
        std::fs::write(d.join("Kyty.ini"), "[Launcher]\ngame_dirs=/roms/ps5, \"/roms/a, b\", /roms/caf\\xe9\ngame_dir=/roms/old\n").unwrap();
        assert_eq!(kyty_dirs(&d.join("Kyty.ini")), [PathBuf::from("/roms/ps5"), PathBuf::from("/roms/a, b"), PathBuf::from("/roms/café")]);
        std::fs::write(d.join("Kyty.ini"), "[Launcher]\ngame_dirs=@Invalid()\ngame_dir=/roms/old\n").unwrap();
        assert_eq!(kyty_dirs(&d.join("Kyty.ini")), [PathBuf::from("/roms/old")], "the folder it kept before its list");
    }

    #[test]
    fn files_by_extension_skip_patch_folders_and_tracks() {
        let dir = tempfile::tempdir().unwrap();
        let d = dir.path();
        for f in ["Game A.xci", "updates/Game A [v1.1].nsp", "notes.txt", "sub/Game B.nsp", "sub/.hidden/Game C.nsp"] {
            touch(&d.join(f));
        }
        let mut out = Vec::new();
        collect(runners::spec("eden").unwrap(), d, true, &mut out);
        assert_eq!(out, vec![d.join("Game A.xci"), d.join("sub/Game B.nsp")]);
        let mut flat = Vec::new();
        collect(runners::spec("eden").unwrap(), d, false, &mut flat);
        assert_eq!(flat, vec![d.join("Game A.xci")]);
        for f in ["ps1/Crash.cue", "ps1/Crash (Track 1).bin", "ps1/Crash (Track 2).bin", "ps1/Spyro.chd"] {
            touch(&d.join(f));
        }
        let mut ps1 = Vec::new();
        collect(runners::spec("duckstation").unwrap(), &d.join("ps1"), false, &mut ps1);
        assert_eq!(ps1, vec![d.join("ps1/Crash.cue"), d.join("ps1/Spyro.chd")]);
    }

    #[test]
    fn folder_games_and_their_titles() {
        let dir = tempfile::tempdir().unwrap();
        let d = dir.path();
        touch(&d.join("ps3/Simpsons BLES00142/PS3_GAME/USRDIR/EBOOT.BIN"));
        std::fs::write(d.join("ps3/Simpsons BLES00142/PS3_GAME/PARAM.SFO"), sfo("The Simpsons Game")).unwrap();
        touch(&d.join("ps3/Bolt/PS3_GAME/USRDIR/EBOOT.BIN"));
        touch(&d.join("ps3/Bolt/Bolt.iso"));
        touch(&d.join("ps3/nothing/README"));
        let rpcs3 = runners::spec("rpcs3").unwrap();
        let mut out = Vec::new();
        collect(rpcs3, &d.join("ps3"), false, &mut out);
        assert_eq!(out, vec![d.join("ps3/Bolt/PS3_GAME/USRDIR/EBOOT.BIN"), d.join("ps3/Simpsons BLES00142/PS3_GAME/USRDIR/EBOOT.BIN")]);
        assert_eq!(title_for(rpcs3, &out[0]), "Bolt");
        assert_eq!(title_for(rpcs3, &out[1]), "The Simpsons Game");
        let mut one = Vec::new();
        collect(rpcs3, &d.join("ps3/Bolt"), false, &mut one);
        assert_eq!(one, vec![d.join("ps3/Bolt/PS3_GAME/USRDIR/EBOOT.BIN")], "a games.yml entry is the game itself");

        touch(&d.join("ps4/CUSA00001/eboot.bin"));
        touch(&d.join("ps4/CUSA00001/sce_sys/param.sfo"));
        std::fs::write(d.join("ps4/CUSA00001/sce_sys/param.sfo"), sfo("Bloodborne")).unwrap();
        touch(&d.join("ps4/CUSA00001-UPDATE/eboot.bin"));
        touch(&d.join("ps4/CUSA00002/eboot.bin"));
        touch(&d.join("ps4/PPSA01234/eboot.bin"));
        touch(&d.join("ps4/PPSA01234/sce_sys/param.json"));
        std::fs::write(
            d.join("ps4/PPSA01234/sce_sys/param.json"),
            r#"{"titleId": "PPSA01234", "localizedParameters": {"defaultLanguage": "fr-FR", "en-US": {"titleName": "Astro Bot"}, "fr-FR": {"titleName": "ASTRO  BOT"}}}"#,
        )
        .unwrap();
        let shadps4 = runners::spec("shadps4").unwrap();
        let mut ps4 = Vec::new();
        collect(shadps4, &d.join("ps4"), false, &mut ps4);
        assert_eq!(ps4, vec![d.join("ps4/CUSA00001/eboot.bin")], "a PS4 game is the folder with its param.sfo: a PS5 dump beside it is not");
        assert_eq!(title_for(shadps4, &ps4[0]), "Bloodborne");
        touch(&d.join("ps5/Astro.zar"));
        touch(&d.join("ps5/deep/PPSA05678/eboot.bin"));
        touch(&d.join("ps5/deep/PPSA05678/sce_sys/param.json"));
        touch(&d.join("ps5/deep/PPSA05678/sce_module/inner.zar"));
        touch(&d.join("ps5/deep/PPSA05678-patch/eboot.bin"));
        touch(&d.join("ps5/deep/PPSA05678-patch/sce_sys/param.json"));
        let kyty = runners::spec("kytyps5").unwrap();
        let mut ps5 = Vec::new();
        for folder in ["ps4", "ps5"] {
            collect(kyty, &d.join(folder), true, &mut ps5);
        }
        assert_eq!(ps5, vec![d.join("ps4/PPSA01234/eboot.bin"), d.join("ps5/Astro.zar"), d.join("ps5/deep/PPSA05678/eboot.bin")]);
        assert_eq!(title_for(kyty, &ps5[0]), "ASTRO BOT", "the default language's name");
        assert_eq!(title_for(kyty, &ps5[1]), "Astro");
        assert_eq!(title_for(kyty, &ps5[2]), "PPSA05678", "no name in its param.json: the folder's");

        touch(&d.join("wiiu/Wind Waker HD [ARZP01]/code/Turbo.rpx"));
        std::fs::create_dir_all(d.join("wiiu/Wind Waker HD [ARZP01]/meta")).unwrap();
        std::fs::write(
            d.join("wiiu/Wind Waker HD [ARZP01]/meta/meta.xml"),
            "<menu>\n<longname_en type=\"string\">The Legend of Zelda\nThe Wind Waker HD</longname_en>\n</menu>",
        )
        .unwrap();
        touch(&d.join("wiiu/tool/other.rpx"));
        touch(&d.join("wiiu/Bayonetta.wud"));
        let cemu = runners::spec("cemu").unwrap();
        let mut wiiu = Vec::new();
        collect(cemu, &d.join("wiiu"), true, &mut wiiu);
        assert_eq!(wiiu, vec![d.join("wiiu/Bayonetta.wud"), d.join("wiiu/Wind Waker HD [ARZP01]/code/Turbo.rpx")]);
        assert_eq!(title_for(cemu, &wiiu[1]), "The Legend of Zelda The Wind Waker HD");
        assert_eq!(title_for(cemu, &wiiu[0]), "Bayonetta");
    }

    #[test]
    fn scan_offers_a_file_once_and_keeps_the_library_out() {
        let env = crate::paths::test_env();
        let d = env.path();
        std::env::set_var("UNIVERSE_DATA_HOME", d.join("universe"));
        let emu = d.join("bin/emu");
        touch(&emu);
        std::fs::create_dir_all(d.join("cfg/eden")).unwrap();
        std::fs::create_dir_all(d.join("cfg/Ryujinx")).unwrap();
        std::fs::write(
            d.join("cfg/eden/qt-config.ini"),
            format!("[UI]\nPaths\\gamedirs\\1\\path={}\nPaths\\gamedirs\\1\\deep_scan=false\n", d.join("switch").display()),
        )
        .unwrap();
        std::fs::write(d.join("cfg/Ryujinx/Config.json"), format!(r#"{{"game_dirs": ["{}"]}}"#, d.join("switch").display())).unwrap();
        for f in ["switch/Zelda.xci", "switch/Zelda [v2].nsp", "switch/Owned.xci", "switch/Mario.nsp", "switch/updates/Mario [v1].nsp"] {
            touch(&d.join(f));
        }
        let mut config = Config::default();
        for id in ["eden", "ryujinx"] {
            config.runners.insert(id.into(), [("exe".to_string(), toml::Value::String(emu.to_string_lossy().into()))].into_iter().collect());
        }
        let folders = folders_under(&config, &d.join("cfg"), &d.join("data"));
        assert_eq!(folders.iter().map(|f| (f.runner.as_str(), f.recursive)).collect::<Vec<_>>(), vec![("eden", false), ("ryujinx", true)]);
        let mut owned = Game::new("Owned");
        owned.launch.runner = "eden".into();
        owned.launch.exe = d.join("switch/Owned.xci").to_string_lossy().into();
        owned.save().unwrap();
        let mut taken = Game::new("Mario");
        taken.launch.exe = "/elsewhere/Mario.nsp".into();
        taken.save().unwrap();
        let report = scan_under(&config, &[d.join("switch/Owned.xci")], &d.join("cfg"), &d.join("data"));
        assert_eq!(report.imported.iter().map(|f| (f.id.as_str(), f.runner.as_str())).collect::<Vec<_>>(), vec![("zelda", "eden")], "{:?}", report.imported);
        assert_eq!(
            report.skipped.iter().map(|s| s.reason.as_str()).collect::<Vec<_>>(),
            vec!["mario is already in the library under another file", &format!("same title as {}", d.join("switch/Zelda.xci").display())]
        );
    }

    #[test]
    fn a_folder_the_playstation_emulators_share_gives_each_its_own_games() {
        let env = crate::paths::test_env();
        let d = env.path();
        let (cfg, data) = (d.join("home/.config"), d.join("home/.local/share"));
        let emu = d.join("bin/emu");
        touch(&emu);
        std::fs::create_dir_all(cfg.join("shadPS4")).unwrap();
        std::fs::write(cfg.join("shadPS4/config.toml"), format!("[GUI]\ninstallDirs = [\"{}\"]\n", d.join("ps").display())).unwrap();
        std::fs::create_dir_all(cfg.join("Kyty")).unwrap();
        std::fs::write(cfg.join("Kyty/Kyty.ini"), format!("[Launcher]\ngame_dirs={}\n", d.join("ps").display())).unwrap();
        touch(&d.join("ps/CUSA00001/eboot.bin"));
        touch(&d.join("ps/CUSA00001/sce_sys/param.sfo"));
        std::fs::write(d.join("ps/CUSA00001/sce_sys/param.sfo"), sfo("Bloodborne")).unwrap();
        touch(&d.join("ps/PPSA01234/eboot.bin"));
        touch(&d.join("ps/PPSA01234/sce_sys/param.json"));
        std::fs::write(d.join("ps/PPSA01234/sce_sys/param.json"), r#"{"localizedParameters": {"en-US": {"titleName": "Astro Bot"}}}"#).unwrap();
        let sharpemu = crate::components::root().join("sharpemu/0.0.6-mono/SharpEmu");
        touch(&sharpemu);
        touch(&data.join("SharpEmu/gui-settings.json"));
        std::fs::write(data.join("SharpEmu/gui-settings.json"), format!(r#"{{"GameFolders": ["{}", "{}"]}}"#, d.join("ps").display(), d.join("ps5").display()))
            .unwrap();
        touch(&d.join("ps5/Yotei/eboot.bin"));
        touch(&d.join("ps5/Yotei/sce_sys/param.json"));
        let mut config = Config::default();
        for (id, exe) in [("shadps4", &emu), ("kytyps5", &emu), ("sharpemu", &sharpemu)] {
            config.runners.insert(id.into(), [("exe".to_string(), toml::Value::String(exe.to_string_lossy().into()))].into_iter().collect());
        }
        let report = scan_under(&config, &[], &cfg, &data);
        let found: Vec<(&str, &str)> = report.imported.iter().map(|f| (f.id.as_str(), f.runner.as_str())).collect();
        assert_eq!(found, [("bloodborne", "shadps4"), ("astro-bot", "kytyps5"), ("yotei", "sharpemu")], "{report:?}");
    }

    #[test]
    fn sfo_without_a_title_reads_nothing() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join("x.sfo"), b"not an sfo").unwrap();
        assert_eq!(sfo_title(&dir.path().join("x.sfo")), None);
        assert_eq!(sfo_title(&dir.path().join("missing.sfo")), None);
    }
}
