use crate::paths;
use serde::Serialize;
use std::io::Write;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};

pub const NAME: &str = "Universe Big Screen";
const BINARY: &str = "universe-ui";
const HEAD: &[u8] = b"\0shortcuts\0";
const END: u8 = 8;
const KEEP_BACKUPS: usize = 5;

/// The grid art's file suffixes under a shortcut's app id: the wide capsule, the portrait one, the hero, the logo and the icon.
const ART: [(&str, &[u8]); 5] = [
    (".png", include_bytes!("../assets/steam/grid.png")),
    ("p.png", include_bytes!("../assets/steam/portrait.png")),
    ("_hero.png", include_bytes!("../assets/steam/hero.png")),
    ("_logo.png", include_bytes!("../assets/steam/logo.png")),
    ("_icon.png", include_bytes!("../assets/steam/icon.png")),
];

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("{0}")]
    Format(String),
    #[error("Steam is running: it rewrites its shortcuts when it exits")]
    Running,
    #[error("{0}")]
    Io(#[from] std::io::Error),
}

type Result<T> = std::result::Result<T, Error>;

fn format_err<T>(what: impl Into<String>) -> Result<T> {
    Err(Error::Format(what.into()))
}

#[derive(Debug, Clone, PartialEq)]
enum Value {
    Str(Vec<u8>),
    /// The 4 or 8 bytes of a number, as the file holds them.
    Num(Vec<u8>),
    Map(Vec<Field>),
}

#[derive(Debug, Clone, PartialEq)]
struct Field {
    ty: u8,
    key: Vec<u8>,
    value: Value,
}

impl Field {
    fn is(&self, key: &str) -> bool {
        self.key.eq_ignore_ascii_case(key.as_bytes())
    }

    fn write(&self, out: &mut Vec<u8>) {
        out.push(self.ty);
        out.extend_from_slice(&self.key);
        out.push(0);
        match &self.value {
            Value::Str(s) => {
                out.extend_from_slice(s);
                out.push(0);
            }
            Value::Num(n) => out.extend_from_slice(n),
            Value::Map(fields) => {
                fields.iter().for_each(|f| f.write(out));
                out.push(END);
            }
        }
    }
}

fn text(key: &str, value: &str) -> Field {
    Field { ty: 1, key: key.into(), value: Value::Str(value.into()) }
}

fn num(key: &str, value: u32) -> Field {
    Field { ty: 2, key: key.into(), value: Value::Num(value.to_le_bytes().to_vec()) }
}

const MAX_DEPTH: usize = 16;

struct Reader<'a> {
    bytes: &'a [u8],
    at: usize,
    depth: usize,
}

impl Reader<'_> {
    fn byte(&mut self) -> Result<u8> {
        let b = *self.bytes.get(self.at).ok_or_else(|| Error::Format("the file ends inside an entry".into()))?;
        self.at += 1;
        Ok(b)
    }

    fn cstr(&mut self) -> Result<Vec<u8>> {
        let rest = &self.bytes[self.at..];
        let len = rest.iter().position(|b| *b == 0).ok_or_else(|| Error::Format("an unterminated string".into()))?;
        self.at += len + 1;
        Ok(rest[..len].to_vec())
    }

    fn take(&mut self, n: usize) -> Result<Vec<u8>> {
        let part = self.bytes.get(self.at..self.at + n).ok_or_else(|| Error::Format("the file ends inside a number".into()))?;
        self.at += n;
        Ok(part.to_vec())
    }

    fn field(&mut self, ty: u8) -> Result<Field> {
        let key = self.cstr()?;
        let value = match ty {
            0 if self.depth >= MAX_DEPTH => return format_err("maps nested deeper than Steam writes them"),
            0 => {
                self.depth += 1;
                let fields = self.fields();
                self.depth -= 1;
                Value::Map(fields?)
            }
            1 => Value::Str(self.cstr()?),
            2..=4 | 6 => Value::Num(self.take(4)?),
            7 | 10 => Value::Num(self.take(8)?),
            other => return format_err(format!("a value of type {other}, which Universe does not know the size of")),
        };
        Ok(Field { ty, key, value })
    }

    /// The fields up to and including the map's closing byte.
    fn fields(&mut self) -> Result<Vec<Field>> {
        let mut fields = Vec::new();
        loop {
            match self.byte()? {
                END => return Ok(fields),
                ty => fields.push(self.field(ty)?),
            }
        }
    }
}

