use std::path::{Path, PathBuf};

use serde::Serialize;

use crate::config::Config;
use crate::paths;

/// One launcher's games on this machine. `importable` names what Universe can launch itself; `via` is the importer (`lutris`, `roms`) or the source that adopts them (`gog`, `epic`, `steam`).
#[derive(Debug, Clone, Default, Serialize)]
pub struct Launcher {
    pub id: String,
    pub name: String,
    pub found: bool,
    pub dir: String,
    pub games: usize,
    pub titles: Vec<String>,
    pub importable: bool,
    pub via: String,
    pub detail: String,
}

/// `gog_dirs`: folders holding GOG installs made by another launcher, for the gog source's `scan_dirs`; `install_dirs`:
/// the folders other launchers install into, offered for `paths.games_root`.
#[derive(Debug, Clone, Default, Serialize)]
pub struct Report {
    pub launchers: Vec<Launcher>,
    pub gog_dirs: Vec<String>,
    pub install_dirs: Vec<InstallDir>,
}

/// A folder another launcher installs into: `by` names it (`Heroic`, `Lutris`).
#[derive(Debug, Clone, Default, Serialize, PartialEq)]
pub struct InstallDir {
    pub dir: String,
    pub by: String,
}

/// A store the setup offers: signed in already, or its launcher is on this machine (`via` names which, `signed_in` the first).
#[derive(Debug, Clone, Default, Serialize, PartialEq)]
pub struct Store {
    pub id: String,
    pub name: String,
    pub signed_in: bool,
    pub launcher: String,
    pub games: usize,
}

/// An SD card or another disk the games could install on: `kind` is `sd` or `disk`, `label` its folder's name under the mount.
#[derive(Debug, Clone, Default, Serialize, PartialEq)]
pub struct Disk {
    pub dir: String,
    pub label: String,
    pub kind: String,
    pub free: u64,
    pub total: u64,
}

/// What a first run shows: `discover`'s report, the stores worth offering and the disks that hold a choice.
#[derive(Debug, Clone, Default, Serialize)]
pub struct Setup {
    pub launchers: Vec<Launcher>,
    pub gog_dirs: Vec<String>,
    pub install_dirs: Vec<InstallDir>,
    pub stores: Vec<Store>,
    pub disks: Vec<Disk>,
    pub steam: Option<crate::steam_shortcut::Offer>,
}

const MIN_DISK: u64 = 8 << 30;
const DATA_FILESYSTEMS: &[&str] = &["ext4", "btrfs", "xfs", "f2fs", "vfat", "exfat", "ntfs", "ntfs3", "fuseblk"];
const SYSTEM_MOUNTS: &[&str] = &["/", "/boot", "/efi", "/home", "/var", "/usr", "/nix", "/etc", "/opt", "/sysroot", "/srv", "/tmp", "/root"];

/// The stores the machine already has: signed in, or with their launcher found. Another store is added from Home.
pub fn stores(launchers: &[Launcher], sources: &[serde_json::Value]) -> Vec<Store> {
    sources
        .iter()
        .filter_map(|s| {
            let id = s["id"].as_str()?;
            let launcher = launchers.iter().find(|l| l.found && l.via == id);
            let signed_in = s["logged_in"].as_bool().unwrap_or(false);
            (signed_in || launcher.is_some()).then(|| Store {
                id: id.into(),
                name: s["name"].as_str().unwrap_or(id).into(),
                signed_in,
                launcher: launcher.map(|l| l.id.clone()).unwrap_or_default(),
                games: launcher.map(|l| l.games).unwrap_or(0),
            })
        })
        .collect()
}

fn system_mount(dir: &str) -> bool {
    SYSTEM_MOUNTS.iter().any(|m| dir == *m || (*m != "/" && *m != "/home" && dir.starts_with(&format!("{m}/"))))
}