#[derive(Debug, Clone)]
struct Entry {
    index: Vec<u8>,
    fields: Vec<Field>,
    /// The bytes the file held for it, written back untouched while nothing changed it.
    raw: Vec<u8>,
}

impl Entry {
    fn find(&self, key: &str) -> Option<&Field> {
        self.fields.iter().find(|f| f.is(key))
    }

    fn string(&self, key: &str) -> Option<String> {
        match &self.find(key)?.value {
            Value::Str(s) => Some(String::from_utf8_lossy(s).into_owned()),
            _ => None,
        }
    }

    fn app_id(&self) -> Option<u32> {
        match &self.find("appid")?.value {
            Value::Num(n) => Some(u32::from_le_bytes(n.as_slice().try_into().ok()?)),
            _ => None,
        }
    }

    fn is_ours(&self) -> bool {
        self.string("exe").is_some_and(|exe| Path::new(exe.trim_matches('"')).file_name().is_some_and(|f| f == BINARY))
    }

    fn set(&mut self, field: Field) {
        match self.fields.iter_mut().find(|f| f.is(std::str::from_utf8(&field.key).unwrap_or_default())) {
            Some(slot) if slot.ty == field.ty => slot.value = field.value,
            Some(_) => {}
            None => self.fields.push(field),
        }
    }

    fn render(&mut self) {
        let mut raw = vec![0];
        raw.extend_from_slice(&self.index);
        raw.push(0);
        self.fields.iter().for_each(|f| f.write(&mut raw));
        raw.push(END);
        self.raw = raw;
    }
}

/// shortcuts.vdf: Valve's binary key-values, `shortcuts` holding one numbered map per non-Steam game.
#[derive(Debug, Clone)]
struct Shortcuts {
    entries: Vec<Entry>,
}

impl Shortcuts {
    fn empty() -> Shortcuts {
        Shortcuts { entries: Vec::new() }
    }

    fn parse(bytes: &[u8]) -> Result<Shortcuts> {
        if bytes.is_empty() {
            return Ok(Shortcuts::empty());
        }
        if !bytes.starts_with(HEAD) {
            return format_err("it does not start with the shortcuts key");
        }
        let mut r = Reader { bytes, at: HEAD.len(), depth: 0 };
        let mut entries = Vec::new();
        loop {
            let start = r.at;
            match r.byte()? {
                END => break,
                0 => {
                    let field = r.field(0)?;
                    let Value::Map(fields) = field.value else { unreachable!() };
                    entries.push(Entry { index: field.key, fields, raw: bytes[start..r.at].to_vec() });
                }
                other => return format_err(format!("a value of type {other} among the shortcuts")),
            }
        }
        if r.byte()? != END || r.at != bytes.len() {
            return format_err("it does not end where the shortcuts do");
        }
        Ok(Shortcuts { entries })
    }

    fn to_bytes(&self) -> Vec<u8> {
        let mut out = HEAD.to_vec();
        self.entries.iter().for_each(|e| out.extend_from_slice(&e.raw));
        out.extend_from_slice(&[END, END]);
        out
    }

    fn next_index(&self) -> String {
        let max = self.entries.iter().filter_map(|e| std::str::from_utf8(&e.index).ok()?.parse::<u64>().ok()).max();
        max.map_or(0, |m| m + 1).to_string()
    }