/// The disks in a `/proc/self/mounts` text that are neither the system's nor the one `games_root` is on: the SD card or the second disk a first run asks where games go.
/// `space` answers a folder's `(free, total)` bytes.
pub fn disks(mounts: &str, games_root: &Path, space: impl Fn(&Path) -> Option<(u64, u64)>) -> Vec<Disk> {
    let rows: Vec<Vec<&str>> = mounts.lines().map(|l| l.split_whitespace().collect()).filter(|f: &Vec<&str>| f.len() >= 4).collect();
    let device_of = |dir: &str| rows.iter().find(|f| f[1] == dir).map(|f| f[0]);
    let system: Vec<&str> = ["/", "/home", "/boot", "/var", "/nix"].iter().filter_map(|d| device_of(d)).collect();
    let mut seen = Vec::new();
    let mut out = Vec::new();
    for f in &rows {
        let (dev, dir, fs, opts) = (f[0], unescape(f[1]), f[2], f[3]);
        let mount = dir.as_str();
        if !dev.starts_with("/dev/") || dev.starts_with("/dev/loop") || dev.starts_with("/dev/zram") || dev.starts_with("/dev/ram") {
            continue;
        }
        if !DATA_FILESYSTEMS.contains(&fs) || opts.split(',').any(|o| o == "ro") || system_mount(mount) || system.contains(&dev) || seen.contains(&dev) {
            continue;
        }
        if games_root.starts_with(mount) {
            continue;
        }
        let Some((free, total)) = space(Path::new(mount)) else { continue };
        if total < MIN_DISK {
            continue;
        }
        seen.push(dev);
        let label = Path::new(mount).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        let kind = if dev.starts_with("/dev/mmcblk") { "sd" } else { "disk" };
        out.push(Disk { dir: mount.into(), label, kind: kind.into(), free, total });
    }
    out
}

/// `/proc/self/mounts` writes a space as `\040`.
fn unescape(path: &str) -> String {
    path.replace("\\040", " ").replace("\\011", "\t")
}

/// `UNIVERSE_MOUNTS` names a file in `/proc/self/mounts`'s format that stands for it: a machine to try the setup on.
pub fn mounts_text() -> String {
    let file = std::env::var_os("UNIVERSE_MOUNTS").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/proc/self/mounts"));
    std::fs::read_to_string(file).unwrap_or_default()
}

pub fn setup(report: Report, sources: &[serde_json::Value], config: &Config) -> Setup {
    let stores = stores(&report.launchers, sources);
    let disks = disks(&mounts_text(), &config.games_root(), crate::data::free_space);
    Setup { launchers: report.launchers, gog_dirs: report.gog_dirs, install_dirs: report.install_dirs, stores, disks, steam: None }
}

const TITLES: usize = 6;
const STEAM_TOOLS: &[&str] = &["Proton", "Steam Linux Runtime", "Steamworks Common Redistributables"];

pub fn run(config: &Config) -> Report {
    let home = paths::home();
    let heroic = first_dir(&[home.join(".config/heroic"), home.join(".var/app/com.heroicgameslauncher.hgl/config/heroic")]);
    let steam = first_dir(&[home.join(".local/share/Steam"), home.join(".steam/steam"), home.join(".var/app/com.valvesoftware.Steam/.local/share/Steam")]);
    let itch = first_dir(&[home.join(".config/itch"), home.join(".var/app/io.itch.itch/config/itch")]);
    let mut gog_dirs = heroic.as_deref().map(heroic_gog_dirs).unwrap_or_default();
    gog_dirs.retain(|d| d != &config.games_root());
    let install_dirs = install_dirs(&gog_dirs, crate::lutris::game_path(), &config.games_root());
    let mut launchers = vec![lutris()];
    launchers.push(steam.as_deref().map(steam_launcher).unwrap_or_else(|| Launcher { id: "steam".into(), name: "Steam".into(), ..Default::default() }));
    launchers.extend(heroic_launchers(heroic.as_deref(), &gog_dirs, &config.games_root()));
    launchers.push(itch_launcher(itch.as_deref()));
    launchers.push(roms_launcher(config, library_files()));
    Report { launchers, gog_dirs: gog_dirs.iter().map(|d| d.to_string_lossy().into()).collect(), install_dirs }
}

fn install_dirs(heroic: &[PathBuf], lutris: Option<PathBuf>, games_root: &Path) -> Vec<InstallDir> {
    let mut seen = std::collections::BTreeSet::new();
    heroic
        .iter()
        .map(|d| (d.clone(), "Heroic"))
        .chain(lutris.map(|d| (d, "Lutris")))
        .filter(|(d, _)| d.is_dir() && d != games_root && seen.insert(d.clone()))
        .map(|(d, by)| InstallDir { dir: d.to_string_lossy().into(), by: by.into() })
        .collect()
}

/// Every library game's file, for the folder scan to leave out.
fn library_files() -> Vec<PathBuf> {
    let Ok(rd) = std::fs::read_dir(paths::games_dir()) else { return Vec::new() };
    rd.flatten()
        .filter_map(|e| crate::game::Game::load(&e.path().join("game.toml")).ok())
        .filter(|g| !g.launch.exe.is_empty())
        .map(|g| paths::expand(&g.launch.exe))
        .collect()
}

/// The folders the installed emulators list themselves (`roms.rs`): `games` counts the files not in the library yet.
fn roms_launcher(config: &Config, existing: Vec<PathBuf>) -> Launcher {
    let report = crate::roms::scan(config, &existing);
    let mut seen = std::collections::BTreeSet::new();
    let dirs: Vec<&str> = report.folders.iter().map(|f| f.dir.as_str()).filter(|d| seen.insert(*d)).collect();
    Launcher {
        id: "roms".into(),
        name: "Emulator folders".into(),
        found: !report.folders.is_empty(),
        dir: dirs.join(", "),
        games: report.imported.len(),
        titles: report.imported.iter().take(TITLES).map(|f| f.title.clone()).collect(),
        importable: true,
        via: "roms".into(),
        detail: if report.folders.is_empty() { "No installed emulator lists a game folder yet.".into() } else { String::new() },
    }
}

fn first_dir(candidates: &[PathBuf]) -> Option<PathBuf> {
    candidates.iter().find(|p| p.is_dir()).cloned()
}

fn lutris() -> Launcher {
    let pga = crate::lutris::pga_db();
    let mut l = Launcher {
        id: "lutris".into(),
        name: "Lutris".into(),
        found: pga.is_file(),
        dir: pga.to_string_lossy().into(),
        importable: true,
        via: "lutris".into(),
        ..Default::default()
    };
    if !l.found {
        return l;
    }
    match crate::lutris::pending() {
        Ok(mut titles) => {
            titles.sort();
            l.games = titles.len();
            l.titles = titles.into_iter().take(TITLES).collect();
        }
        Err(e) => l.detail = e.to_string(),
    }
    l
}

fn steam_launcher(root: &Path) -> Launcher {
    let mut libraries = vec![root.to_path_buf()];
    libraries.extend(vdf_paths(&root.join("steamapps/libraryfolders.vdf")));
    libraries.dedup();
    let mut titles = Vec::new();
    for lib in libraries {
        let Ok(rd) = std::fs::read_dir(lib.join("steamapps")) else { continue };
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if !(name.starts_with("appmanifest_") && name.ends_with(".acf")) {
                continue;
            }
            let Some(title) = std::fs::read_to_string(e.path()).ok().and_then(|s| vdf_value(&s, "name")) else { continue };
            if !STEAM_TOOLS.iter().any(|t| title.starts_with(t)) {
                titles.push(title);
            }
        }
    }
    titles.sort();
    Launcher {
        id: "steam".into(),
        name: "Steam".into(),
        found: true,
        dir: root.to_string_lossy().into(),
        games: titles.len(),
        titles: titles.into_iter().take(TITLES).collect(),
        importable: true,
        via: "steam".into(),
        ..Default::default()
    }
}