    /// The entry for `exe` in place (an existing one keeps its app id, name and the rest the player set), else a new one at the end; true when the bytes changed.
    fn upsert(&mut self, exe: &Path, grid: &Path) -> bool {
        let before = self.to_bytes();
        let quoted = format!("\"{}\"", exe.display());
        let start_dir = format!("\"{}/\"", exe.parent().unwrap_or(Path::new("/")).display());
        if let Some(entry) = self.entries.iter_mut().find(|e| e.is_ours()) {
            let id = entry.app_id().unwrap_or_else(|| app_id(&quoted, NAME));
            entry.set(num("appid", id));
            entry.set(text("Exe", &quoted));
            entry.set(text("StartDir", &start_dir));
            if entry.string("icon").is_none_or(|i| i.is_empty()) {
                entry.set(text("icon", &grid.join(format!("{id}_icon.png")).to_string_lossy()));
            }
            entry.render();
        } else {
            let id = app_id(&quoted, NAME);
            let mut entry = Entry {
                index: self.next_index().into_bytes(),
                fields: vec![
                    num("appid", id),
                    text("AppName", NAME),
                    text("Exe", &quoted),
                    text("StartDir", &start_dir),
                    text("icon", &grid.join(format!("{id}_icon.png")).to_string_lossy()),
                    text("ShortcutPath", ""),
                    text("LaunchOptions", ""),
                    num("IsHidden", 0),
                    num("AllowDesktopConfig", 1),
                    num("AllowOverlay", 1),
                    num("OpenVR", 0),
                    num("Devkit", 0),
                    text("DevkitGameID", ""),
                    num("DevkitOverrideAppID", 0),
                    num("LastPlayTime", 0),
                    text("FlatpakAppID", ""),
                    Field { ty: 0, key: b"tags".to_vec(), value: Value::Map(Vec::new()) },
                ],
                raw: Vec::new(),
            };
            entry.render();
            self.entries.push(entry);
        }
        self.to_bytes() != before
    }

    /// The app ids of the entries taken out.
    fn strip(&mut self) -> Vec<u32> {
        let ours: Vec<u32> = self.entries.iter().filter(|e| e.is_ours()).filter_map(Entry::app_id).collect();
        self.entries.retain(|e| !e.is_ours());
        ours
    }

    fn ours(&self) -> Option<&Entry> {
        self.entries.iter().find(|e| e.is_ours())
    }
}

fn crc32(bytes: &[u8]) -> u32 {
    let mut crc = !0u32;
    for b in bytes {
        crc ^= u32::from(*b);
        for _ in 0..8 {
            crc = if crc & 1 == 1 { (crc >> 1) ^ 0xEDB8_8320 } else { crc >> 1 };
        }
    }
    !crc
}

/// How Steam numbers a non-Steam game: the CRC-32 of its quoted executable and name, with the top bit set.
fn app_id(quoted_exe: &str, name: &str) -> u32 {
    crc32(format!("{quoted_exe}{name}").as_bytes()) | 0x8000_0000
}

/// The Steam installs on this machine: the native one and its `~/.steam/steam` link are one, Flatpak's another.
pub fn roots() -> Vec<PathBuf> {
    let candidates = [
        paths::xdg("XDG_DATA_HOME", ".local/share").join("Steam"),
        paths::home().join(".steam/steam"),
        paths::home().join(".var/app/com.valvesoftware.Steam/.local/share/Steam"),
    ];
    let mut roots: Vec<PathBuf> = Vec::new();
    for dir in candidates.into_iter().filter(|d| d.join("userdata").is_dir()) {
        let real = dir.canonicalize().unwrap_or(dir);
        if !roots.contains(&real) {
            roots.push(real);
        }
    }
    roots
}

/// A first run's offer to put Universe in the Steam library: every user's file lacks it, and a running Steam is closed and started again to take it in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct Offer {
    pub running: bool,
}