/// The itch app's installs, from its butler database; the itch source adopts them where they lie.
fn itch_launcher(root: Option<&Path>) -> Launcher {
    let mut l = Launcher { id: "itch".into(), name: "itch".into(), found: root.is_some(), importable: true, via: "itch".into(), ..Default::default() };
    let Some(root) = root else { return l };
    let db = root.join("db/butler.db");
    l.dir = db.to_string_lossy().into();
    let flags = rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY | rusqlite::OpenFlags::SQLITE_OPEN_NO_MUTEX;
    let titles = rusqlite::Connection::open_with_flags(&db, flags).and_then(|c| {
        let mut q = c.prepare(
            "SELECT coalesce(g.title, ''), coalesce(nullif(v.custom_install_folder, ''), l.path || '/' || v.install_folder_name) FROM caves v \
             LEFT JOIN games g ON g.id = v.game_id LEFT JOIN install_locations l ON l.id = v.install_location_id",
        )?;
        let rows = q.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, Option<String>>(1)?)))?;
        Ok(rows.flatten().filter(|(t, dir)| !t.is_empty() && dir.as_deref().is_some_and(|d| Path::new(d).is_dir())).map(|(t, _)| t).collect::<Vec<_>>())
    });
    match titles {
        Ok(mut titles) => {
            titles.sort();
            titles.dedup();
            l.games = titles.len();
            l.titles = titles.into_iter().take(TITLES).collect();
        }
        Err(e) if db.exists() => l.detail = format!("{}: {e}", db.display()),
        Err(_) => {}
    }
    l
}

/// The quoted tokens of a VDF document, quotes and escapes dropped, braces skipped.
fn vdf_tokens(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c != '"' {
            continue;
        }
        let mut tok = String::new();
        while let Some(c) = chars.next() {
            match c {
                '"' => break,
                '\\' => {
                    if let Some(n) = chars.next() {
                        tok.push(n);
                    }
                }
                c => tok.push(c),
            }
        }
        out.push(tok);
    }
    out
}

fn vdf_value(text: &str, key: &str) -> Option<String> {
    let tokens = vdf_tokens(text);
    tokens.iter().position(|t| t.eq_ignore_ascii_case(key)).and_then(|i| tokens.get(i + 1)).cloned()
}

fn vdf_paths(file: &Path) -> Vec<PathBuf> {
    let Ok(text) = std::fs::read_to_string(file) else { return Vec::new() };
    let tokens = vdf_tokens(&text);
    tokens.windows(2).filter(|w| w[0] == "path").map(|w| PathBuf::from(&w[1])).collect()
}

fn json_file(path: &Path) -> Option<serde_json::Value> {
    serde_json::from_str(&std::fs::read_to_string(path).ok()?).ok()
}

/// Heroic's GOG install roots: the parents of `gog_store/installed.json`'s paths and its default install folder.
fn heroic_gog_dirs(heroic: &Path) -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    if let Some(v) = json_file(&heroic.join("gog_store/installed.json")) {
        let installed = v.get("installed").and_then(|i| i.as_array()).cloned().or_else(|| v.as_array().cloned()).unwrap_or_default();
        for g in installed {
            if let Some(parent) = g.get("install_path").and_then(|p| p.as_str()).and_then(|p| Path::new(p).parent()) {
                dirs.push(parent.to_path_buf());
            }
        }
    }
    if let Some(p) = json_file(&heroic.join("config.json")).and_then(|v| v["defaultSettings"]["defaultInstallPath"].as_str().map(PathBuf::from)) {
        dirs.push(p);
    }
    dirs.retain(|d| d.is_dir());
    let mut seen = std::collections::BTreeSet::new();
    dirs.retain(|d| seen.insert(d.clone()));
    dirs
}