/// What a Deck's first run offers: `Some` while some Steam user's library lacks Universe and there is a launcher to add.
pub fn offer() -> Option<Offer> {
    crate::deck::model()?;
    launcher()?;
    let listed =
        |dir: &Path| read(&dir.join("config/shortcuts.vdf")).ok().and_then(|bytes| Shortcuts::parse(&bytes).ok()).is_some_and(|doc| doc.ours().is_some());
    let missing = roots().iter().flat_map(|root| users(root)).any(|(_, dir)| !listed(&dir));
    missing.then(|| Offer { running: running() })
}

/// A Steam of this user is running: a process named `steam`, in `/proc` (`UNIVERSE_PROC_DIR` names another).
pub fn running() -> bool {
    let proc = std::env::var_os("UNIVERSE_PROC_DIR").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/proc"));
    // SAFETY: geteuid has no preconditions.
    let me = unsafe { libc::geteuid() };
    let Ok(dir) = std::fs::read_dir(proc) else { return false };
    dir.flatten().any(|p| {
        p.file_name().to_string_lossy().bytes().all(|b| b.is_ascii_digit())
            && p.metadata().is_ok_and(|m| m.uid() == me)
            && std::fs::read_to_string(p.path().join("comm")).is_ok_and(|c| c.trim() == "steam")
    })
}

/// The launcher the entry runs: `universe-ui` beside the CLI the wrapper started, else on PATH.
pub fn launcher() -> Option<PathBuf> {
    let beside = [std::env::var_os("UNIVERSE_BIN").map(PathBuf::from), std::env::current_exe().ok()];
    let on_path = std::env::var_os("PATH").map(|p| std::env::split_paths(&p).collect::<Vec<_>>()).unwrap_or_default();
    beside.into_iter().flatten().filter_map(|bin| Some(bin.parent()?.join(BINARY))).chain(on_path.into_iter().map(|d| d.join(BINARY))).find(|p| p.is_file())
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Change {
    Added,
    Updated,
    Current,
    Removed,
    Absent,
}

#[derive(Debug, Serialize)]
pub struct User {
    pub user: String,
    pub change: Change,
}

/// Every Steam user's folder under `root`: the numbered ones, not the anonymous 0.
fn users(root: &Path) -> Vec<(String, PathBuf)> {
    let mut users: Vec<_> = std::fs::read_dir(root.join("userdata"))
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|d| {
            let id = d.file_name().to_string_lossy().into_owned();
            (id.bytes().all(|b| b.is_ascii_digit()) && id != "0" && d.path().is_dir()).then(|| (id, d.path()))
        })
        .collect();
    users.sort();
    users
}

/// Beside the file, before it is written; the newest few stay.
fn back_up(file: &Path) -> std::io::Result<()> {
    let Some(name) = file.file_name().map(|n| n.to_string_lossy().into_owned()) else { return Ok(()) };
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
    let prefix = format!("{name}.universe-");
    let dir = file.parent().unwrap_or(Path::new("."));
    let same_second = format!("{prefix}{stamp}-");
    let next = std::fs::read_dir(dir)?
        .flatten()
        .filter_map(|e| e.file_name().to_string_lossy().strip_prefix(&same_second)?.strip_suffix(".bak")?.parse::<u32>().ok())
        .max()
        .map_or(0, |n| n + 1);
    std::fs::copy(file, dir.join(format!("{same_second}{next:03}.bak")))?;
    let mut kept: Vec<String> = std::fs::read_dir(dir)?
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .filter(|n| n.starts_with(&prefix) && n.ends_with(".bak"))
        .collect();
    kept.sort();
    let surplus = kept.len().saturating_sub(KEEP_BACKUPS);
    for old in &kept[..surplus] {
        let _ = std::fs::remove_file(dir.join(old));
    }
    Ok(())
}

/// A temporary file renamed over the target, so a failed write never leaves half a file.
fn write_atomic(file: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let tmp = file.with_extension("vdf.universe-tmp");
    let written = (|| {
        let mut out = std::fs::File::create(&tmp)?;
        out.write_all(bytes)?;
        out.sync_all()?;
        if let Ok(meta) = std::fs::metadata(file) {
            std::fs::set_permissions(&tmp, meta.permissions())?;
        }
        std::fs::rename(&tmp, file)
    })();
    if written.is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    written
}