fn gog_installs(dirs: &[&Path]) -> Vec<String> {
    let mut titles = Vec::new();
    for dir in dirs {
        let Ok(rd) = std::fs::read_dir(dir) else { continue };
        for game in rd.flatten().filter(|e| e.path().is_dir()) {
            let Ok(files) = std::fs::read_dir(game.path()) else { continue };
            let infos: Vec<serde_json::Value> = files
                .flatten()
                .filter(|f| {
                    let n = f.file_name().to_string_lossy().to_string();
                    n.starts_with("goggame-") && n.ends_with(".info")
                })
                .filter_map(|f| json_file(&f.path()))
                .collect();
            // DLCs carry their own info file beside the game's; the base game is the one whose gameId is its rootGameId.
            let base = infos.iter().find(|i| i["gameId"] == i["rootGameId"]).or(infos.first());
            if let Some(info) = base {
                titles.push(info["name"].as_str().map(String::from).unwrap_or_else(|| game.file_name().to_string_lossy().into()));
            }
        }
    }
    titles.sort();
    titles.dedup();
    titles
}

fn heroic_launchers(heroic: Option<&Path>, gog_dirs: &[PathBuf], games_root: &Path) -> Vec<Launcher> {
    let found = heroic.is_some();
    let dir = heroic.map(|p| p.to_string_lossy().to_string()).unwrap_or_default();
    let scan: Vec<&Path> = gog_dirs.iter().map(|p| p.as_path()).chain(std::iter::once(games_root)).collect();
    let gog_titles = if found { gog_installs(&scan) } else { Vec::new() };
    let mut out = vec![Launcher {
        id: "heroic-gog".into(),
        name: "Heroic · GOG".into(),
        found,
        dir: dir.clone(),
        games: gog_titles.len(),
        titles: gog_titles.into_iter().take(TITLES).collect(),
        importable: true,
        via: "gog".into(),
        ..Default::default()
    }];
    let stores = [
        ("heroic-epic", "Heroic · Epic Games", "legendaryConfig/legendary/installed.json", "epic", ""),
        ("heroic-amazon", "Heroic · Amazon Games", "nile_store/installed.json", "", "Amazon games launch through Heroic."),
    ];
    for (id, name, file, via, detail) in stores {
        let mut titles: Vec<String> = heroic
            .and_then(|h| json_file(&h.join(file)))
            .map(|v| match v {
                serde_json::Value::Object(m) => m.into_values().collect(),
                serde_json::Value::Array(a) => a,
                _ => Vec::new(),
            })
            .into_iter()
            .flatten()
            .filter(|g| g["install_path"].as_str().is_none_or(|p| Path::new(p).is_dir()))
            .filter_map(|g| g["title"].as_str().map(String::from))
            .collect();
        titles.sort();
        out.push(Launcher {
            id: id.into(),
            name: name.into(),
            found,
            dir: dir.clone(),
            games: titles.len(),
            titles: titles.into_iter().take(TITLES).collect(),
            importable: !via.is_empty(),
            via: via.into(),
            detail: detail.into(),
        });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn steam_manifests_without_tools() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("Steam");
        let other = dir.path().join("Library");
        for lib in [&root, &other] {
            std::fs::create_dir_all(lib.join("steamapps")).unwrap();
        }
        std::fs::write(
            root.join("steamapps/libraryfolders.vdf"),
            format!(
                "\"libraryfolders\"\n{{\n\t\"0\"\n\t{{\n\t\t\"path\"\t\t\"{}\"\n\t}}\n\t\"1\"\n\t{{\n\t\t\"path\"\t\t\"{}\"\n\t}}\n}}\n",
                root.display(),
                other.display()
            ),
        )
        .unwrap();
        std::fs::write(
            root.join("steamapps/appmanifest_1493710.acf"),
            "\"AppState\"\n{\n\t\"appid\"\t\t\"1493710\"\n\t\"name\"\t\t\"Proton Experimental\"\n}\n",
        )
        .unwrap();
        std::fs::write(root.join("steamapps/appmanifest_620.acf"), "\"AppState\"\n{\n\t\"appid\"\t\t\"620\"\n\t\"name\"\t\t\"Portal 2\"\n}\n").unwrap();
        std::fs::write(other.join("steamapps/appmanifest_413150.acf"), "\"AppState\"\n{\n\t\"name\"\t\t\"Stardew \\\"Valley\\\"\"\n}\n").unwrap();
        let l = steam_launcher(&root);
        assert!(l.found && l.importable && l.via == "steam");
        assert_eq!(l.titles, vec!["Portal 2", "Stardew \"Valley\""]);
        assert_eq!(l.games, 2);
    }

    #[test]
    fn heroic_stores_and_gog_dirs() {
        let dir = tempfile::tempdir().unwrap();
        let heroic = dir.path().join("heroic");
        let games = dir.path().join("games");
        std::fs::create_dir_all(heroic.join("gog_store")).unwrap();
        std::fs::create_dir_all(heroic.join("legendaryConfig/legendary")).unwrap();
        std::fs::create_dir_all(games.join("Mini Metro")).unwrap();
        std::fs::write(games.join("Mini Metro/goggame-1434554947.info"), r#"{"gameId":"1434554947","name":"Mini Metro"}"#).unwrap();
        std::fs::create_dir_all(games.join("Notes")).unwrap();
        std::fs::write(
            heroic.join("gog_store/installed.json"),
            format!(r#"{{"installed":[{{"appName":"1434554947","install_path":"{}/Mini Metro","platform":"windows"}}]}}"#, games.display()),
        )
        .unwrap();
        std::fs::write(heroic.join("config.json"), format!(r#"{{"defaultSettings":{{"defaultInstallPath":"{}"}}}}"#, games.display())).unwrap();
        std::fs::create_dir_all(games.join("Hades")).unwrap();
        std::fs::write(
            heroic.join("legendaryConfig/legendary/installed.json"),
            format!(
                r#"{{"abc":{{"title":"Hades","install_path":"{}/Hades"}},"gone":{{"title":"Fall Guys","install_path":"/nonexistent/Fall Guys"}}}}"#,
                games.display()
            ),
        )
        .unwrap();
        let dirs = heroic_gog_dirs(&heroic);
        assert_eq!(dirs, vec![games.clone()]);
        let l = heroic_launchers(Some(&heroic), &dirs, &dir.path().join("none"));
        assert_eq!(
            l.iter().map(|l| (l.id.as_str(), l.games, l.importable)).collect::<Vec<_>>(),
            vec![("heroic-gog", 1, true), ("heroic-epic", 1, true), ("heroic-amazon", 0, false)]
        );
        assert_eq!(l[0].titles, vec!["Mini Metro"]);
        assert_eq!(l[1].titles, vec!["Hades"]);
    }

    #[test]
    fn the_itch_apps_installs_that_are_still_there() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("itch");
        std::fs::create_dir_all(root.join("db")).unwrap();
        std::fs::create_dir_all(dir.path().join("apps/celeste")).unwrap();
        let c = rusqlite::Connection::open(root.join("db/butler.db")).unwrap();
        c.execute_batch(&format!(
            "CREATE TABLE games (id INTEGER PRIMARY KEY, title TEXT);
             CREATE TABLE install_locations (id TEXT PRIMARY KEY, path TEXT);
             CREATE TABLE caves (id TEXT PRIMARY KEY, game_id INTEGER, install_location_id TEXT, install_folder_name TEXT, custom_install_folder TEXT);
             INSERT INTO games VALUES (1, 'Celeste'), (2, 'Gone');
             INSERT INTO install_locations VALUES ('loc', '{}');
             INSERT INTO caves VALUES ('a', 1, 'loc', 'celeste', ''), ('b', 2, 'loc', 'gone', NULL);",
            dir.path().join("apps").display()
        ))
        .unwrap();
        drop(c);
        let l = itch_launcher(Some(&root));
        assert!(l.found && l.importable && l.via == "itch");
        assert_eq!((l.games, l.titles.clone()), (1, vec!["Celeste".to_string()]), "a cave whose folder is gone is not counted");
        assert!(!itch_launcher(None).found);
    }

    #[test]
    fn the_install_folders_are_the_other_launchers_that_exist_but_the_games_root() {
        let dir = tempfile::tempdir().unwrap();
        let (heroic, lutris, root) = (dir.path().join("heroic"), dir.path().join("lutris"), dir.path().join("root"));
        for d in [&heroic, &lutris, &root] {
            std::fs::create_dir_all(d).unwrap();
        }
        let gog = [heroic.clone(), dir.path().join("gone"), root.clone(), heroic.clone()];
        let found: Vec<(String, String)> = install_dirs(&gog, Some(lutris.clone()), &root).into_iter().map(|d| (d.dir, d.by)).collect();
        assert_eq!(found, vec![(heroic.to_string_lossy().into(), "Heroic".into()), (lutris.to_string_lossy().into(), "Lutris".into())]);
    }
    #[test]
    fn the_setup_asks_about_an_sd_card_or_a_second_disk_alone() {
        let mounts = "/dev/nvme0n1p3 / btrfs rw 0 0\n/dev/nvme0n1p3 /home btrfs rw 0 0\n/dev/nvme0n1p1 /boot vfat rw 0 0\ntmpfs /tmp tmpfs rw 0 0\n\
            /dev/mmcblk0p1 /run/media/deck/SD\\040Card ext4 rw 0 0\n/dev/sda1 /mnt/Data ext4 rw 0 0\n/dev/sdb1 /mnt/Old ntfs3 ro 0 0\n\
            /dev/loop3 /snap/core ext4 rw 0 0\n/dev/sdc1 /mnt/Tiny ext4 rw 0 0\n/dev/sdd1 /mnt/Games ext4 rw 0 0\n";
        let space = |p: &Path| Some(if p.ends_with("Tiny") { (1 << 20, 2 << 20) } else { (100 << 30, 500 << 30) });
        let found: Vec<(String, String, String)> = disks(mounts, Path::new("/home/me/Games"), space).into_iter().map(|d| (d.dir, d.label, d.kind)).collect();
        assert_eq!(
            found,
            vec![
                ("/run/media/deck/SD Card".into(), "SD Card".into(), "sd".into()),
                ("/mnt/Data".into(), "Data".into(), "disk".into()),
                ("/mnt/Games".into(), "Games".into(), "disk".into()),
            ],
            "the system's disk, a read-only one, a loop and a tiny one are no choice"
        );
        let on_it = disks(mounts, Path::new("/mnt/Games/PC"), space);
        assert!(on_it.iter().all(|d| d.dir != "/mnt/Games"), "games already install on that disk: nothing to ask");
    }

    #[test]
    fn a_store_counts_as_found_when_signed_in_or_its_launcher_is_here() {
        let launchers = vec![
            Launcher { id: "steam".into(), found: true, via: "steam".into(), games: 3, ..Default::default() },
            Launcher { id: "heroic-gog".into(), found: true, via: "gog".into(), games: 1, ..Default::default() },
            Launcher { id: "itch".into(), found: false, via: "itch".into(), ..Default::default() },
        ];
        let source = |id: &str, logged_in: bool| serde_json::json!({"id": id, "name": id.to_uppercase(), "logged_in": logged_in});
        let sources = vec![source("gog", false), source("epic", true), source("itch", false), source("steam", false), source("amazon", false)];
        let found: Vec<(String, bool, String)> = stores(&launchers, &sources).into_iter().map(|s| (s.id, s.signed_in, s.launcher)).collect();
        assert_eq!(found, vec![("gog".into(), false, "heroic-gog".into()), ("epic".into(), true, String::new()), ("steam".into(), false, "steam".into())]);
    }
}