/// The entries an operation leaves alone: all but ours, or all but the first of ours (the one an update changes).
fn untouched(doc: &Shortcuts, all_ours: bool) -> Vec<Vec<u8>> {
    let mut skipped = false;
    doc.entries
        .iter()
        .filter(|e| {
            let skip = e.is_ours() && (all_ours || !skipped);
            skipped |= skip;
            !skip
        })
        .map(|e| e.raw.clone())
        .collect()
}

/// Writes `next` over `file` once it reads back with every entry in `expected` as it was, in order; the old file kept beside it.
fn save(file: &Path, old: &[u8], expected: &[Vec<u8>], next: &[u8], steam_running: &dyn Fn() -> bool) -> Result<()> {
    let written = Shortcuts::parse(next)?;
    let mut raws = written.entries.iter().map(|e| &e.raw);
    if !expected.iter().all(|want| raws.any(|got| got == want)) {
        return format_err("the new file would not keep the other shortcuts as they are");
    }
    if steam_running() {
        return Err(Error::Running);
    }
    if file.is_file() && !old.is_empty() {
        back_up(file)?;
    }
    Ok(write_atomic(file, next)?)
}

fn read(file: &Path) -> Result<Vec<u8>> {
    match std::fs::read(file) {
        Ok(bytes) => Ok(bytes),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Vec::new()),
        Err(e) => Err(e.into()),
    }
}

fn put_art(grid: &Path, id: u32) -> std::io::Result<bool> {
    std::fs::create_dir_all(grid)?;
    let mut wrote = false;
    for (suffix, bytes) in ART {
        let path = grid.join(format!("{id}{suffix}"));
        if !path.exists() {
            std::fs::write(path, bytes)?;
            wrote = true;
        }
    }
    Ok(wrote)
}

fn remove_art(grid: &Path, id: u32) {
    for (suffix, _) in ART {
        let _ = std::fs::remove_file(grid.join(format!("{id}{suffix}")));
    }
}

/// Universe Big Screen in each Steam user's non-Steam games under `root`, with its art; a user whose file cannot be read stays as it is and is named in the error.
pub fn add(root: &Path, exe: &Path, steam_running: &dyn Fn() -> bool) -> Vec<(String, Result<Change>)> {
    users(root)
        .into_iter()
        .map(|(id, dir)| {
            let config = dir.join("config");
            let result = (|| {
                let file = config.join("shortcuts.vdf");
                let grid = config.join("grid");
                let old = read(&file)?;
                let mut doc = Shortcuts::parse(&old)?;
                let existed = doc.ours().is_some();
                let expected = untouched(&doc, false);
                let changed = doc.upsert(exe, &grid);
                if changed {
                    std::fs::create_dir_all(&config)?;
                    save(&file, &old, &expected, &doc.to_bytes(), steam_running)?;
                }
                let app = doc.ours().and_then(Entry::app_id).unwrap_or_default();
                let art = put_art(&grid, app)?;
                Ok(match (changed, existed) {
                    (true, false) => Change::Added,
                    (true, true) => Change::Updated,
                    (false, _) if art => Change::Updated,
                    (false, _) => Change::Current,
                })
            })();
            (id, result)
        })
        .collect()
}

/// Takes Universe Big Screen and its art out of each Steam user's non-Steam games under `root`.
pub fn remove(root: &Path, steam_running: &dyn Fn() -> bool) -> Vec<(String, Result<Change>)> {
    users(root)
        .into_iter()
        .map(|(id, dir)| {
            let config = dir.join("config");
            let result = (|| {
                let file = config.join("shortcuts.vdf");
                let old = read(&file)?;
                let mut doc = Shortcuts::parse(&old)?;
                let expected = untouched(&doc, true);
                let ids = doc.strip();
                if ids.is_empty() {
                    return Ok(Change::Absent);
                }
                save(&file, &old, &expected, &doc.to_bytes(), steam_running)?;
                ids.into_iter().for_each(|app| remove_art(&config.join("grid"), app));
                Ok(Change::Removed)
            })();
            (id, result)
        })
        .collect()
}

#[derive(Debug, Serialize)]
pub struct Outcome {
    /// Every user's file is as asked.
    pub ok: bool,
    /// Steam was running, so some file was left alone.
    pub blocked: bool,
    pub users: Vec<User>,
    pub notes: Vec<String>,
}

const NO_USER: &str = "Steam has no user here yet: open Steam and sign in once, then try again";

const CLOSE_WITHIN: std::time::Duration = std::time::Duration::from_secs(60);

fn close_steam() -> Result<()> {
    let asked = std::process::Command::new("steam").arg("-shutdown").stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).status();
    if !asked.is_ok_and(|s| s.success()) {
        return format_err("`steam -shutdown` did not run");
    }
    let started = std::time::Instant::now();
    while running() {
        if started.elapsed() > CLOSE_WITHIN {
            return format_err("Steam is still open a minute after being asked to close");
        }
        std::thread::sleep(std::time::Duration::from_millis(250));
    }
    Ok(())
}

fn start_steam() -> std::io::Result<()> {
    use std::os::unix::process::CommandExt;
    use std::process::{Command, Stdio};
    Command::new("steam").arg("-silent").stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).process_group(0).spawn().map(drop)
}

/// Adds Universe Big Screen to every Steam user's library, or takes it out. Steam keeps its shortcuts in memory and rewrites the file when it exits, so a running Steam is never written under: left open, nothing changes and the notes say how to go on; with `restart` it is closed first and started again after.
pub fn sync(remove_it: bool, restart: bool) -> Outcome {
    let mut out = Outcome { ok: true, blocked: false, users: Vec::new(), notes: Vec::new() };
    let roots = roots();
    if roots.is_empty() {
        if !remove_it {
            out.ok = false;
            out.notes.push(NO_USER.into());
        }
        return out;
    }
    let exe = match launcher() {
        Some(exe) if !remove_it => Some(exe),
        None if !remove_it => {
            out.ok = false;
            out.notes.push(format!("{BINARY} is not beside universe or on PATH, so there is nothing to add"));
            return out;
        }
        _ => None,
    };
    let closed = restart && running();
    if closed {
        if let Err(e) = close_steam() {
            out.ok = false;
            out.notes.push(format!("Steam was left as it was: {e}"));
            return out;
        }
    }
    for root in &roots {
        let results = match &exe {
            Some(exe) => add(root, exe, &running),
            None => remove(root, &running),
        };
        for (user, result) in results {
            match result {
                Ok(change) => out.users.push(User { user, change }),
                Err(Error::Running) => out.blocked = true,
                Err(e) => {
                    out.ok = false;
                    out.notes.push(format!("Steam user {user}: {e}; its shortcuts.vdf was not touched"));
                }
            }
        }
    }
    if !remove_it && out.ok && !out.blocked && out.users.is_empty() {
        out.ok = false;
        out.notes.push(NO_USER.into());
    }
    if out.blocked {
        out.ok = false;
        let verb = if remove_it { "remove" } else { "add" };
        out.notes.push(format!(
            "Steam is running, so its shortcuts were left alone: Steam rewrites them when it exits and would drop the change. Close Steam (Steam menu, Exit) and run `universe steam {verb}` again, or run `universe steam {verb} --restart` to have Steam closed and started again"
        ));
    }
    if closed && start_steam().is_err() {
        out.notes.push("Steam was closed and could not be started again: start it from the application menu".into());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(index: &str, app: u32, name: &str, exe: &str) -> Vec<u8> {
        let mut e = Entry {
            index: index.into(),
            fields: vec![
                num("appid", app),
                text("AppName", name),
                text("Exe", exe),
                text("StartDir", "\"/home/deck/\""),
                text("icon", ""),
                num("IsHidden", 0),
                num("LastPlayTime", 1_700_000_000),
                Field { ty: 0, key: b"tags".to_vec(), value: Value::Map(vec![text("0", "Favorites")]) },
            ],
            raw: Vec::new(),
        };
        e.render();
        e.raw
    }

    fn file(entries: &[Vec<u8>]) -> Vec<u8> {
        let mut out = HEAD.to_vec();
        entries.iter().for_each(|e| out.extend_from_slice(e));
        out.extend_from_slice(&[END, END]);
        out
    }

    #[test]
    fn crc32_is_zlibs() {
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
    }

    #[test]
    fn an_app_id_has_the_top_bit_set_and_follows_the_exe_and_the_name() {
        let id = app_id("\"/usr/bin/x\"", "X");
        assert_eq!(id & 0x8000_0000, 0x8000_0000);
        assert_ne!(id, app_id("\"/usr/bin/y\"", "X"));
        assert_eq!(id, crc32(b"\"/usr/bin/x\"X") | 0x8000_0000);
    }

    #[test]
    fn a_file_reads_and_writes_back_to_the_same_bytes() {
        let bytes = file(&[entry("0", 0x8123_4567, "Celeste", "\"/games/celeste\""), entry("1", 0x9000_0001, "Heroic", "\"/usr/bin/heroic\"")]);
        let doc = Shortcuts::parse(&bytes).unwrap();
        assert_eq!(doc.entries.len(), 2);
        assert_eq!(doc.entries[1].string("appname").as_deref(), Some("Heroic"), "keys read in any case");
        assert_eq!(doc.entries[0].app_id(), Some(0x8123_4567));
        assert_eq!(doc.to_bytes(), bytes);
        let mut rendered = doc.entries[0].clone();
        rendered.render();
        assert_eq!(rendered.raw, doc.entries[0].raw, "re-rendering an entry changes nothing");
    }

    #[test]
    fn a_file_as_steam_writes_it_round_trips_and_gains_ours_last() {
        let steam = include_bytes!("../tests/fixtures/steam/shortcuts.vdf");
        let mut doc = Shortcuts::parse(steam).unwrap();
        assert_eq!(doc.entries.len(), 3);
        assert_eq!(doc.to_bytes(), steam);
        assert_eq!(doc.entries[2].string("AppName").as_deref(), Some("Café Émile"), "an older file's lowercase keys and non-ASCII name");
        assert_eq!(doc.entries[0].app_id(), Some(0xD1E2_F3A4));
        assert!(doc.upsert(Path::new("/h/.local/bin/universe-ui"), Path::new("/g")));
        let next = doc.to_bytes();
        assert!(next.starts_with(&steam[..steam.len() - 2]), "the three entries are untouched");
        assert_eq!(Shortcuts::parse(&next).unwrap().entries.len(), 4);
    }

    #[test]
    fn an_empty_file_and_an_empty_list_are_both_no_shortcuts() {
        assert!(Shortcuts::parse(b"").unwrap().entries.is_empty());
        assert!(Shortcuts::parse(&file(&[])).unwrap().entries.is_empty());
    }

    #[test]
    fn a_file_that_is_not_shortcuts_is_refused() {
        let good = file(&[entry("0", 1, "A", "\"/a\"")]);
        for bad in [&b"not vdf"[..], &good[..good.len() - 1], &good[..good.len() - 3], &[good.clone(), vec![9]].concat()[..]] {
            assert!(Shortcuts::parse(bad).is_err(), "{bad:?}");
        }
        let mut unknown = HEAD.to_vec();
        unknown.extend_from_slice(b"\0\x30\0\x42odd\0\0");
        assert!(Shortcuts::parse(&unknown).is_err(), "a value type of an unknown size");
        let mut deep = HEAD.to_vec();
        deep.extend_from_slice(&b"\0\0".repeat(200_000));
        assert!(Shortcuts::parse(&deep).is_err(), "nesting past what Steam writes is refused, not recursed into");
    }

    #[test]
    fn adding_keeps_every_other_entry_and_a_rerun_changes_nothing() {
        let a = entry("0", 0x8000_0010, "Celeste", "\"/games/celeste\"");
        let b = entry("3", 0x8000_0011, "Heroic", "\"/usr/bin/heroic\"");
        let mut doc = Shortcuts::parse(&file(&[a.clone(), b.clone()])).unwrap();
        let (exe, grid) = (Path::new("/home/deck/.local/bin/universe-ui"), Path::new("/g"));
        assert!(doc.upsert(exe, grid));
        let bytes = doc.to_bytes();
        let again = Shortcuts::parse(&bytes).unwrap();
        assert_eq!(again.entries.iter().map(|e| e.raw.clone()).take(2).collect::<Vec<_>>(), [a, b]);
        assert_eq!(again.entries.len(), 3);
        let ours = again.ours().unwrap();
        assert_eq!(ours.index, b"4", "after the highest index");
        assert_eq!(ours.string("AppName").as_deref(), Some(NAME));
        assert_eq!(ours.string("Exe").as_deref(), Some("\"/home/deck/.local/bin/universe-ui\""));
        assert_eq!(ours.string("StartDir").as_deref(), Some("\"/home/deck/.local/bin/\""));
        let mut rerun = again;
        assert!(!rerun.upsert(exe, grid), "a rerun is a no-op");
        assert_eq!(rerun.to_bytes(), bytes);
    }

    #[test]
    fn a_moved_binary_updates_the_entry_and_keeps_what_the_player_set() {
        let mut doc = Shortcuts::parse(&file(&[])).unwrap();
        doc.upsert(Path::new("/old/universe-ui"), Path::new("/g"));
        let id = doc.ours().unwrap().app_id().unwrap();
        doc.entries[0].fields.iter_mut().find(|f| f.is("LastPlayTime")).unwrap().value = Value::Num(7u32.to_le_bytes().to_vec());
        doc.entries[0].set(text("AppName", "My Universe"));
        doc.entries[0].render();
        assert!(doc.upsert(Path::new("/new/universe-ui"), Path::new("/g")));
        assert_eq!(doc.entries.len(), 1);
        let ours = doc.ours().unwrap();
        assert_eq!(ours.string("exe").as_deref(), Some("\"/new/universe-ui\""));
        assert_eq!(ours.app_id(), Some(id), "the art stays under the same id");
        assert_eq!(ours.string("AppName").as_deref(), Some("My Universe"));
        assert!(matches!(&ours.find("LastPlayTime").unwrap().value, Value::Num(n) if n == &7u32.to_le_bytes()));
    }

    #[test]
    fn stripping_takes_only_ours() {
        let a = entry("0", 1, "Celeste", "\"/games/celeste\"");
        let mut doc = Shortcuts::parse(&file(&[a.clone(), entry("1", 0x8000_0042, "Universe", "\"/x/universe-ui\"")])).unwrap();
        assert_eq!(doc.strip(), [0x8000_0042]);
        assert_eq!(doc.to_bytes(), file(&[a]));
    }

    #[test]
    fn the_newest_backup_is_the_one_kept() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("shortcuts.vdf");
        for n in 0..KEEP_BACKUPS + 3 {
            std::fs::write(&file, [n as u8]).unwrap();
            back_up(&file).unwrap();
        }
        let mut kept: Vec<_> =
            std::fs::read_dir(dir.path()).unwrap().flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|e| e == "bak")).collect();
        kept.sort();
        assert_eq!(kept.len(), KEEP_BACKUPS);
        let newest = (KEEP_BACKUPS + 2) as u8;
        assert_eq!(std::fs::read(kept.last().unwrap()).unwrap(), [newest]);
        assert_eq!(std::fs::read(&kept[0]).unwrap(), [newest - KEEP_BACKUPS as u8 + 1]);
    }
}
