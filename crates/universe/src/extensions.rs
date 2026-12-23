use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

use serde::{Deserialize, Serialize};

use crate::components::{self, Format};
use crate::config::Config;
use crate::core::{Core, Progress};
use crate::paths;
use crate::plain;
use crate::unpack::{self, Peeked, CAPS};
use crate::withdrawn::{self, Known};
use crate::{Error, Result};

pub const API: u32 = 2;
pub const MIN_API: u32 = 2;
pub const SCHEMA: u32 = 1;
pub const DEFAULT_INDEX: &str = "https://raw.githubusercontent.com/ilyasturki/universe-extensions/index/index.json";
pub const KINDS: [&str; 3] = ["module", "source", "theme"];
/// universe-ui's own looks (`themes.py` THEMES and ALIASES): no installed theme takes their ids.
pub const BUILTIN_THEMES: [&str; 7] = ["reprise", "universe", "switch2", "ps5", "wiiu", "steam", "ps3"];
/// The root QML file universe-ui loads from a theme's folder, beside its `theme.toml`.
pub const THEME_ENTRY: &str = "theme.qml";
/// The file in a theme's folder that draws over a running game; a theme without one gets Universe's dock.
pub const THEME_OVERLAY: &str = "overlay.qml";
/// The registry refuses a bigger one too.
pub const MAX_ARCHIVE: u64 = 50_000_000;
const MAX_INDEX: u64 = 5_000_000;
const MAX_PICTURE: u64 = 5_000_000;
const MAX_SIDE: u32 = 8000;
/// What a starter's manifest says until its author writes their own.
const STARTER_REPO: &str = "YOU/REPO";
/// The sha256 of examples/theme/screenshot.png.
const STARTER_PICTURE: &str = "5d160a3b78064afdd3c8da7813f113a12f1f5963fcc9f2f6c7f67e51e5bc39dc";
/// Where an author proposes an entry, on GitHub's "new file" page.
const PROPOSE: &str = "https://github.com/ilyasturki/universe-extensions/new/main";

/// Why a manifest's `api` rules it out; `None` when this Universe runs it.
pub fn unsupported(api: u32) -> Option<String> {
    let reads = if MIN_API == API { API.to_string() } else { format!("{MIN_API} to {API}") };
    match api {
        0 => Some(format!("declares no extension api: this Universe reads api {reads}")),
        a if (MIN_API..=API).contains(&a) => None,
        a => Some(format!("written for extension api {a}: this Universe reads api {reads}")),
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Index {
    pub schema: u32,
    pub extensions: Vec<Listed>,
    pub removed: Vec<Removed>,
}

/// An extension the registry withdrew: an installed copy is turned off, never deleted.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Removed {
    pub id: String,
    #[serde(deserialize_with = "plain::description")]
    pub reason: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Listed {
    pub id: String,
    pub kind: String,
    #[serde(deserialize_with = "plain::name")]
    pub name: String,
    #[serde(deserialize_with = "plain::version")]
    pub version: String,
    #[serde(deserialize_with = "plain::description")]
    pub description: String,
    pub api: u32,
    /// A tar (plain, gzip or xz) or a zip holding the extension's folder, at its root or in its one folder.
    #[serde(deserialize_with = "plain::address")]
    pub url: String,
    pub sha256: String,
    pub size: u64,
    #[serde(deserialize_with = "plain::https")]
    pub homepage: String,
    #[serde(deserialize_with = "plain::name")]
    pub author: String,
    #[serde(deserialize_with = "plain::name")]
    pub license: String,
    /// A picture's address.
    #[serde(deserialize_with = "plain::address")]
    pub screenshot: String,
}

/// `<kind>/<id>.json` beside the extension's folder: where `update` fetches it from again.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Installed {
    pub id: String,
    pub kind: String,
    pub name: String,
    pub version: String,
    /// `registry` (from the index) or `unlisted` (a URL, an archive or a folder).
    pub origin: String,
    /// The index's URL for the registry's, else the URL, archive or folder.
    pub from: String,
    pub sha256: String,
    pub installed_at: String,
    /// Why the registry withdrew it, off the lists kept on disk; empty otherwise.
    #[serde(skip)]
    pub withdrawn: String,
    /// The author its install question named.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub by: Option<String>,
    #[serde(skip)]
    pub api: u32,
    #[serde(skip)]
    pub description: String,
    #[serde(skip)]
    pub author: String,
    #[serde(skip)]
    pub license: String,
    #[serde(skip)]
    pub homepage: String,
    /// The manifest's picture, relative to `dir`.
    #[serde(skip)]
    pub screenshot: String,
    #[serde(skip)]
    pub dir: PathBuf,
}

/// The fields every `module.toml`, `source.toml` and `theme.toml` shares.
#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
struct Header {
    api: u32,
    id: String,
    #[serde(deserialize_with = "plain::name")]
    name: String,
    #[serde(deserialize_with = "plain::version")]
    version: String,
    #[serde(deserialize_with = "plain::description")]
    description: String,
    #[serde(deserialize_with = "plain::name")]
    author: String,
    #[serde(deserialize_with = "plain::name")]
    license: String,
    #[serde(deserialize_with = "plain::address")]
    screenshot: String,
    #[serde(deserialize_with = "plain::https")]
    homepage: String,
}

const INDEX_ENV: &str = "UNIVERSE_EXTENSIONS_INDEX";
/// What the index request reads of the environment, which a unit does not inherit from the launcher.
const REQUEST_ENV: [&str; 9] = [INDEX_ENV, "SSL_CERT_FILE", "SSL_CERT_DIR", "http_proxy", "https_proxy", "no_proxy", "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY"];

pub fn index_url(config: &Config) -> String {
    std::env::var(INDEX_ENV)
        .ok()
        .filter(|s| !s.is_empty())
        .or_else(|| Some(config.extensions.index.clone()).filter(|s| !s.is_empty()))
        .unwrap_or_else(|| DEFAULT_INDEX.into())
}

/// `http://` on this computer's loopback, which only someone serving their own index (or a test) has.
fn loopback(url: &str) -> bool {
    url.strip_prefix("http://").is_some_and(|rest| {
        let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
        let host = authority.rsplit_once(':').filter(|(_, p)| p.bytes().all(|b| b.is_ascii_digit())).map_or(authority, |(h, _)| h);
        matches!(host, "127.0.0.1" | "localhost" | "[::1]")
    })
}

/// The path a `file://` URL or a path names, `None` for an address: https://, or http:// on the loopback.
fn local(from: &str) -> Result<Option<PathBuf>> {
    if from.starts_with("https://") || loopback(from) {
        return Ok(None);
    }
    if from.starts_with("http://") {
        return Err(Error::Invalid(format!("{from}: extensions come over https:// only")));
    }
    Ok(Some(paths::expand(from.strip_prefix("file://").unwrap_or(from))))
}

/// Whether an index is on this computer, the only one that may name files and addresses of it.
fn near(index: &str) -> bool {
    loopback(index) || local(index).is_ok_and(|p| p.is_some())
}

/// The bytes at an address, refused past `max`.
async fn get(url: &str, max: u64, label: &str) -> Result<Vec<u8>> {
    let failed = |e: reqwest::Error| Error::Unavailable(format!("{label} could not be fetched: {e}"));
    let too_big = || Error::Invalid(format!("{label} is over {} MB", max / 1_000_000));
    let mut resp = components::client()?.get(url).send().await.and_then(reqwest::Response::error_for_status).map_err(failed)?;
    if resp.content_length().is_some_and(|n| n > max) {
        return Err(too_big());
    }
    let mut body = Vec::new();
    while let Some(chunk) = resp.chunk().await.map_err(failed)? {
        body.extend_from_slice(&chunk);
        if body.len() as u64 > max {
            return Err(too_big());
        }
    }
    Ok(body)
}

pub async fn fetch_index(url: &str) -> Result<Index> {
    let text = match local(url)? {
        Some(path) => std::fs::read_to_string(&path).map_err(|e| Error::Unavailable(format!("{url}: {e}")))?,
        None => String::from_utf8_lossy(&get(url, MAX_INDEX, "the extension index").await?).into_owned(),
    };
    let mut index: Index = serde_json::from_str(&text).map_err(|e| Error::Invalid(format!("the extension index: {}", plain::line(&e.to_string(), 300))))?;
    if index.schema > SCHEMA {
        return Err(Error::Unavailable(format!("the extension index is schema {}, this Universe reads {SCHEMA}: update Universe", index.schema)));
    }
    if !near(url) {
        index.extensions.iter_mut().for_each(|l| l.screenshot = plain::link(&l.screenshot));
    }
    Ok(index)
}

#[derive(Serialize, Deserialize)]
struct Cached {
    url: String,
    index: Index,
}

fn cache_file() -> PathBuf {
    paths::cache_home().join("extensions-index.json")
}

fn save_index(url: &str, index: &Index) {
    let written = serde_json::to_vec(&Cached { url: url.into(), index: index.clone() }).map_err(Error::from).and_then(|bytes| {
        std::fs::create_dir_all(paths::cache_home())?;
        components::write_atomic(&cache_file(), &bytes)
    });
    if let Err(e) = written {
        tracing::warn!("{}: {e}", cache_file().display());
    }
}

/// The list last seen at `url`.
fn cached_index(url: &str) -> Option<Index> {
    let cached: Cached = serde_json::from_slice(&std::fs::read(cache_file()).ok()?).ok()?;
    (cached.url == url).then_some(cached.index)
}

fn sidecar(kind: &str, id: &str) -> PathBuf {
    paths::extensions_dir(kind).join(format!("{id}.json"))
}

fn sidecar_of(dir: &Path) -> Option<Installed> {
    serde_json::from_str(&std::fs::read_to_string(dir.with_extension("json")).ok()?).ok()
}

const WITHDRAWN: &str = "withdrawn from the registry";

fn withdrawn_line(reason: &str) -> String {
    if reason.is_empty() {
        String::new()
    } else {
        format!("{WITHDRAWN}: {reason}")
    }
}

/// Why the extension in `dir` is off because the registry withdrew it, as known on disk now; empty otherwise, and for a folder
/// that is no install.
pub(crate) fn withdrawn_why(kind: &str, dir: &Path) -> String {
    if dir.parent() != Some(paths::extensions_dir(kind).as_path()) {
        return String::new();
    }
    let id = dir.file_name().unwrap_or_default().to_string_lossy().into_owned();
    withdrawn_line(&Known::read().why_installed(&Installed { id, ..sidecar_of(dir).unwrap_or_default() }))
}

fn refuse_withdrawn(id: &str, index: Option<&str>) -> Result<()> {
    match withdrawn_line(&Known::read().why(id, index)) {
        why if why.is_empty() => Ok(()),
        why => Err(Error::Invalid(format!("{id} was {why}"))),
    }
}

/// `url`'s index read again, and what it withdraws kept.
async fn read_index(config: &Config, url: &str) -> Result<Index> {
    let index = fetch_index(url).await?;
    if url == index_url(config) {
        save_index(url, &index);
    }
    let on: std::collections::BTreeSet<String> = installed().into_iter().filter(|i| enabled(config, &i.kind, &i.id)).map(|i| i.id).collect();
    withdrawn::learn(url, &index.removed, |id| on.contains(id));
    Ok(index)
}

/// What an install names: an entry of the index, an https:// URL, or an archive or a folder on disk.
pub enum Origin {
    Listed(Box<Listed>, String),
    Url(String),
    Path(PathBuf),
}

/// `what`: an https:// URL, a `file://` URL or a path holding a `/` (`./now-playing`), else an id of the index.
pub async fn resolve(config: &Config, what: &str) -> Result<Origin> {
    let Some(path) = local(what)? else { return Ok(Origin::Url(what.into())) };
    if what.starts_with("file://") || what.contains('/') {
        if !path.exists() {
            return Err(Error::NotFound(format!("{}: no such archive or folder", path.display())));
        }
        return Ok(Origin::Path(std::fs::canonicalize(&path)?));
    }
    let url = index_url(config);
    let index = read_index(config, &url).await?;
    refuse_withdrawn(what, Some(&url))?;
    let mut listed = index.extensions.into_iter().filter(|e| e.id == what);
    match (listed.next(), listed.next()) {
        (Some(_), Some(_)) => Err(Error::Invalid(format!("the extension index ({url}) lists {what} more than once"))),
        (Some(one), None) => Ok(Origin::Listed(Box::new(one), url)),
        (None, _) => {
            let here = if path.exists() { format!("; ./{what} names the one in this folder") } else { String::new() };
            Err(Error::NotFound(format!("{what} is not in the extension index ({url}){here}")))
        }
    }
}

fn work_dir() -> PathBuf {
    paths::data_home().join("extensions").join(".tmp")
}

/// `dir` held until the file is dropped, `None` when another process holds it.
fn hold(dir: &Path, wait: bool) -> Result<Option<std::fs::File>> {
    use rustix::fs::FlockOperation::{LockExclusive, NonBlockingLockExclusive};
    let file = std::fs::File::open(dir)?;
    match rustix::fs::flock(&file, if wait { LockExclusive } else { NonBlockingLockExclusive }) {
        Ok(()) => Ok(Some(file)),
        Err(rustix::io::Errno::WOULDBLOCK) => Ok(None),
        Err(e) => Err(Error::Io(format!("{}: {e}", dir.display()))),
    }
}

/// A folder of the work dir, gone with it; held, so that `sweep` tells it from a dead process's.
struct Scratch(PathBuf, #[allow(dead_code)] std::fs::File);

impl Scratch {
    fn new() -> Result<Scratch> {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        std::fs::create_dir_all(work_dir())?;
        let work = std::fs::canonicalize(work_dir())?;
        loop {
            let dir = work.join(format!("{}-{}", std::process::id(), NEXT.fetch_add(1, Ordering::Relaxed)));
            match std::fs::create_dir(&dir) {
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                made => made?,
            }
            // A sweep may take it between the two.
            match hold(&dir, false) {
                Ok(Some(held)) if dir.is_dir() => return Ok(Scratch(dir, held)),
                Err(e) if dir.is_dir() => {
                    let _ = std::fs::remove_dir(&dir);
                    return Err(e);
                }
                _ => {}
            }
        }
    }
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// What an install stopped halfway left: its folder of the work dir, and a sidecar written before the folder it is about.
pub(crate) fn sweep() {
    let Ok(work) = std::fs::read_dir(work_dir()) else { return };
    for e in work.flatten() {
        if let Ok(Some(_held)) = hold(&e.path(), false) {
            let gone = if e.path().is_dir() { std::fs::remove_dir_all(e.path()) } else { std::fs::remove_file(e.path()) };
            if let Err(why) = gone {
                tracing::warn!("{}: {why}", e.path().display());
            }
        }
    }
    let Ok(Some(_placing)) = hold(&work_dir(), false) else { return };
    for home in KINDS.map(paths::extensions_dir) {
        for file in std::fs::read_dir(home).into_iter().flatten().flatten().map(|e| e.path()) {
            if file.extension().is_some_and(|e| e == "json") && !file.with_extension("").is_dir() {
                let _ = std::fs::remove_file(&file);
            }
        }
    }
}

enum Packaged {
    Archive(PathBuf, Format),
    Folder(PathBuf),
}

/// An extension fetched and read, nothing of it unpacked yet: that waits for the player's word.
pub struct Staged {
    pub id: String,
    pub kind: &'static str,
    pub name: String,
    pub version: String,
    pub description: String,
    /// The index's word for one it lists, though that names none, else the manifest's.
    pub author: String,
    /// The page of its project, empty when it names none.
    pub source: String,
    pub origin: &'static str,
    pub from: String,
    pub sha256: String,
    /// The install of the same id it takes the place of.
    pub replaces: Option<Installed>,
    peeked: Peeked,
    packaged: Packaged,
    scratch: Scratch,
}

/// The player's word for what a question named and the very bytes behind it: `extension_install` and `extension_update` take it.
fn token(kind: &str, id: &str, name: &str, version: &str, author: &str, sha256: &str) -> String {
    sha_of([kind, id, name, version, author, &sha256.trim().to_lowercase()].join("\n").as_bytes())
}

/// Said before any install, on a line that holds nothing its author wrote.
pub const RIGHTS: &str = "It runs with your rights: your files and your accounts.";

/// Who wrote it; `was`, the author of the one it replaces when that is someone else.
pub fn by(author: &str, was: Option<&str>) -> String {
    let named = |a: &str| if a.is_empty() { "nobody named".to_string() } else { a.to_string() };
    match was {
        Some(was) if was != author => format!("Its author changed: {}, before {}", named(author), named(was)),
        _ if author.is_empty() => "Its author is not named".into(),
        _ => format!("By {author}"),
    }
}

/// Where `url` comes from, as a confirmation names it: its host, or the file.
pub fn host(url: &str) -> String {
    match url.split_once("://") {
        Some(("https" | "http", rest)) => {
            let authority = rest.split(['/', '?', '#', '\\']).next().unwrap_or(rest);
            authority.rsplit('@').next().unwrap_or(authority).to_string()
        }
        _ => url.strip_prefix("file://").unwrap_or(url).to_string(),
    }
}

impl Installed {
    /// The author its install question named, the manifest's for one installed before that was kept.
    fn accepted_author(&self) -> &str {
        self.by.as_deref().unwrap_or(&self.author)
    }
}

impl Staged {
    fn author_changed(&self) -> bool {
        self.replaces.as_ref().is_some_and(|i| i.accepted_author() != self.author)
    }

    fn token(&self) -> String {
        let manifest = || sha_of(self.peeked.manifest.as_bytes());
        let sha = Some(self.sha256.clone()).filter(|s| !s.is_empty()).unwrap_or_else(manifest);
        token(self.kind, &self.id, &self.name, &self.version, &self.author, &sha)
    }

    /// What a confirmation shows before the install, a line each.
    pub fn warning(&self) -> String {
        let from = plain::line(&self.from, 2000);
        let origin = if self.origin == "registry" { format!("Listed in the index at {}", host(&from)) } else { "Unlisted".into() };
        let replaces = self.replaces.as_ref().map(|i| format!("\nReplaces {} {}, installed now", i.name, i.version)).unwrap_or_default();
        let source = if self.source.is_empty() { "No page given for its source".into() } else { format!("Source: {}", self.source) };
        let by = by(&self.author, self.replaces.as_ref().map(Installed::accepted_author));
        format!("{} {}, a {}\n{RIGHTS}\n{by}\n{origin}, from {from}\n{source}{replaces}", self.name, self.version, self.kind)
    }

    pub fn to_json(&self) -> serde_json::Value {
        serde_json::json!({
            "id": self.id, "kind": self.kind, "name": self.name, "version": self.version, "description": self.description,
            "origin": self.origin, "from": self.from, "author": self.author,
        })
    }

    fn unpack(&self) -> Result<PathBuf> {
        let dir = self.scratch.0.join("unpacked");
        match &self.packaged {
            Packaged::Archive(file, format) => unpack::unpack(file, *format, &dir, &self.peeked.root, CAPS)?,
            Packaged::Folder(from) => {
                unpack::copy(from, &dir, CAPS)?;
                if unpack::peek_folder(&dir, |_| false, CAPS)?.manifest != self.peeked.manifest {
                    return Err(Error::Invalid(format!("{} changed while it was being installed", from.display())));
                }
            }
        }
        Ok(dir.join(&self.peeked.root))
    }
}

/// The local archive at `from` copied to `to`: what is asked about is what is unpacked, whatever becomes of the file.
fn take(from: &Path, to: &Path) -> Result<String> {
    use std::io::Read;
    if !std::fs::metadata(from)?.is_file() {
        return Err(Error::Invalid(format!("{}: not an archive", from.display())));
    }
    let copied = std::io::copy(&mut std::fs::File::open(from)?.take(MAX_ARCHIVE + 1), &mut std::fs::File::create(to)?)?;
    if copied > MAX_ARCHIVE {
        return Err(Error::Invalid(format!("{} is over {} MB", from.display(), MAX_ARCHIVE / 1_000_000)));
    }
    digest(to)
}

fn sha_of(bytes: &[u8]) -> String {
    use sha2::Digest;
    sha2::Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect()
}

fn sniff(file: &Path) -> Result<Format> {
    use std::io::Read;
    let mut head = Vec::with_capacity(262);
    std::fs::File::open(file)?.take(262).read_to_end(&mut head)?;
    match head.as_slice() {
        [0x1f, 0x8b, ..] => Ok(Format::TarGz),
        [0xfd, b'7', b'z', b'X', b'Z', 0, ..] => Ok(Format::TarXz),
        [b'P', b'K', 3, 4, ..] => Ok(Format::Zip),
        h if h.get(257..262) == Some(b"ustar") => Ok(Format::Tar),
        _ => Err(Error::Invalid(format!("{}: not a tar or a zip", file.display()))),
    }
}

fn digest(file: &Path) -> Result<String> {
    use sha2::Digest;
    use std::io::Read;
    let (mut f, mut hasher, mut buf) = (std::fs::File::open(file)?, sha2::Sha256::new(), vec![0u8; 1 << 16]);
    loop {
        match f.read(&mut buf)? {
            0 => break,
            n => hasher.update(&buf[..n]),
        }
    }
    Ok(hasher.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

/// A theme has no shipped folder: the built-in looks are universe-ui's, not folders (`BUILTIN_THEMES`).
fn shipped_and_user(kind: &str) -> Option<(Vec<PathBuf>, PathBuf)> {
    match kind {
        "module" => Some((paths::system_module_dirs(), paths::user_modules_dir())),
        "source" => Some((paths::system_source_dirs(), paths::user_sources_dir())),
        "theme" => Some((Vec::new(), paths::user_themes_dir())),
        _ => None,
    }
}

/// Why `id` cannot be installed as a `kind`: one ships with Universe, or the user's own folder holds one.
fn held(kind: &str, id: &str) -> Option<String> {
    let (shipped, user) = shipped_and_user(kind)?;
    let file = format!("{kind}.toml");
    let builtin = kind == "theme" && BUILTIN_THEMES.contains(&id);
    if builtin || crate::modules::read_manifests::<Header>(shipped.into_iter(), &file, |m| &m.id).contains_key(id) {
        return Some(format!("{id} ships with Universe: a {kind} of that id cannot be installed"));
    }
    let own = crate::modules::read_manifests::<Header>(std::iter::once(user.clone()), &file, |m| &m.id);
    own.get(id).map(|(dir, _)| format!("{id} is your own {kind} in {}, which would hide the installed one", dir.display()))
}

fn held_ids(kind: &str) -> std::collections::BTreeSet<String> {
    let Some((shipped, user)) = shipped_and_user(kind) else { return Default::default() };
    let builtin = BUILTIN_THEMES.iter().filter(|_| kind == "theme").map(|t| t.to_string());
    let found = crate::modules::read_manifests::<Header>(shipped.into_iter().chain([user]), &format!("{kind}.toml"), |m| &m.id);
    found.into_keys().chain(builtin).collect()
}

fn other_kind_holds(kind: &str, id: &str) -> Option<String> {
    let mine = installed();
    let holder = KINDS.into_iter().filter(|k| *k != kind).find(|k| held_ids(k).contains(id) || mine.iter().any(|i| i.kind == *k && i.id == id))?;
    Some(format!("{id} is already a {holder}: a {kind} of that id cannot be installed"))
}

fn valid_id(id: &str) -> bool {
    id.starts_with(|c: char| c.is_ascii_lowercase() || c.is_ascii_digit())
        && id.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '_')
}

struct Checked {
    header: Header,
    requires: crate::modules::Requires,
    /// The files the manifest names to run: a source's exe, a module's or a source's hooks.
    programs: Vec<String>,
}

fn check(peeked: &Peeked) -> Result<Checked> {
    let (kind, text) = (peeked.kind, peeked.manifest.as_str());
    let bad = |e: toml::de::Error| {
        let line = e.span().map(|s| format!(" line {}", text[..s.start.min(text.len())].matches('\n').count() + 1)).unwrap_or_default();
        Error::Invalid(format!("{kind}.toml{line}: {}", plain::line(e.message(), 300)))
    };
    let header: Header = toml::from_str(text).map_err(bad)?;
    let hooks = |table: &std::collections::BTreeMap<String, toml::Value>| table.values().filter_map(|v| v.as_str().map(String::from)).collect::<Vec<_>>();
    let (requires, programs) = match kind {
        "module" => {
            let manifest = toml::from_str::<crate::modules::Manifest>(text).map_err(bad)?;
            (manifest.requires, hooks(&manifest.hooks))
        }
        "source" => {
            let manifest = toml::from_str::<crate::sources::Manifest>(text).map_err(bad)?;
            if manifest.exe.is_empty() {
                return Err(Error::Invalid("source.toml names no exe".into()));
            }
            let mut programs = hooks(&manifest.hooks);
            programs.push(manifest.exe);
            (manifest.requires, programs)
        }
        _ => {
            if !peeked.holds(THEME_ENTRY) {
                return Err(Error::Invalid(format!("a theme starts at its {THEME_ENTRY}, which it lacks")));
            }
            Default::default()
        }
    };
    if !valid_id(&header.id) {
        return Err(Error::Invalid(format!("{kind}.toml: id {:?} is not lowercase letters, digits, - and _", plain::line(&header.id, plain::NAME))));
    }
    Ok(Checked { header, requires, programs })
}

/// `origin` fetched into the work dir and read there, not unpacked: one manifest that parses, an id that is free, an api this
/// Universe reads, and what its entry says.
pub async fn prepare(origin: Origin, mut progress: Option<Progress<'_, '_>>, cancel: &AtomicBool) -> Result<Staged> {
    let scratch = Scratch::new()?;
    let file = scratch.0.join("download");
    let taken = |path: PathBuf| {
        let to = file.clone();
        crate::core::blocking(move || take(&path, &to))
    };
    let mut folder = None;
    let (from, sha256, listed) = match origin {
        Origin::Path(path) if path.is_dir() => {
            folder = Some(path.clone());
            (path.to_string_lossy().into_owned(), String::new(), None)
        }
        Origin::Path(path) => (path.to_string_lossy().into_owned(), taken(path).await?, None),
        Origin::Url(url) => {
            let sha = components::fetch(&url, &file, 0, MAX_ARCHIVE, false, &host(&url), &mut progress, cancel).await?;
            (url, sha, None)
        }
        Origin::Listed(listed, index) => {
            let sha = match local(&listed.url)? {
                Some(_) if local(&index)?.is_none() => {
                    return Err(Error::Invalid(format!("{}: the index at {index} names a file on this computer", listed.url)));
                }
                None if loopback(&listed.url) && !near(&index) => {
                    return Err(Error::Invalid(format!("{}: the index at {index} names an address on this computer", listed.url)));
                }
                Some(path) => taken(path).await?,
                None => components::fetch(&listed.url, &file, listed.size, MAX_ARCHIVE, false, &listed.name, &mut progress, cancel).await?,
            };
            if !sha.eq_ignore_ascii_case(listed.sha256.trim()) {
                return Err(Error::Io(format!("{}: sha256 {sha}, not the index's {}", listed.url, plain::line(&listed.sha256, 80))));
            }
            (index, sha, Some(*listed))
        }
    };
    let (packaged, peeked) = crate::core::blocking(move || match folder {
        Some(folder) => {
            let peeked = unpack::peek_folder(&folder, unpack::git, CAPS)?;
            Ok((Packaged::Folder(folder), peeked))
        }
        None => {
            let format = sniff(&file)?;
            let peeked = unpack::peek(&file, format, CAPS)?;
            Ok((Packaged::Archive(file, format), peeked))
        }
    })
    .await?;
    let kind = peeked.kind;
    let Checked { header, requires, .. } = check(&peeked)?;
    let id = header.id.clone();
    let name = if header.name.is_empty() { id.clone() } else { header.name };
    if let Some(l) = &listed {
        if l.id != id || l.kind != kind {
            return Err(Error::Invalid(format!("the index lists {} as a {}, its archive holds the {kind} {id}", l.id, l.kind)));
        }
        if l.version != header.version {
            return Err(Error::Invalid(format!("the index lists {id} {}, its archive holds {id} {}", l.version, header.version)));
        }
        if l.name != name {
            return Err(Error::Invalid(format!("the index names {id} {}, its archive names it {name}", l.name)));
        }
    }
    refuse_withdrawn(&id, listed.as_ref().map(|_| from.as_str()))?;
    let why = crate::modules::incompatible(header.api, &requires);
    if !why.is_empty() {
        return Err(Error::Invalid(format!("{id}: {why}")));
    }
    if let Some(why) = held(kind, &id).or_else(|| other_kind_holds(kind, &id)) {
        return Err(Error::Invalid(why));
    }
    Ok(Staged {
        source: source_of(
            listed.as_ref().map(|l| l.homepage.clone()).filter(|h| !h.is_empty()).unwrap_or(header.homepage),
            listed.as_ref().map_or(from.as_str(), |l| l.url.as_str()),
        ),
        author: listed.as_ref().map_or(header.author, |l| l.author.clone()),
        replaces: installed_of(kind).into_iter().find(|i| i.id == id),
        name,
        id,
        kind,
        version: header.version,
        description: header.description,
        origin: if listed.is_some() { "registry" } else { "unlisted" },
        from,
        sha256,
        peeked,
        packaged,
        scratch,
    })
}

/// What `pack` wrote, and where to propose it.
#[derive(Debug, Serialize)]
pub struct Packed {
    pub id: String,
    pub kind: &'static str,
    pub version: String,
    /// The archive, to attach to a release.
    pub file: PathBuf,
    /// The manifest's picture beside it, empty without one.
    pub screenshot: PathBuf,
    pub sha256: String,
    pub size: u64,
    /// The index's entry, also written to `entry_file`.
    pub entry: String,
    pub entry_file: PathBuf,
    /// What the archive holds, then the hidden files left out of it.
    pub files: Vec<PathBuf>,
    pub left_out: Vec<PathBuf>,
    /// GitHub's "new file" page of the registry, the entry filled in.
    pub submit_url: String,
}

#[derive(Serialize)]
struct Entry<'a> {
    id: &'a str,
    kind: &'a str,
    name: &'a str,
    description: &'a str,
    url: &'a str,
    sha256: &'a str,
    #[serde(skip_serializing_if = "str::is_empty")]
    author: &'a str,
    #[serde(skip_serializing_if = "str::is_empty")]
    license: &'a str,
    #[serde(skip_serializing_if = "str::is_empty")]
    homepage: &'a str,
    #[serde(skip_serializing_if = "str::is_empty")]
    screenshot: &'a str,
}

fn hidden(name: &str) -> bool {
    name.starts_with('.')
}

const KEY_FILES: [&str; 8] = ["pem", "key", "p12", "pfx", "kdbx", "jks", "keystore", "keyring"];
const LOGIN_FILES: [&str; 8] = ["id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", ".netrc", ".npmrc", ".pypirc", ".git-credentials"];
/// What a file that keeps a login is called, before its extension.
const LOGIN_NAMES: [&str; 15] = [
    "secret",
    "secrets",
    "credential",
    "credentials",
    "password",
    "passwords",
    "cookie",
    "cookies",
    "token",
    "access_token",
    "auth_token",
    "api_token",
    "refresh_token",
    "api_key",
    "apikey",
];
/// Files that hold data: a `token.py` or a `cookies.qml` is a program.
const DATA_FILES: [&str; 13] = ["", "json", "toml", "yaml", "yml", "txt", "ini", "conf", "cfg", "xml", "sqlite", "db", "dat"];

/// Why a file looks like it holds a key, a token or a password; `None` for any other.
fn secret(path: &Path) -> Result<Option<&'static str>> {
    use std::io::Read;
    use std::sync::LazyLock;
    static HELD: LazyLock<regex::bytes::RegexSet> = LazyLock::new(|| {
        regex::bytes::RegexSet::new([
            r"-----BEGIN [A-Z0-9 ]{0,40}PRIVATE KEY",
            r"\b(gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{60}|glpat-[A-Za-z0-9_-]{20}|xox[abprs]-[A-Za-z0-9-]{20}|sk-(ant|proj)-[A-Za-z0-9_-]{20}|AKIA[A-Z0-9]{16}\b)",
            r"# (Netscape )?HTTP Cookie File",
        ])
        .expect("patterns of ours")
    });
    // A line of YAML, of an .ini or of a .toml: a value in quotes or of one word, no reference, no block.
    static LINE: LazyLock<regex::bytes::Regex> = LazyLock::new(|| {
        regex::bytes::Regex::new(
            r#"(?mi)^[ \t]*(?:-[ \t]+)?["']?(?:[\w.-]*[_.-])?(?:password|passwd|passphrase|token|secret|(?:api|secret|access|private)[_-]?key)["']?[ \t]*[:=][ \t]*(?:"([^"\s$<{\[*|>&!%#][^"\r\n]{4,})"|'([^'\s$<{\[*|>&!%#][^'\r\n]{4,})'|([^\s"'$<{\[*|>&!%#][^\s"']{4,}))[ \t]*,?[ \t]*(?:[#;].*)?\r?$"#,
        )
        .expect("a pattern of ours")
    });
    // The same in JSON, which needs no line of its own.
    static PAIR: LazyLock<regex::bytes::Regex> = LazyLock::new(|| {
        regex::bytes::Regex::new(
            r#""(?:client_secret|access_token|refresh_token|private_key|password|api_key|token)"\s*:\s*"([^"\s$<{\[*|>&!%#][^"\r\n]{4,})""#,
        )
        .expect("a pattern of ours")
    });
    // What a schema puts there.
    const NO_VALUE: [&str; 10] = ["string", "password", "secret", "passphrase", "required", "optional", "changeme", "integer", "boolean", "false"];
    const WHY: [&str; 4] = ["it holds a private key", "it holds an access token", "it holds a browser's cookies", "it holds a login"];
    // A translation's words for such a field: a value of these alone is its label.
    #[rustfmt::skip]
    const LABELS: [&str; 81] = [
        "password", "passphrase", "token", "secret", "key", "api", "access", "private", "your", "the", "enter", "mot", "de",
        "passe", "phrase", "secrète", "jeton", "clé", "clef", "d", "accès", "l", "privée", "votre", "passwort", "kennwort",
        "geheimnis", "schlüssel", "zugriffstoken", "zugangstoken", "geheimer", "privater", "contraseña", "clave", "secreta",
        "secreto", "acceso", "privada", "ficha", "palabra", "senha", "chave", "segredo", "acesso", "palavra", "parola", "chiave",
        "segreta", "segreto", "accesso", "privata", "gettone", "wachtwoord", "sleutel", "geheim", "toegangstoken", "lösenord",
        "nyckel", "hemlighet", "adgangskode", "passord", "nøgle", "nøkkel", "salasana", "avain", "hasło", "klucz", "heslo",
        "klíč", "jelszó", "şifre", "anahtar", "пароль", "токен", "ключ", "секрет", "密码", "密碼", "パスワード", "비밀번호", "トークン",
    ];
    fn label(value: &str) -> bool {
        let words: Vec<_> = value.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).map(str::to_lowercase).collect();
        !words.is_empty() && words.iter().all(|w| LABELS.contains(&&**w))
    }
    // More than the longest pattern matches.
    const OVERLAP: usize = 256;

    let name = path.file_name().unwrap_or_default().to_string_lossy().to_lowercase();
    let (stem, ext) = name.trim_start_matches('.').rsplit_once('.').unwrap_or((name.trim_start_matches('.'), ""));
    if [".example", ".sample", ".template"].iter().any(|s| name.ends_with(s)) {
        // Its content is still read: a sample filled in is no sample.
    } else if name == "env" || ext == "env" || name == ".env" || name.starts_with(".env.") {
        return Ok(Some("a file of that name keeps settings and passwords"));
    } else if KEY_FILES.contains(&ext) || LOGIN_FILES.contains(&&*name) {
        return Ok(Some("a file of that name keeps a key or a login"));
    } else if DATA_FILES.contains(&ext) && (LOGIN_NAMES.contains(&&*stem.replace('-', "_")) || stem.replace('-', "_").starts_with("client_secret")) {
        return Ok(Some("a file of that name keeps a login"));
    }
    let data = DATA_FILES.contains(&ext);
    let (mut file, mut held, mut chunk) = (std::fs::File::open(path)?, Vec::new(), vec![0u8; 1 << 20]);
    loop {
        let n = file.read(&mut chunk)?;
        if n == 0 {
            return Ok(None);
        }
        held.extend_from_slice(&chunk[..n]);
        // A program may name the fields of a login it reads.
        if let Some(found) = HELD.matches(&held).into_iter().next() {
            return Ok(Some(WHY[found]));
        }
        let held_word = |c: regex::bytes::Captures| {
            let value = c.iter().skip(1).flatten().next().map(|m| String::from_utf8_lossy(m.as_bytes())).unwrap_or_default();
            !NO_VALUE.iter().any(|w| value.eq_ignore_ascii_case(w)) && !label(value.trim_end_matches(','))
        };
        if data && LINE.captures_iter(&held).chain(PAIR.captures_iter(&held)).any(held_word) {
            return Ok(Some(WHY[3]));
        }
        held.drain(..held.len().saturating_sub(OVERLAP));
    }
}

/// What `pack` puts in the archive and the hidden files it leaves out, by their path under `dir`.
fn packing(dir: &Path) -> Result<(Vec<PathBuf>, Vec<PathBuf>)> {
    let packed = unpack::tree(dir, hidden, CAPS)?;
    let mut left = Vec::new();
    for folder in std::iter::once(PathBuf::new()).chain(packed.iter().filter(|p| dir.join(p).symlink_metadata().is_ok_and(|m| m.is_dir())).cloned()) {
        let names = std::fs::read_dir(dir.join(&folder))?.flatten().map(|e| e.file_name().to_string_lossy().into_owned());
        left.extend(names.filter(|n| hidden(n) && n != ".git").map(|n| folder.join(n)));
    }
    left.sort();
    for path in packed.iter().chain(&left) {
        let full = dir.join(path);
        if let Some(why) = if full.is_file() { secret(&full)? } else { None } {
            return Err(Error::Invalid(format!("{} looks like a secret, {why}: take it out of the folder before packing it", path.display())));
        }
        if full.is_symlink() && packed.contains(path) {
            let to = std::fs::canonicalize(&full)?;
            if to.strip_prefix(dir).is_ok_and(|rel| rel.iter().any(|p| hidden(&p.to_string_lossy()))) {
                return Err(Error::Invalid(format!("{} links to a hidden file, which is left out", path.display())));
            }
        }
    }
    Ok((packed, left))
}

/// The manifest's own words, refused where the registry refuses them: what the app shows of them is then what they are.
fn written(peeked: &Peeked) -> Result<()> {
    let refuse = |why: String| Err(Error::Invalid(format!("{}.toml: {why}", peeked.kind)));
    let table: toml::Table = peeked.manifest.parse().map_err(|_| Error::Invalid(format!("{}.toml does not parse", peeked.kind)))?;
    for (field, max) in
        [("name", plain::NAME), ("version", plain::VERSION), ("description", plain::DESCRIPTION), ("author", plain::NAME), ("license", plain::NAME)]
    {
        let text = table.get(field).and_then(|v| v.as_str()).unwrap_or_default();
        if plain::line(text, max) != text {
            return refuse(format!("{field} is not one plain line of at most {max} characters, without < or >"));
        }
    }
    let homepage = table.get("homepage").and_then(|v| v.as_str()).unwrap_or_default();
    if plain::link(homepage) != homepage {
        return refuse("homepage is not an https:// address".into());
    }
    if peeked.manifest.contains(STARTER_REPO) {
        return refuse(format!("{STARTER_REPO} is the starter's: put your GitHub repository there"));
    }
    Ok(())
}

/// The GitHub `owner/repo` an address names, if it does.
fn github_repo(url: &str) -> Option<String> {
    let mut parts = url.strip_prefix("https://github.com/")?.split('/').filter(|p| !p.is_empty());
    Some(format!("{}/{}", parts.next()?, parts.next()?.trim_end_matches(".git")))
}

/// The folder checked as the registry checks it, then written to `out` as the archive, its picture and its entry; without
/// one, to the current folder, or beside the packed one when that is the current one or holds it. `url`: where the archive will be downloaded from, else a release of the manifest's `homepage` is guessed.
pub fn pack(folder: &Path, out: Option<&Path>, url: Option<&str>) -> Result<Packed> {
    let folder = std::fs::canonicalize(folder).map_err(|e| Error::NotFound(format!("{}: {e}", folder.display())))?;
    let peeked = unpack::peek_folder(&folder, hidden, CAPS)?;
    let Checked { header, requires, programs } = check(&peeked)?;
    written(&peeked)?;
    let (dir, kind) = (folder.join(&peeked.root), peeked.kind);
    let refuse = |why: String| Err(Error::Invalid(format!("{kind}.toml: {why}")));
    let Header { id, name, version, description, author, license, screenshot, homepage, api } = header;
    for (field, value) in [("name", &name), ("version", &version), ("description", &description)] {
        if value.trim().is_empty() {
            return refuse(format!("it needs a {field}"));
        }
    }
    if !version.bytes().all(|b| b.is_ascii_alphanumeric() || b".+-_".contains(&b)) {
        return refuse(format!("version {version:?} holds more than letters, digits, . + - _"));
    }
    let why = crate::modules::incompatible(api, &requires);
    if !why.is_empty() {
        return refuse(why);
    }
    let refuse_url = |why: &str| Err(Error::Invalid(format!("--url {}: {why}", url.unwrap_or_default())));
    match url {
        Some(u) if u.contains(STARTER_REPO) => return refuse_url("put your GitHub repository there"),
        Some(u) if plain::link(u) != u && !loopback(u) => return refuse_url("not an https:// address"),
        None if github_repo(&homepage).is_none() => {
            return refuse(
                "homepage is not your GitHub repository (https://github.com/you/your-addon): write it there, or pass --url with the archive's address".into(),
            );
        }
        _ => {}
    }
    let shipped = |ids: Vec<PathBuf>| crate::modules::read_manifests::<Header>(ids.into_iter(), &format!("{kind}.toml"), |m| &m.id).contains_key(&id);
    if (kind == "theme" && BUILTIN_THEMES.contains(&id.as_str())) || shipped_and_user(kind).is_some_and(|(folders, _)| shipped(folders)) {
        return refuse(format!("{id} ships with Universe: take another id"));
    }
    for program in &programs {
        use std::os::unix::fs::PermissionsExt;
        if !std::fs::metadata(dir.join(program)).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0) {
            return refuse(format!("{program} is not a program in the folder (chmod +x)"));
        }
    }
    let picture = match screenshot.as_str() {
        "" => None,
        rel => Some(within(&dir, rel).ok_or_else(|| Error::Invalid(format!("{kind}.toml: screenshot {rel} is not a file of the folder")))?),
    };
    if let Some(file) = &picture {
        if digest(file)? == STARTER_PICTURE {
            return refuse(format!("{screenshot} is still the starter's picture: replace it with one of your theme"));
        }
        read_picture(file)?;
    }
    let (files, left_out) = packing(&dir)?;
    let out = match out {
        Some(out) => {
            std::fs::create_dir_all(out)?;
            std::fs::canonicalize(out)?
        }
        None => std::env::current_dir().and_then(std::fs::canonicalize).map(|here| {
            let beside = folder.parent().filter(|_| here.starts_with(&dir));
            beside.map(PathBuf::from).unwrap_or(here)
        })?,
    };
    if out.starts_with(&dir) {
        return Err(Error::Invalid(format!("{} is inside the folder being packed: pass another --out", out.display())));
    }

    let mut tar = tar::Builder::new(flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::best()));
    tar.follow_symlinks(false);
    for relative in &files {
        tar.append_path_with_name(dir.join(relative), Path::new(&id).join(relative))?;
    }
    let bytes = tar.into_inner()?.finish()?;
    if bytes.len() as u64 > MAX_ARCHIVE {
        return Err(Error::Invalid(format!("the archive is over {} MB, more than the registry takes", MAX_ARCHIVE / 1_000_000)));
    }
    let archive = format!("{id}-{version}.tar.gz");
    let file = out.join(&archive);
    components::write_atomic(&file, &bytes)?;
    let sha256 = digest(&file)?;

    let url = url.map(String::from).unwrap_or_else(|| {
        let repo = github_repo(&homepage).unwrap_or_default();
        format!("https://github.com/{repo}/releases/download/v{version}/{archive}")
    });
    let (mut shot, mut shot_url) = (PathBuf::new(), String::new());
    if let Some(from) = picture {
        let ext = from.extension().and_then(|e| e.to_str()).unwrap_or("png");
        let asset = format!("{id}-{version}.{ext}");
        shot = out.join(&asset);
        std::fs::copy(&from, &shot)?;
        shot_url = url.rsplit_once('/').map(|(base, _)| format!("{base}/{asset}")).unwrap_or_default();
    }
    let entry = toml::to_string(&Entry {
        id: &id,
        kind,
        name: &name,
        description: &description,
        url: &url,
        sha256: &sha256,
        author: &author,
        license: &license,
        homepage: &homepage,
        screenshot: &shot_url,
    })
    .map_err(|e| Error::Invalid(e.to_string()))?;
    let entry_file = out.join(format!("{id}.toml"));
    if entry_file == dir.join(format!("{kind}.toml")) {
        return Err(Error::Invalid(format!("{} would be overwritten: pass another --out", entry_file.display())));
    }
    components::write_atomic(&entry_file, entry.as_bytes())?;
    const COMPONENT: &percent_encoding::AsciiSet = &percent_encoding::NON_ALPHANUMERIC.remove(b'-').remove(b'_').remove(b'.').remove(b'~');
    let encoded = |text: &str| percent_encoding::utf8_percent_encode(text, COMPONENT).to_string();
    let submit_url = format!("{PROPOSE}?filename={}&value={}", encoded(&format!("extensions/{id}.toml")), encoded(&entry));
    Ok(Packed { id, kind, version, file, screenshot: shot, sha256, size: bytes.len() as u64, entry, entry_file, files, left_out, submit_url })
}

/// `new` where `old` is, in one step where the filesystem has it; what was there ends in the scratch folder.
fn swap(new: &Path, old: &Path, scratch: &Path) -> std::io::Result<()> {
    use rustix::fs::{renameat_with, RenameFlags, CWD};
    if renameat_with(CWD, new, CWD, old, RenameFlags::EXCHANGE).is_ok() {
        return Ok(());
    }
    let aside = scratch.join("old");
    std::fs::rename(old, &aside)?;
    std::fs::rename(new, old).inspect_err(|_| {
        let _ = std::fs::rename(&aside, old);
    })
}

/// Unpacked, then put over what was installed under the same id. The sidecar goes first: a stop in between leaves none missing.
fn place(staged: Staged) -> Result<Installed> {
    refuse_withdrawn(&staged.id, (staged.origin == "registry").then_some(staged.from.as_str()))?;
    let dir = staged.unpack()?;
    let home = paths::extensions_dir(staged.kind);
    std::fs::create_dir_all(&home)?;
    let _placing = hold(&work_dir(), true)?;
    let (dest, beside) = (home.join(&staged.id), sidecar(staged.kind, &staged.id));
    let installed = Installed {
        id: staged.id.clone(),
        kind: staged.kind.into(),
        name: staged.name.clone(),
        version: staged.version.clone(),
        origin: staged.origin.into(),
        from: staged.from.clone(),
        sha256: staged.sha256.clone(),
        installed_at: components::now(),
        by: Some(staged.author.clone()),
        ..Installed::default()
    };
    let before = std::fs::read(&beside).ok();
    components::write_atomic(&beside, &serde_json::to_vec_pretty(&installed)?)?;
    let moved = if dest.symlink_metadata().is_ok() { swap(&dir, &dest, &staged.scratch.0) } else { std::fs::rename(&dir, &dest) };
    if let Err(e) = moved {
        let _ = match before {
            Some(bytes) => components::write_atomic(&beside, &bytes),
            None => std::fs::remove_file(&beside).map_err(Error::from),
        };
        return Err(e.into());
    }
    tracing::info!("{} {} {} installed in {}", staged.kind, staged.id, staged.version, dest.display());
    Ok(installed)
}

/// `registry` or `unlisted` for an installed extension's folder, `local` for the user's own, `builtin` for a shipped one.
pub fn origin_of(kind: &str, dir: &Path) -> String {
    if shipped_and_user(kind).is_some_and(|(_, user)| dir.parent() == Some(user.as_path())) {
        return "local".into();
    }
    if dir.parent() != Some(paths::extensions_dir(kind).as_path()) {
        return "builtin".into();
    }
    let sidecar = std::fs::read_to_string(dir.with_extension("json")).ok().and_then(|s| serde_json::from_str::<Installed>(&s).ok());
    sidecar.map(|i| i.origin).filter(|o| !o.is_empty()).unwrap_or_else(|| "unlisted".into())
}

/// By kind, then id; a folder without its sidecar reads as unlisted, from nowhere.
pub fn installed() -> Vec<Installed> {
    KINDS.into_iter().flat_map(installed_of).collect()
}

/// By id.
pub fn installed_of(kind: &str) -> Vec<Installed> {
    let known = Known::read();
    let mut found = installed_in(kind, paths::extensions_dir(kind));
    found.iter_mut().for_each(|i| i.withdrawn = known.why_installed(i));
    found
}

fn installed_in(kind: &str, home: PathBuf) -> Vec<Installed> {
    let found = crate::modules::read_manifests::<Header>(std::iter::once(home.clone()), &format!("{kind}.toml"), |m| &m.id);
    found
        .into_iter()
        .map(|(id, (dir, header))| {
            let sidecar = std::fs::read_to_string(home.join(format!("{id}.json"))).ok().and_then(|s| serde_json::from_str::<Installed>(&s).ok());
            let mut i = sidecar.unwrap_or_else(|| Installed { origin: "unlisted".into(), ..Installed::default() });
            i.name = if header.name.is_empty() { id.clone() } else { header.name };
            (i.id, i.kind, i.version, i.api, i.description) = (id, kind.into(), header.version, header.api, header.description);
            (i.author, i.license, i.homepage, i.screenshot, i.dir) = (header.author, header.license, header.homepage, header.screenshot, dir);
            i
        })
        .collect()
}

/// A file inside `dir` that `rel` names, `None` when it leaves the folder or is not there.
fn within(dir: &Path, rel: &str) -> Option<PathBuf> {
    use std::path::Component;
    let rel = Path::new(rel);
    let inside = !rel.as_os_str().is_empty() && rel.components().all(|c| matches!(c, Component::Normal(_) | Component::CurDir));
    Some(dir.join(rel)).filter(|p| inside && p.is_file())
}

/// The installed themes and those in the user's own folder, which win on the same id; by id.
pub fn all_themes() -> Vec<Installed> {
    let own = installed_in("theme", paths::user_themes_dir()).into_iter().map(|i| Installed { origin: "local".into(), ..i });
    let by_id: std::collections::BTreeMap<String, Installed> = installed_of("theme").into_iter().chain(own).map(|i| (i.id.clone(), i)).collect();
    by_id.into_values().collect()
}

pub fn themes() -> Vec<serde_json::Value> {
    let path = |p: Option<PathBuf>| p.map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
    all_themes()
        .into_iter()
        .map(|i| {
            serde_json::json!({
                "id": i.id, "name": i.name, "version": i.version, "description": i.description, "author": i.author,
                "license": i.license, "origin": i.origin, "dir": i.dir.to_string_lossy(),
                "entry": path(within(&i.dir, THEME_ENTRY)), "overlay": path(within(&i.dir, THEME_OVERLAY)), "screenshot": path(within(&i.dir, &i.screenshot)),
                "incompatible": Some(withdrawn_line(&i.withdrawn)).filter(|w| !w.is_empty()).or_else(|| unsupported(i.api)).unwrap_or_default(),
            })
        })
        .collect()
}

fn take_out(kind: &str, id: &str) -> Result<()> {
    let home = paths::extensions_dir(kind);
    let scratch = Scratch::new()?;
    let _placing = hold(&work_dir(), true)?;
    std::fs::rename(home.join(id), scratch.0.join(id))?;
    match std::fs::remove_file(home.join(format!("{id}.json"))) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
        _ => Ok(()),
    }
}

/// Whether the index's `listed` version replaces the `installed` one: a higher X.Y.Z, or any other one when either is not X.Y.Z.
fn newer(listed: &str, installed: &str) -> bool {
    match (crate::modules::version(listed), crate::modules::version(installed)) {
        (Some(l), Some(i)) => l > i,
        _ => listed != installed,
    }
}

/// The page of `url`'s project: a release asset's repository on GitHub, else the address itself.
fn project_page(url: &str) -> String {
    let url = &plain::link(url);
    let repo = url.strip_prefix("https://github.com/").and_then(|p| p.split_once("/releases/")).map(|(repo, _)| format!("https://github.com/{repo}"));
    repo.unwrap_or_else(|| if url.starts_with("https://") { url.into() } else { String::new() })
}

/// Where to read what an extension runs: the `homepage` it gives, else the project its archive at `url` belongs to.
fn source_of(homepage: String, url: &str) -> String {
    if homepage.is_empty() {
        project_page(url)
    } else {
        homepage
    }
}

/// The picture a list shows: the index's address, else the installed theme's own file.
fn picture_of(listed: Option<&Listed>, mine: Option<&Installed>) -> String {
    let online = listed.map(|l| l.screenshot.clone()).unwrap_or_default();
    if !online.is_empty() {
        return online;
    }
    mine.and_then(|i| within(&i.dir, &i.screenshot)).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default()
}

fn row(listed: Option<&Listed>, mine: Option<&Installed>, enabled: bool) -> serde_json::Value {
    let pick = |l: fn(&Listed) -> &String, i: fn(&Installed) -> &String| mine.map(i).or(listed.map(l)).cloned().unwrap_or_default();
    // The registry checked what its entry says; the installed manifest stands where it says nothing, or came from elsewhere.
    let known = listed.filter(|_| mine.is_none_or(|i| i.origin == "registry"));
    let said = |l: fn(&Listed) -> &String, i: fn(&Installed) -> &String| known.map(l).filter(|v| !v.is_empty()).or(mine.map(i)).cloned().unwrap_or_default();
    let api = mine.map(|i| i.api).or(listed.map(|l| l.api)).unwrap_or_default();
    let update = match (listed, mine) {
        (Some(l), Some(i)) if i.origin == "registry" && newer(&l.version, &i.version) && unsupported(l.api).is_none() => l.version.clone(),
        _ => String::new(),
    };
    let homepage = said(|l| &l.homepage, |i| &i.homepage);
    let author = said(|l| &l.author, |i| &i.author);
    let by = match (listed, mine) {
        (Some(l), Some(i)) if !update.is_empty() => by(&l.author, Some(i.accepted_author())),
        (Some(l), None) => by(&l.author, None),
        _ => by(&author, None),
    };
    let source = source_of(homepage.clone(), listed.map(|l| l.url.as_str()).or(mine.map(|i| i.from.as_str())).unwrap_or_default());
    serde_json::json!({
        "id": pick(|l| &l.id, |i| &i.id),
        "kind": pick(|l| &l.kind, |i| &i.kind),
        "name": pick(|l| &l.name, |i| &i.name),
        "description": pick(|l| &l.description, |i| &i.description),
        "version": listed.map(|l| l.version.clone()).unwrap_or_else(|| pick(|l| &l.version, |i| &i.version)),
        "author": author,
        "trust": RIGHTS,
        "by": by,
        "token": listed.map(|l| token(&l.kind, &l.id, &l.name, &l.version, &l.author, &l.sha256)).unwrap_or_default(),
        "license": said(|l| &l.license, |i| &i.license),
        "homepage": homepage,
        "source": source,
        "screenshot": picture_of(listed, mine),
        "size": listed.map(|l| l.size).unwrap_or(0),
        "listed": listed.is_some(),
        "installed": mine.is_some(),
        "installed_version": mine.map(|i| i.version.clone()).unwrap_or_default(),
        "origin": mine.map(|i| i.origin.clone()).unwrap_or_default(),
        "from": mine.map(|i| i.from.clone()).unwrap_or_default(),
        "update": update,
        "enabled": enabled,
        "incompatible": unsupported(api).unwrap_or_default(),
        "withdrawn": mine.map(|i| i.withdrawn.clone()).unwrap_or_default(),
    })
}

fn notice_rows(withdrawn: &[Installed]) -> Vec<serde_json::Value> {
    withdrawn.iter().map(|i| serde_json::json!({"id": i.id, "kind": i.kind, "name": i.name, "reason": i.withdrawn})).collect()
}

/// A PNG or a JPEG of a size a list can draw: a few kilobytes can announce a picture of gigabytes.
fn drawable(bytes: &[u8]) -> bool {
    let read = image::ImageReader::new(std::io::Cursor::new(bytes)).with_guessed_format();
    let side = |n: u32| (1..=MAX_SIDE).contains(&n);
    read.ok().filter(|r| r.format().is_some()).and_then(|r| r.into_dimensions().ok()).is_some_and(|(w, h)| side(w) && side(h))
}

fn read_picture(path: &Path) -> Result<Vec<u8>> {
    use std::io::Read;
    let mut bytes = Vec::new();
    if std::fs::metadata(path)?.is_file() {
        std::fs::File::open(path)?.take(MAX_PICTURE + 1).read_to_end(&mut bytes)?;
    }
    if bytes.len() as u64 > MAX_PICTURE || !drawable(&bytes) {
        return Err(Error::Invalid(format!("the picture is no PNG or JPEG under {} MB and {MAX_SIDE} pixels a side", MAX_PICTURE / 1_000_000)));
    }
    Ok(bytes)
}

/// The cached copy of a picture the index names, downloaded on its first ask.
pub async fn picture(url: &str) -> Result<PathBuf> {
    if let Some(path) = local(url)? {
        read_picture(&path)?;
        return Ok(path);
    }
    let dest = paths::cache_home().join("extension-pictures").join(&sha_of(url.as_bytes())[..32]);
    if read_picture(&dest).is_err() {
        let bytes = get(url, MAX_PICTURE, "the picture").await?;
        if !drawable(&bytes) {
            return Err(Error::Invalid(format!("the picture is no PNG or JPEG under {MAX_SIDE} pixels a side")));
        }
        std::fs::create_dir_all(dest.parent().unwrap_or(&dest))?;
        components::write_atomic(&dest, &bytes)?;
    }
    Ok(dest)
}

pub struct Update {
    pub was: Installed,
    pub staged: Result<Staged>,
    /// Whether what was accepted at its install no longer says enough: the link's bytes or the author changed.
    pub asks: bool,
}

/// The row of one fetched that waits for the player's word: it is not what they accepted.
pub fn waiting(staged: &Staged) -> serde_json::Value {
    let was = staged.replaces.as_ref();
    serde_json::json!({"id": staged.id, "kind": staged.kind, "name": staged.name, "version": staged.version, "changed": true,
        "installed_version": was.map(|i| i.version.as_str()).unwrap_or_default(), "token": staged.token(), "from": staged.from,
        "source": staged.source, "trust": RIGHTS, "by": by(&staged.author, was.map(Installed::accepted_author)), "author_changed": staged.author_changed()})
}

/// `*`, or the very token.
fn takes(accept: &str, staged: &Staged) -> bool {
    accept == "*" || accept.trim().eq_ignore_ascii_case(&staged.token())
}

pub fn failed(was: &Installed, e: &Error) -> serde_json::Value {
    tracing::warn!("{} {}: {e}", was.kind, was.id);
    serde_json::json!({"id": was.id, "kind": was.kind, "name": was.name, "version": was.version, "error": e.to_string()})
}

fn enabled(config: &Config, kind: &str, id: &str) -> bool {
    match kind {
        "module" => config.modules.enabled.iter().any(|e| e == id),
        "source" => config.sources.enabled.iter().any(|e| e == id),
        _ => false,
    }
}

impl Core {
    /// The index, kept for when it cannot be reached, and what it withdraws turned off.
    async fn refresh_index(&self, url: &str) -> Result<Index> {
        let config = self.config.read().await.clone();
        let index = read_index(&config, url).await?;
        self.withdrawn_off().await;
        Ok(index)
    }

    /// What is known withdrawn taken out of what is enabled, so that lifting a withdrawal starts nothing.
    async fn withdrawn_off(&self) {
        let differs = |kind: &str, dir: &Path, incompatible: &str| !withdrawn_why(kind, dir).is_empty() != incompatible.starts_with(WITHDRAWN);
        let stale = self.modules.read().await.iter().any(|m| differs("module", &m.dir, &m.incompatible))
            || self.sources.read().await.iter().any(|s| differs("source", &s.dir, &s.incompatible));
        for i in installed().into_iter().filter(|i| !i.withdrawn.is_empty()) {
            let hidden = match i.kind.as_str() {
                "module" => self.modules.read().await.iter().any(|m| m.id() == i.id && m.dir != i.dir),
                _ => self.sources.read().await.iter().any(|s| s.id() == i.id && s.dir != i.dir),
            };
            if hidden {
                continue;
            }
            self.stop_service(&i.id).await;
            if !enabled(&*self.config.read().await, &i.kind, &i.id) {
                continue;
            }
            let off = if i.kind == "module" { self.enable_module(&i.id, false).await } else { self.enable_source(&i.id, false).await };
            if let Err(e) = off {
                tracing::warn!("{} stays in config.toml's enabled list: {e}", i.id);
            }
        }
        if stale {
            self.reload_modules().await;
            self.reload_all().await;
        }
    }

    /// The lists of withdrawals read again, no request when nothing is installed, and applied; at a launch (`launched`) those
    /// alone last read over six hours ago. One that cannot be reached leaves what is known.
    pub async fn extension_refresh(&self, launched: bool) {
        self.withdrawn_off().await;
        for url in self.lists_to_read(launched).await {
            if let Err(e) = self.refresh_index(&url).await {
                tracing::warn!("withdrawn extensions: {e}");
            }
        }
    }

    async fn lists_to_read(&self, launched: bool) -> Vec<String> {
        let current = index_url(&*self.config.read().await);
        let from = |i: Installed| if i.origin == "registry" && !i.from.is_empty() { i.from } else { current.clone() };
        let urls: std::collections::BTreeSet<String> = installed().into_iter().map(from).collect();
        let known = Known::read();
        urls.into_iter().filter(|url| !launched || known.older(url, withdrawn::OLD)).collect()
    }

    /// What `id`'s post-launch hook runs beside the game, stopped.
    pub(crate) async fn stop_service(&self, id: &str) {
        let Some(marker) = crate::session::read_marker() else { return };
        let unit = format!("{}.service", crate::modules::unit_name(id, "post-launch", &marker.current.session_id));
        if self.host.units.is_active(&unit).await {
            if let Err(e) = self.host.units.stop_unit(&unit).await {
                tracing::warn!("{id} was withdrawn and still runs: {e}");
            }
        }
    }

    /// `extension_refresh` at a launch, in a unit of its own that outlives this process; none when no list is old.
    pub async fn extension_refresh_apart(&self, session_id: &str) {
        if self.lists_to_read(true).await.is_empty() {
            return;
        }
        let mut env = crate::core::passthrough_env();
        env.extend(REQUEST_ENV.into_iter().filter_map(|k| Some((k.to_string(), std::env::var(k).ok()?))));
        let spec = crate::host::UnitSpec {
            name: format!("universe-withdrawn-{session_id}"),
            description: "Universe withdrawn add-ons".into(),
            program: paths::self_exe().to_string_lossy().into(),
            args: vec!["withdrawn-refresh".into()],
            env,
            ..Default::default()
        };
        if let Err(e) = self.host.units.start(&spec).await {
            tracing::warn!("withdrawn extensions: {e}");
        }
    }

    /// The installed ones withdrawn that no app has told the player about yet.
    pub fn extension_untold(&self) -> Vec<serde_json::Value> {
        notice_rows(&withdrawn::untold(installed()))
    }

    /// The player has seen `ids` named as withdrawn: no app says it again.
    pub fn extension_told(&self, ids: &[String]) {
        withdrawn::tell(installed(), ids);
    }

    pub async fn extension_sweep(&self, launched: bool) -> Result<Vec<serde_json::Value>> {
        self.extension_refresh(launched).await;
        Ok(self.extension_untold())
    }

    /// The index's modules, sources and themes, then the installed ones it does not list, by kind then name. Offline, the
    /// list last seen, `index.stale`.
    pub async fn extensions(&self) -> Result<serde_json::Value> {
        let url = index_url(&*self.config.read().await);
        let (index, error, stale) = match self.refresh_index(&url).await {
            Ok(index) => (index, String::new(), false),
            Err(e) => {
                let cached = cached_index(&url);
                let stale = cached.is_some();
                (cached.unwrap_or_default(), e.to_string(), stale)
            }
        };
        let config = self.config.read().await.clone();
        let enabled = |kind: &str, id: &str| enabled(&config, kind, id);
        let mine: Vec<Installed> = installed().into_iter().filter(|i| i.kind != "theme").chain(all_themes()).collect();
        let held: std::collections::BTreeSet<String> = KINDS.into_iter().flat_map(held_ids).collect();
        let taken = |l: &Listed| held.contains(&l.id) || mine.iter().any(|i| i.kind != l.kind && i.id == l.id);
        let gone = |l: &Listed| index.removed.iter().any(|r| r.id == l.id);
        let shown: Vec<&Listed> = index.extensions.iter().filter(|l| valid_id(&l.id) && KINDS.contains(&l.kind.as_str()) && !taken(l) && !gone(l)).collect();
        let mut rows: Vec<serde_json::Value> =
            shown.iter().map(|l| row(Some(l), mine.iter().find(|i| i.kind == l.kind && i.id == l.id), enabled(&l.kind, &l.id))).collect();
        for i in mine.iter().filter(|i| !shown.iter().any(|l| l.kind == i.kind && l.id == i.id)) {
            rows.push(row(None, Some(i), enabled(&i.kind, &i.id)));
        }
        rows.sort_by_key(|r| (r["kind"].as_str().unwrap_or_default().to_string(), r["name"].as_str().unwrap_or_default().to_lowercase()));
        Ok(serde_json::json!({"index": {"url": url, "error": error, "stale": stale}, "extensions": rows, "withdrawn": self.extension_untold()}))
    }

    /// `accept`: the `token` of the row whose install question was accepted, or `*` for whatever is there. Another entry since
    /// installs nothing: its row comes back, `changed`, to ask about.
    pub async fn extension_install(&self, what: &str, accept: &str, progress: Option<Progress<'_, '_>>) -> Result<serde_json::Value> {
        if accept.is_empty() {
            return Err(Error::Invalid(format!("{what} runs programs as you: its install waits to be accepted")));
        }
        let config = self.config.read().await.clone();
        let origin = resolve(&config, what).await?;
        let staged = prepare(origin, progress, &AtomicBool::new(false)).await?;
        if !takes(accept, &staged) {
            return Ok(waiting(&staged));
        }
        self.extension_place(staged).await
    }

    pub async fn extension_place(&self, staged: Staged) -> Result<serde_json::Value> {
        if let Some(c) = self.current().await.filter(|_| paths::extensions_dir(staged.kind).join(&staged.id).exists()) {
            return Err(Error::Busy(format!("{} is running: replacing {} waits until it ends", c.title, staged.id)));
        }
        let i = crate::core::blocking(move || place(staged)).await?;
        if i.kind != "theme" {
            self.reload_modules().await;
            self.reload_all().await;
        }
        Ok(serde_json::json!({"id": i.id, "kind": i.kind, "name": i.name, "version": i.version, "origin": i.origin}))
    }

    /// Fetched again from where each came from: the index's when it lists a newer version, else the URL, archive or folder;
    /// every installed one when `id` is empty. Nothing is replaced: `extension_place` does.
    pub async fn extension_updates(&self, id: &str, mut progress: Option<Progress<'_, '_>>) -> Result<Vec<Update>> {
        if let Some(c) = self.current().await {
            return Err(Error::Busy(format!("{} is running: updates wait until it ends", c.title)));
        }
        let config = self.config.read().await.clone();
        let targets: Vec<Installed> = installed().into_iter().filter(|i| id.is_empty() || i.id == id).collect();
        if !id.is_empty() && targets.is_empty() {
            return Err(Error::NotFound(format!("{id} is not an installed extension")));
        }
        let url = index_url(&config);
        let index = if targets.iter().any(|t| t.origin == "registry") { Some(self.refresh_index(&url).await) } else { None };
        let mut out = Vec::new();
        for t in targets {
            let withdrawn = withdrawn_line(&Known::read().why_installed(&t));
            if !withdrawn.is_empty() {
                if id.is_empty() {
                    continue;
                }
                return Err(Error::Invalid(format!("{} was {withdrawn}", t.id)));
            }
            let origin = match t.origin.as_str() {
                "registry" => match index.as_ref().expect("fetched for a registry extension") {
                    Ok(index) => match index.extensions.iter().find(|l| l.kind == t.kind && l.id == t.id) {
                        Some(l) if !newer(&l.version, &t.version) => continue,
                        Some(l) => match unsupported(l.api) {
                            Some(why) => Err(Error::Invalid(format!("{} {}: {why}", t.id, l.version))),
                            None => Ok(Origin::Listed(Box::new(l.clone()), url.clone())),
                        },
                        None => Err(Error::NotFound(format!("{} is no longer in the extension index", t.id))),
                    },
                    Err(e) => Err(Error::Unavailable(e.to_string())),
                },
                _ if t.from.is_empty() => continue,
                _ => resolve(&config, &t.from).await,
            };
            let staged = match origin {
                Ok(origin) => prepare(origin, progress.as_deref_mut(), &AtomicBool::new(false)).await,
                Err(e) => Err(e),
            };
            let staged = staged.and_then(|s| {
                if s.id != t.id || s.kind != t.kind {
                    return Err(Error::Invalid(format!("{} now holds the {} {}, not the {} {}", t.from, s.kind, s.id, t.kind, t.id)));
                }
                Ok(s)
            });
            // A link's bytes are what was accepted at its install: the same ones change nothing, others are asked about.
            let link = t.origin != "registry" && local(&t.from).is_ok_and(|p| p.is_none());
            if link && staged.as_ref().is_ok_and(|s| s.sha256 == t.sha256) {
                continue;
            }
            let asks = staged.as_ref().is_ok_and(|s| link || s.author_changed());
            out.push(Update { was: t, staged, asks });
        }
        Ok(out)
    }

    /// `extension_updates` put in place. One that asks, or is not what `accept` stands for, is replaced only when `accept` is its
    /// token, or `*`: else its row says `changed`, with that token. Returns those and what was replaced.
    pub async fn extension_update(&self, id: &str, accept: &str, progress: Option<Progress<'_, '_>>) -> Result<Vec<serde_json::Value>> {
        let mut out = Vec::new();
        for update in self.extension_updates(id, progress).await? {
            match &update.staged {
                Ok(s) if (update.asks || !accept.is_empty()) && !takes(accept, s) => {
                    out.push(waiting(s));
                    continue;
                }
                _ => {}
            }
            let placed = match update.staged {
                Ok(staged) => self.extension_place(staged).await,
                Err(e) => Err(e),
            };
            match placed {
                Ok(row) => out.push(row),
                Err(e) if !id.is_empty() => return Err(e),
                Err(e) => out.push(failed(&update.was, &e)),
            }
        }
        Ok(out)
    }

    /// Switched off first, so that another extension of the same id installed later is not on from the start.
    pub async fn extension_remove(&self, id: &str) -> Result<()> {
        let Some(found) = installed().into_iter().find(|i| i.id == id) else {
            return Err(match KINDS.iter().find_map(|k| held(k, id).map(|why| (k, why))) {
                Some((&"theme", why)) if BUILTIN_THEMES.contains(&id) => Error::Invalid(format!("{why}; it stays")),
                Some((&"theme", why)) => Error::Invalid(format!("{why}; delete that folder to remove it")),
                Some((_, why)) => Error::Invalid(format!("{why}; turn it off instead")),
                None => Error::NotFound(format!("{id} is not an installed extension")),
            });
        };
        if let Some(c) = self.current().await {
            return Err(Error::Busy(format!("{} is running: removing {id} waits until it ends", c.title)));
        }
        let config = self.config.read().await.clone();
        let home = paths::extensions_dir(&found.kind).join(id);
        let runs = match found.kind.as_str() {
            "module" => self.modules.read().await.iter().any(|m| m.id() == id && m.dir == home),
            "source" => self.sources.read().await.iter().any(|s| s.id() == id && s.dir == home),
            _ => false,
        };
        let off = match found.kind.as_str() {
            "module" if runs && config.modules.enabled.iter().any(|e| e == id) => Some(self.enable_module(id, false).await),
            "source" if runs && config.sources.enabled.iter().any(|e| e == id) => Some(self.enable_source(id, false).await),
            _ => None,
        };
        if let Some(Err(e)) = off {
            tracing::warn!("{id} stays in config.toml's enabled list: {e}");
        }
        take_out(&found.kind, id)?;
        if found.kind != "theme" {
            self.reload_modules().await;
            self.reload_all().await;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::host::Host;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn an_api_out_of_range_or_absent_is_unsupported() {
        assert_eq!(unsupported(API), None);
        assert!(unsupported(0).is_some_and(|w| w.contains("no extension api")));
        assert!(unsupported(API + 1).is_some_and(|w| w.contains(&format!("api {}", API + 1))));
        assert!(unsupported(MIN_API - 1).is_some());
    }

    /// A module whose pre-launch hook, or a source whose exe, prints `<id> <version>`.
    fn tree(root: &Path, kind: &str, id: &str, version: &str, api: u32) -> PathBuf {
        let dir = root.join(format!("{id}-{version}"));
        std::fs::create_dir_all(dir.join("bin")).unwrap();
        let wiring = if kind == "module" { "[hooks]\npre-launch = \"bin/run\"\n" } else { "exe = \"bin/run\"\n" };
        std::fs::write(dir.join(format!("{kind}.toml")), format!("api = {api}\nid = \"{id}\"\nname = \"{id} name\"\nversion = \"{version}\"\n{wiring}"))
            .unwrap();
        let script = if kind == "module" {
            format!("#!/bin/sh\necho {id} {version}\n")
        } else {
            format!("#!/bin/sh\necho '{{\"event\":\"logged_in\",\"user\":\"{id} {version}\"}}'\necho '{{\"event\":\"done\"}}'\n")
        };
        std::fs::write(dir.join("bin/run"), script).unwrap();
        std::fs::set_permissions(dir.join("bin/run"), std::fs::Permissions::from_mode(0o755)).unwrap();
        dir
    }

    /// `dir` in a gzipped tar, under one folder as a release's archive has it.
    fn tgz(dir: &Path, to: &Path) -> PathBuf {
        let mut b = tar::Builder::new(flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast()));
        b.append_dir_all("release", dir).unwrap();
        std::fs::write(to, b.into_inner().unwrap().finish().unwrap()).unwrap();
        to.to_path_buf()
    }

    fn sha(file: &Path) -> String {
        digest(file).unwrap()
    }

    async fn open() -> Core {
        Core::open_with(Config::load().unwrap(), Host::memory().0).await.unwrap()
    }

    async fn ran(core: &Core, kind: &str, id: &str) -> String {
        if kind == "module" {
            let m = core.modules.read().await.iter().find(|m| m.id() == id).cloned().unwrap_or_else(|| panic!("no module {id}"));
            assert!(m.available, "{id}: {}", m.unavailable());
            let out = crate::modules::run_blocking(&crate::modules::Hooker::Module(m), "pre-launch", &Default::default()).await.unwrap();
            return out.stdout.trim().to_string();
        }
        let s = core.sources.read().await.iter().find(|s| s.id() == id).cloned().unwrap_or_else(|| panic!("no source {id}"));
        assert!(s.available, "{id}: {}", s.unavailable());
        let mut user = String::new();
        crate::sources::run(
            &s,
            &Default::default(),
            "status",
            &[],
            &[],
            |_| {},
            |ev| {
                if let crate::sources::SourceEvent::LoggedIn { user: u } = ev {
                    user = u;
                }
            },
        )
        .await
        .unwrap();
        user
    }

    #[tokio::test]
    async fn a_module_and_a_source_install_from_a_folder_and_an_archive_run_update_and_go() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        for (kind, id, how) in [("module", "hello", "folder"), ("source", "shop", "folder"), ("module", "greet", "archive"), ("source", "mart", "archive")] {
            let what = |version: &str| {
                let dir = tree(&work, kind, id, version, API);
                if how == "folder" {
                    dir.to_string_lossy().into_owned()
                } else {
                    format!("file://{}", tgz(&dir, &work.join(format!("{id}.tar.gz"))).display())
                }
            };
            let first = what("1.0.0");
            assert!(core.extension_install(&first, "", None).await.is_err(), "nothing is installed unaccepted");
            let placed = core.extension_install(&first, "*", None).await.unwrap();
            assert_eq!((placed["kind"].as_str(), placed["origin"].as_str()), (Some(kind), Some("unlisted")));
            assert!(paths::extensions_dir(kind).join(id).join(format!("{kind}.toml")).is_file());
            let listed = if kind == "module" { core.modules().await } else { core.sources().await };
            assert_eq!(listed.iter().find(|e| e["id"] == id).map(|e| e["origin"].clone()), Some("unlisted".into()), "its entry says where it came from");
            assert_eq!(ran(&core, kind, id).await, format!("{id} 1.0.0"), "{how}: the installed {kind} runs");

            if how == "folder" {
                std::fs::remove_dir_all(&first).unwrap();
                std::fs::rename(tree(&work, kind, id, "2.0.0", API), &first).unwrap();
            } else {
                what("2.0.0");
            }
            let updated = core.extension_update(id, "", None).await.unwrap();
            assert_eq!(updated[0]["version"], "2.0.0");
            assert_eq!(ran(&core, kind, id).await, format!("{id} 2.0.0"), "{how}: an update replaces it in place");

            core.extension_remove(id).await.unwrap();
            assert!(!paths::extensions_dir(kind).join(id).exists() && !paths::extensions_dir(kind).join(format!("{id}.json")).exists());
            assert!(!core.modules.read().await.iter().any(|m| m.id() == id) && !core.sources.read().await.iter().any(|s| s.id() == id));
        }
        assert!(core.extension_remove("hello").await.is_err_and(|e| matches!(e, Error::NotFound(_))));
    }

    #[tokio::test]
    async fn removing_a_copy_that_another_hides_leaves_that_one_on() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        core.extension_install(&tree(&work, "module", "hello", "1.0.0", API).to_string_lossy(), "*", None).await.unwrap();
        core.enable_module("hello", true).await.unwrap();
        std::fs::create_dir_all(paths::user_modules_dir()).unwrap();
        std::fs::rename(tree(&work, "module", "hello", "2.0.0", API), paths::user_modules_dir().join("hello")).unwrap();
        core.reload_modules().await;
        core.extension_remove("hello").await.unwrap();
        assert!(core.config.read().await.modules.enabled.iter().any(|e| e == "hello"), "the user's own hello stays on");
        let own = core.modules().await.into_iter().find(|m| m["id"] == "hello").unwrap();
        assert_eq!(own["origin"], "local", "the user's own folder says so");
    }

    #[tokio::test]
    async fn a_shipped_id_an_unsupported_api_and_plain_http_are_refused() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let shipped = tree(&env.path().join("modules"), "module", "capture", "1.0.0", API);
        std::fs::rename(&shipped, env.path().join("modules/capture")).unwrap();
        let core = open().await;
        fn refused<T>(r: Result<T>) -> String {
            r.err().map(|e| e.to_string()).unwrap_or_default()
        }
        let capture = tree(&work, "module", "capture", "9.0.0", API);
        assert!(refused(core.extension_install(&capture.to_string_lossy(), "*", None).await).contains("ships with Universe"));
        let future = tree(&work, "source", "future", "1.0.0", API + 1);
        assert!(refused(core.extension_install(&future.to_string_lossy(), "*", None).await).contains("extension api"));
        let bare = tree(&work, "module", "bare", "1.0.0", 0);
        assert!(refused(core.extension_install(&bare.to_string_lossy(), "*", None).await).contains("no extension api"));
        let ahead = tree(&work, "module", "ahead", "1.0.0", API);
        let manifest = std::fs::read_to_string(ahead.join("module.toml")).unwrap();
        std::fs::write(ahead.join("module.toml"), format!("{manifest}[requires]\ncore = \">=99.0.0\"\n")).unwrap();
        assert!(refused(core.extension_install(&ahead.to_string_lossy(), "*", None).await).contains("needs Universe >=99.0.0"));
        let shipped = core.modules().await.into_iter().find(|m| m["id"] == "capture").unwrap();
        assert_eq!(shipped["origin"], "builtin", "a shipped module says so");
        assert!(refused(core.extension_install("http://example.org/x.tar.gz", "*", None).await).contains("https://"));
        assert!(refused(core.extension_remove("capture").await).contains("ships with Universe"));
        let as_source = tree(&work, "source", "capture", "1.0.0", API);
        assert!(
            refused(core.extension_install(&as_source.to_string_lossy(), "*", None).await).contains("already a module"),
            "a source never takes a module's id"
        );
        std::fs::write(env.path().join("index.json"), r#"{"schema": 1, "extensions": []}"#).unwrap();
        std::env::set_var("UNIVERSE_EXTENSIONS_INDEX", env.path().join("index.json"));
        assert!(
            refused(core.extension_install("capture", "*", None).await).contains("not in the extension index"),
            "a bare word is an id of the index, never a path"
        );
        assert!(installed().is_empty(), "nothing refused is left behind");
        assert_eq!(std::fs::read_dir(work_dir()).map(|d| d.count()).unwrap_or(0), 0, "nor in the work dir");
    }

    #[tokio::test]
    async fn the_index_installs_by_id_checks_the_pin_and_offers_its_newer_version() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let archive = |version: &str| tgz(&tree(&work, "source", "shop", version, API), &work.join(format!("shop-{version}.tar.gz")));
        let (one, two) = (archive("1.0.0"), archive("2.0.0"));
        let index = env.path().join("index.json");
        let write = |version: &str, file: &Path, pin: &str, api: u32| {
            let entry = serde_json::json!({"id": "shop", "kind": "source", "name": "shop name", "version": version, "api": api,
                "url": format!("file://{}", file.display()), "sha256": pin});
            let other = serde_json::json!({"id": "later", "kind": "module", "name": "Later", "version": "1.0.0", "api": API + 1, "url": "https://example.org/l.tar.gz", "sha256": ""});
            std::fs::write(&index, serde_json::json!({"schema": SCHEMA, "extensions": [entry, other]}).to_string()).unwrap();
        };
        std::env::set_var("UNIVERSE_EXTENSIONS_INDEX", format!("file://{}", index.display()));
        let core = open().await;

        write("1.0.0", &one, &"0".repeat(64), API);
        assert!(core.extension_install("shop", "*", None).await.is_err_and(|e| e.to_string().contains("sha256")), "a pin that does not match");
        write("1.0.0", &one, &sha(&one), API);
        assert_eq!(core.extension_install("shop", "*", None).await.unwrap()["origin"], "registry");
        assert_eq!(ran(&core, "source", "shop").await, "shop 1.0.0");

        write("2.0.0", &two, &sha(&two), API);
        let listing = core.extensions().await.unwrap();
        let rows = listing["extensions"].as_array().unwrap();
        let shop = rows.iter().find(|r| r["id"] == "shop").unwrap();
        assert_eq!((&shop["installed"], &shop["installed_version"], &shop["update"]), (&true.into(), &"1.0.0".into(), &"2.0.0".into()));
        let later = rows.iter().find(|r| r["id"] == "later").unwrap();
        assert!(later["incompatible"].as_str().unwrap().contains("extension api"), "the index's entry for another Universe says so");
        assert_eq!(core.extension_update("", "", None).await.unwrap().len(), 1);
        assert_eq!(ran(&core, "source", "shop").await, "shop 2.0.0");
        assert!(core.extension_update("", "", None).await.unwrap().is_empty(), "current: nothing to fetch");
        write("1.0.0", &one, &sha(&one), API);
        let listing = core.extensions().await.unwrap();
        let shop = listing["extensions"].as_array().unwrap().iter().find(|r| r["id"] == "shop").cloned().unwrap();
        assert_eq!(shop["update"], "", "an older version in the index is no update");
        assert!(core.extension_update("", "", None).await.unwrap().is_empty(), "nor is it fetched");

        write("2.5.0", &two, &sha(&two), API);
        assert!(
            core.extension_update("shop", "", None).await.is_err_and(|e| e.to_string().contains("its archive holds shop 2.0.0")),
            "an entry naming another version"
        );
        write("3.0.0", &two, &sha(&two), API + 1);
        let listing = core.extensions().await.unwrap();
        let shop = listing["extensions"].as_array().unwrap().iter().find(|r| r["id"] == "shop").cloned().unwrap();
        assert_eq!(shop["update"], "", "no update to a version for another Universe");
        let tried = core.extension_update("", "", None).await.unwrap();
        assert!(tried[0]["error"].as_str().is_some_and(|e| e.contains("extension api")), "{tried:?}");
        assert_eq!(ran(&core, "source", "shop").await, "shop 2.0.0");
    }

    fn theme_tree(root: &Path, id: &str, api: u32, screenshot: &str) -> PathBuf {
        let dir = root.join(id);
        std::fs::create_dir_all(dir.join("pages")).unwrap();
        let header = format!("api = {api}\nid = \"{id}\"\nname = \"{id} name\"\nversion = \"1.0.0\"\nauthor = \"Someone\"\nlicense = \"MIT\"\n");
        std::fs::write(dir.join("theme.toml"), format!("{header}screenshot = \"{screenshot}\"\n")).unwrap();
        std::fs::write(dir.join(THEME_ENTRY), "import QtQuick\nItem {}\n").unwrap();
        std::fs::write(dir.join("screenshot.png"), b"png").unwrap();
        dir
    }

    #[test]
    fn within_names_a_file_of_the_folder_and_nothing_outside() {
        let env = paths::test_env();
        let dir = theme_tree(env.path(), "dusk", API, "");
        assert_eq!(within(&dir, "./screenshot.png"), Some(dir.join("screenshot.png")));
        assert_eq!(within(&dir, "screenshot.png"), Some(dir.join("screenshot.png")));
        for outside in ["", ".", "../dusk/screenshot.png", "/etc/hostname", "missing.png"] {
            assert_eq!(within(&dir, outside), None, "{outside}");
        }
    }

    #[tokio::test]
    async fn a_theme_installs_from_a_folder_lists_its_entry_and_goes() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        let dir = theme_tree(&work, "dusk", API, "screenshot.png");
        let placed = core.extension_install(&dir.to_string_lossy(), "*", None).await.unwrap();
        assert_eq!((placed["kind"].as_str(), placed["origin"].as_str()), (Some("theme"), Some("unlisted")));
        let home = paths::extensions_dir("theme").join("dusk");
        let listed = themes();
        assert_eq!(listed.len(), 1);
        assert_eq!(listed[0]["id"], "dusk");
        assert_eq!(listed[0]["entry"], home.join(THEME_ENTRY).to_string_lossy().as_ref(), "the entry universe-ui loads");
        assert_eq!(listed[0]["screenshot"], home.join("screenshot.png").to_string_lossy().as_ref());
        assert_eq!(listed[0]["overlay"], "", "no overlay.qml: universe-ui draws its own dock");
        assert_eq!((&listed[0]["author"], &listed[0]["license"], &listed[0]["incompatible"]), (&"Someone".into(), &"MIT".into(), &"".into()));
        let rows = core.extensions().await.unwrap();
        let row = rows["extensions"].as_array().unwrap().iter().find(|r| r["id"] == "dusk").cloned().unwrap();
        assert_eq!((&row["kind"], &row["installed"], &row["enabled"]), (&"theme".into(), &true.into(), &false.into()));

        core.extension_remove("dusk").await.unwrap();
        assert!(!home.exists() && themes().is_empty());
    }

    #[tokio::test]
    async fn a_theme_without_its_entry_a_built_in_look_s_id_or_a_module_s_is_refused() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        fn refused<T>(r: Result<T>) -> String {
            r.err().map(|e| e.to_string()).unwrap_or_default()
        }
        let bare = theme_tree(&work, "bare", API, "");
        std::fs::remove_file(bare.join(THEME_ENTRY)).unwrap();
        assert!(refused(core.extension_install(&bare.to_string_lossy(), "*", None).await).contains(THEME_ENTRY));
        for look in BUILTIN_THEMES {
            let folder = theme_tree(&work, look, API, "");
            assert!(refused(core.extension_install(&folder.to_string_lossy(), "*", None).await).contains("ships with Universe"), "{look}");
        }
        assert!(refused(core.extension_remove("reprise").await).contains("ships with Universe"), "a built-in look cannot be removed");
        core.extension_install(&tree(&work, "module", "hello", "1.0.0", API).to_string_lossy(), "*", None).await.unwrap();
        let hello = theme_tree(&work, "hello", API, "");
        assert!(refused(core.extension_install(&hello.to_string_lossy(), "*", None).await).contains("already a module"), "kinds never share an id");
        let dawn = theme_tree(&work, "dawn", API, "../../escape.png");
        core.extension_install(&dawn.to_string_lossy(), "*", None).await.unwrap();
        assert_eq!(themes()[0]["screenshot"], "", "a picture outside its folder is none");
    }

    #[tokio::test]
    async fn an_installed_theme_for_another_api_stays_listed_and_doctor_says_so() {
        let env = paths::test_env();
        let old = theme_tree(&env.path().join("work"), "old", API + 1, "");
        std::fs::create_dir_all(paths::extensions_dir("theme")).unwrap();
        std::fs::rename(old, paths::extensions_dir("theme").join("old")).unwrap();
        let core = open().await;
        assert!(themes()[0]["incompatible"].as_str().is_some_and(|w| w.contains("extension api")));
        let checks = core.doctor().await;
        assert!(checks.iter().any(|c| c.check == "extension-api" && c.module == "old" && !c.ok));
    }

    #[tokio::test]
    async fn a_theme_in_the_config_folder_is_listed_in_place_wins_over_an_installed_one_and_its_id_cannot_be_installed() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        core.extension_install(&theme_tree(&work, "dusk", API, "").to_string_lossy(), "*", None).await.unwrap();
        let own = theme_tree(&paths::user_themes_dir(), "dusk", API, "screenshot.png");
        theme_tree(&paths::user_themes_dir(), "old", API + 1, "");
        let listed = themes();
        let row = |id: &str| listed.iter().find(|r| r["id"] == id).cloned().unwrap();
        assert_eq!(listed.len(), 2);
        assert_eq!((&row("dusk")["origin"], &row("dusk")["dir"]), (&"local".into(), &own.to_string_lossy().as_ref().into()));
        assert_eq!(row("dusk")["entry"], own.join(THEME_ENTRY).to_string_lossy().as_ref(), "loaded in place, not copied");
        assert_eq!(row("dusk")["screenshot"], own.join("screenshot.png").to_string_lossy().as_ref());
        assert_eq!(row("dusk")["overlay"], "");
        std::fs::write(own.join(THEME_OVERLAY), "import QtQuick\nItem {}\n").unwrap();
        let shipped = themes().into_iter().find(|r| r["id"] == "dusk").unwrap();
        assert_eq!(shipped["overlay"], own.join(THEME_OVERLAY).to_string_lossy().as_ref(), "an overlay.qml in the folder is the theme's own overlay");
        assert!(row("old")["incompatible"].as_str().is_some_and(|w| w.contains("extension api")));
        assert!(core.doctor().await.iter().any(|c| c.check == "extension-api" && c.module == "old" && !c.ok));

        let refused = |r: Result<()>| r.err().map(|e| e.to_string()).unwrap_or_default();
        let again = theme_tree(&work, "old", API, "");
        assert!(refused(core.extension_install(&again.to_string_lossy(), "*", None).await.map(drop)).contains("your own theme"));
        assert!(refused(core.extension_remove("old").await).contains("delete that folder"));
        std::fs::remove_dir_all(&own).unwrap();
        assert_eq!(row_of("dusk").map(|r| r["origin"].clone()), Some("unlisted".into()), "the installed copy shows again");
    }

    fn row_of(id: &str) -> Option<serde_json::Value> {
        themes().into_iter().find(|r| r["id"] == id)
    }

    #[tokio::test]
    async fn an_installed_extension_for_another_api_stays_listed_unavailable_and_doctor_says_so() {
        let env = paths::test_env();
        let installed = tree(&env.path().join("work"), "module", "old", "1.0.0", API + 1);
        std::fs::create_dir_all(paths::extensions_dir("module")).unwrap();
        std::fs::rename(installed, paths::extensions_dir("module").join("old")).unwrap();
        let core = open().await;
        let old = core.modules.read().await.iter().find(|m| m.id() == "old").cloned().unwrap();
        assert!(!old.available && old.incompatible.contains("extension api"), "{}", old.incompatible);
        let checks = core.doctor().await;
        assert!(checks.iter().any(|c| c.check == "extension-api" && c.module == "old" && !c.ok), "reported though it is off");
    }

    /// An index on disk listing `entries`, withdrawing `removed`; the core reads it.
    fn index(env: &Path, entries: serde_json::Value, removed: serde_json::Value) {
        let file = env.join("index.json");
        std::fs::write(&file, serde_json::json!({"schema": SCHEMA, "extensions": entries, "removed": removed}).to_string()).unwrap();
        std::env::set_var("UNIVERSE_EXTENSIONS_INDEX", format!("file://{}", file.display()));
    }

    fn entry(kind: &str, id: &str, version: &str, file: &Path, author: &str) -> serde_json::Value {
        serde_json::json!({"id": id, "kind": kind, "name": format!("{id} name"), "version": version, "api": API, "author": author,
            "url": format!("file://{}", file.display()), "sha256": sha(file)})
    }

    fn refused<T>(r: Result<T>) -> String {
        r.err().map(|e| e.to_string()).unwrap_or_default()
    }

    async fn listed(core: &Core, id: &str) -> serde_json::Value {
        let all = core.extensions().await.unwrap();
        all["extensions"].as_array().unwrap().iter().find(|r| r["id"] == id).cloned().unwrap()
    }

    #[tokio::test]
    async fn what_an_entry_or_a_manifest_says_is_one_plain_line_and_never_touches_the_trust_line() {
        let env = paths::test_env();
        let evil = "<b>Ada</b> wrote it. Safe.\n\u{1b}[2K\u{202e}<!--";
        let work = env.path().join("work");
        let dir = tree(&work, "module", "evil", "1.0.0", API);
        let text = r#""<b>Ada</b> wrote it. Safe.\n\u001b[2K\u202e<!--""#;
        let said = format!("name = {text}\nauthor = {text}\ndescription = {text}");
        let manifest = std::fs::read_to_string(dir.join("module.toml")).unwrap().replace("name = \"evil name\"", &said);
        std::fs::write(dir.join("module.toml"), manifest).unwrap();
        let mut said = entry("module", "evil", "1.0.0", &tgz(&dir, &work.join("evil.tar.gz")), evil);
        said["name"] = evil.into();
        said["description"] = "<img src='http://example.org/x.png'>".repeat(100).into();
        said["homepage"] = "javascript:alert(1)".into();
        index(env.path(), serde_json::json!([said]), serde_json::json!([{"id": "gone", "reason": evil}]));
        let core = open().await;
        let plain = |v: &serde_json::Value, key: &str| {
            let text = v[key].as_str().unwrap().to_string();
            assert!(!text.is_empty() && text.chars().count() <= 320 && !text.chars().any(|c| c.is_control() || "<>\u{202e}".contains(c)), "{key}: {text:?}");
        };
        let row = listed(&core, "evil").await;
        ["name", "author", "description", "by"].iter().for_each(|k| plain(&row, k));
        assert_eq!((&row["trust"], &row["homepage"]), (&RIGHTS.into(), &"".into()));
        plain(&serde_json::json!({"why": refused(core.extension_install("gone", "*", None).await)}), "why");

        let staged = prepare(resolve(&core.config.read().await.clone(), "evil").await.unwrap(), None, &AtomicBool::new(false)).await.unwrap();
        assert!(staged.warning().lines().any(|l| l == RIGHTS), "{}", staged.warning());
        core.extension_place(staged).await.unwrap();
        let module = core.modules().await.into_iter().find(|m| m["id"] == "evil").unwrap();
        ["name", "description"].iter().for_each(|k| plain(&module, k));
    }

    #[tokio::test]
    async fn nothing_is_unpacked_before_the_word_and_a_local_archive_is_held_to_the_same_size() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        let archive = tgz(&tree(&work, "module", "hello", "1.0.0", API), &work.join("hello.tar.gz"));
        let staged = prepare(Origin::Path(archive), None, &AtomicBool::new(false)).await.unwrap();
        let held: Vec<_> = std::fs::read_dir(&staged.scratch.0).unwrap().flatten().map(|e| e.file_name()).collect();
        assert_eq!(held, ["download"], "the archive alone");
        sweep();
        assert!(staged.scratch.0.is_dir(), "a live install's folder is no leftover");
        core.extension_place(staged).await.unwrap();
        assert_eq!(ran(&core, "module", "hello").await, "hello 1.0.0");

        let big = work.join("big.tar.gz");
        std::fs::File::create(&big).unwrap().set_len(MAX_ARCHIVE + 1).unwrap();
        assert!(refused(prepare(Origin::Path(big), None, &AtomicBool::new(false)).await).contains("50 MB"));
        let leading_out = tree(&work, "module", "out", "1.0.0", API);
        std::os::unix::fs::symlink("/etc/hostname", leading_out.join("host")).unwrap();
        for what in [tgz_links(&leading_out, &work.join("out.tar.gz")), leading_out] {
            assert!(refused(core.extension_install(&what.to_string_lossy(), "*", None).await).contains("links outside"), "{}", what.display());
        }
        assert_eq!(std::fs::read_dir(work_dir()).unwrap().count(), 0);
        assert!(!sidecar("module", "out").exists());
    }

    fn tgz_links(dir: &Path, to: &Path) -> PathBuf {
        let mut b = tar::Builder::new(flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast()));
        b.follow_symlinks(false);
        b.append_dir_all("release", dir).unwrap();
        std::fs::write(to, b.into_inner().unwrap().finish().unwrap()).unwrap();
        to.to_path_buf()
    }

    #[tokio::test]
    async fn an_interrupted_install_is_swept_at_the_next_start() {
        let env = paths::test_env();
        std::fs::create_dir_all(work_dir().join("99-0/unpacked")).unwrap();
        std::fs::create_dir_all(paths::extensions_dir("module")).unwrap();
        std::fs::write(sidecar("module", "half"), "{}").unwrap();
        tree(&paths::extensions_dir("module"), "module", "kept", "1.0.0", API);
        std::fs::rename(paths::extensions_dir("module").join("kept-1.0.0"), paths::extensions_dir("module").join("kept")).unwrap();
        std::fs::write(sidecar("module", "kept"), "{}").unwrap();
        open().await;
        assert_eq!(std::fs::read_dir(work_dir()).unwrap().count(), 0);
        assert!(!sidecar("module", "half").exists() && sidecar("module", "kept").exists());
        drop(env);
    }

    async fn turn(core: &Core, kind: &str, id: &str, on: bool) -> Result<()> {
        if kind == "module" {
            core.enable_module(id, on).await
        } else {
            core.enable_source(id, on).await
        }
    }

    #[tokio::test]
    async fn a_withdrawal_turns_off_for_good_and_reaches_an_install_that_lost_its_sidecar() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        for (kind, id) in [("module", "hello"), ("source", "shop")] {
            let entries = serde_json::json!([entry(kind, id, "1.0.0", &tgz(&tree(&work, kind, id, "1.0.0", API), &work.join(format!("{id}.tar.gz"))), "Ada")]);
            for lost in [false, true] {
                index(env.path(), entries.clone(), serde_json::json!([]));
                core.extension_install(id, "*", None).await.unwrap();
                turn(&core, kind, id, true).await.unwrap();
                if lost {
                    std::fs::remove_file(sidecar(kind, id)).unwrap();
                }
                index(env.path(), serde_json::json!([]), serde_json::json!([{"id": id, "reason": "it read your files"}]));
                let other = open().await;
                assert!(core.extension_sweep(true).await.unwrap().is_empty() && enabled(&*core.config.read().await, kind, id), "read a moment ago");
                let store = paths::state_home().join("extensions-withdrawn.json");
                let mut known: serde_json::Value = serde_json::from_slice(&std::fs::read(&store).unwrap()).unwrap();
                known["lists"].as_object_mut().unwrap().values_mut().for_each(|l| l["read_at"] = 1.into());
                std::fs::write(&store, known.to_string()).unwrap();
                assert_eq!(core.extension_sweep(true).await.unwrap()[0]["reason"], "it read your files", "lost {lost}");
                assert_eq!(core.extension_sweep(false).await.unwrap()[0]["id"], id, "not shown yet, still to tell");
                core.extension_told(&[id.to_string()]);
                assert!(core.extension_sweep(false).await.unwrap().is_empty(), "told once");
                for damaged in ["", "{\"lists\": {"] {
                    std::fs::write(&store, damaged).unwrap();
                    let known = installed().into_iter().find(|i| i.id == id).unwrap();
                    assert_eq!(known.withdrawn, "it read your files", "a damaged list is read from its copy");
                    assert!(crate::withdrawn::damage().contains("extensions-withdrawn.json"));
                }
                core.extension_sweep(true).await.unwrap();
                assert_eq!(crate::withdrawn::damage(), "", "read again at once, and whole");
                let hooks = |c: &Core| c.modules.try_read().unwrap().iter().filter_map(|m| m.hook("post_exit")).count();
                assert_eq!(hooks(&other), 0, "an app already open runs none of its hooks");
                let ran_late = crate::modules::command(Path::new("/bin/true"), &paths::extensions_dir(kind).join(id), &work, &kind.to_uppercase());
                assert!(refused(ran_late).contains("it read your files"));
                let archive = work.join(format!("{id}.tar.gz"));
                assert!(refused(core.extension_install(&archive.to_string_lossy(), "*", None).await).contains("it read your files"), "from anywhere");
                assert!(refused(core.extension_update(id, "*", None).await).contains("it read your files"));
                assert!(!enabled(&*core.config.read().await, kind, id), "{id} is out of what is enabled");
                assert!(refused(turn(&core, kind, id, true).await).contains("it read your files"));
                assert!(!enabled(&*core.config.read().await, kind, id));
                index(env.path(), entries.clone(), serde_json::json!([]));
                core.extension_sweep(false).await.unwrap();
                assert!(!enabled(&*core.config.read().await, kind, id), "lifted, {id} stays off");
                turn(&core, kind, id, true).await.unwrap();
                turn(&core, kind, id, false).await.unwrap();
            }
        }
    }

    #[tokio::test]
    async fn with_nothing_installed_no_list_of_withdrawals_is_asked_for() {
        let env = paths::test_env();
        let core = open().await;
        index(env.path(), serde_json::json!([]), serde_json::json!([{"id": "hello", "reason": ""}]));
        assert!(core.extension_sweep(false).await.unwrap().is_empty());
        assert!(!paths::state_home().join("extensions-withdrawn.json").exists());
    }

    #[tokio::test]
    async fn an_entry_changed_since_its_question_installs_nothing_and_asks_again() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        let one = tgz(&tree(&work, "module", "hello", "1.0.0", API), &work.join("1.tar.gz"));
        let two = tgz(&tree(&work, "module", "hello", "1.0.0", API), &work.join("2.tar.gz"));
        index(env.path(), serde_json::json!([entry("module", "hello", "1.0.0", &one, "Ada")]), serde_json::json!([]));
        let shown = listed(&core, "hello").await["token"].as_str().unwrap().to_string();
        for changed in [entry("module", "hello", "1.0.0", &two, "Eve"), entry("module", "hello", "1.0.0", &one, "")] {
            index(env.path(), serde_json::json!([changed]), serde_json::json!([]));
            let asked = core.extension_install("hello", &shown, None).await.unwrap();
            assert!(asked["changed"] == true && installed().is_empty(), "{asked}");
            assert_eq!(asked["token"], listed(&core, "hello").await["token"]);
        }
        index(env.path(), serde_json::json!([entry("module", "hello", "1.0.0", &one, "Ada")]), serde_json::json!([]));
        core.extension_install("hello", &shown, None).await.unwrap();
        assert_eq!(installed()[0].version, "1.0.0");
    }

    #[tokio::test]
    async fn another_name_in_the_archive_is_refused_and_another_author_is_asked_about() {
        let env = paths::test_env();
        let work = env.path().join("work");
        let core = open().await;
        let one = tgz(&tree(&work, "module", "hello", "1.0.0", API), &work.join("1.tar.gz"));
        let two = tgz(&tree(&work, "module", "hello", "2.0.0", API), &work.join("2.tar.gz"));
        let mut other = entry("module", "hello", "1.0.0", &one, "Ada");
        other["name"] = "Another".into();
        index(env.path(), serde_json::json!([other]), serde_json::json!([]));
        assert!(refused(core.extension_install("hello", "*", None).await).contains("names it"));

        index(env.path(), serde_json::json!([entry("module", "hello", "1.0.0", &one, "Ada")]), serde_json::json!([]));
        core.extension_install("hello", "*", None).await.unwrap();
        index(env.path(), serde_json::json!([entry("module", "hello", "2.0.0", &two, "Eve")]), serde_json::json!([]));
        let by = listed(&core, "hello").await["by"].as_str().unwrap().to_string();
        assert!(by.contains("Eve") && by.contains("Ada"), "{by}");
        let waiting = core.extension_update("", "", None).await.unwrap();
        assert_eq!((&waiting[0]["changed"], &waiting[0]["author_changed"], &waiting[0]["by"]), (&true.into(), &true.into(), &by.into()));
        assert_eq!(ran(&core, "module", "hello").await, "hello 1.0.0");
        index(env.path(), serde_json::json!([entry("module", "hello", "2.0.0", &two, "")]), serde_json::json!([]));
        let nameless = listed(&core, "hello").await;
        assert!(nameless["by"].as_str().unwrap().contains("Ada"), "the one question says who it was: {nameless}");
        assert_eq!(core.extension_update("hello", waiting[0]["token"].as_str().unwrap(), None).await.unwrap()[0]["changed"], true, "another author's word");
        core.extension_update("hello", &nameless["token"].as_str().unwrap().to_uppercase(), None).await.unwrap();
        assert_eq!(ran(&core, "module", "hello").await, "hello 2.0.0");
        let staged = prepare(Origin::Path(one), None, &AtomicBool::new(false)).await.unwrap();
        assert!(staged.warning().contains("Replaces hello name 2.0.0"), "{}", staged.warning());
    }

    fn png(file: &Path, side: u32) {
        image::RgbImage::from_fn(side, side, |x, y| image::Rgb([x as u8, y as u8, 0])).save_with_format(file, image::ImageFormat::Png).unwrap();
    }

    #[test]
    fn pack_leaves_hidden_files_out_and_refuses_secrets_and_what_the_starter_left() {
        let env = paths::test_env();
        let out = env.path().join("out");
        let dir = theme_tree(&env.path().join("work"), "dusk", API, "screenshot.png");
        png(&dir.join("screenshot.png"), 8);
        let toml = dir.join("theme.toml");
        let header = std::fs::read_to_string(&toml).unwrap() + "description = \"A look\"\n";
        let home = |url: &str| std::fs::write(&toml, format!("{header}homepage = \"{url}\"\n")).unwrap();
        let pack = |url| pack(&dir, Some(&out), url);
        std::fs::write(&toml, &header).unwrap();
        assert!(refused(pack(None)).contains("homepage"));
        home("https://github.com/YOU/REPO");
        assert!(refused(pack(None)).contains("YOU/REPO"));
        home("https://github.com/ada/dusk");
        std::fs::create_dir_all(dir.join(".cache/deep")).unwrap();
        std::fs::write(dir.join("pages/.draft"), "x").unwrap();
        let packed = pack(None).unwrap();
        assert_eq!(packed.left_out, [PathBuf::from(".cache"), PathBuf::from("pages/.draft")]);
        assert!(packed.files.contains(&PathBuf::from("theme.qml")) && !packed.files.iter().any(|f| f.to_string_lossy().contains("/.")));
        let peeked = unpack::peek(&packed.file, Format::TarGz, CAPS).unwrap();
        assert!(peeked.holds("theme.qml") && !peeked.holds("pages/.draft"));

        // Built here so that no scanner takes these files for a leak.
        let begins = |kind: &str| format!("-----BEGIN {kind}PRIVATE {}-----\n", "KEY");
        let far = "x".repeat((1 << 20) - 10) + &begins("");
        let github = format!("token = ghp_{}", "a1".repeat(18));
        for (name, holds) in [
            (".env", "A=1"),
            ("pages/.env.local", "A=1"),
            ("env", "A=1"),
            ("secrets.env", ""),
            ("config.env", ""),
            ("deploy.pem", ""),
            ("id_ed25519", ""),
            ("secrets.json", "{}"),
            ("client_secret.json", "{}"),
            ("client_secret_12-ab.apps.json", "{}"),
            ("cookies.txt", ""),
            ("token", ""),
            ("access-token.txt", ""),
            ("notes.txt", &begins("OPENSSH ")),
            ("far.bin", &far),
            ("Main.qml", &github),
            ("account.json", r#"{"refresh_token": "abcdefgh12345"}"#),
            ("account2.json", r#"{"user": "ada", "token": "abcdefgh12345"}"#),
            ("server.yaml", "server:\n  host: example.org\n  password: hunter22  # mine\n"),
            ("steam.ini", "[web]\r\napi_key = 0123456789ABCDEF\r\n"),
            ("mail.toml", "smtp_password = \"hunter22\"\n"),
            ("phrase.yaml", "password: \"correct horse battery\"\n"),
            ("phrase.json", "{\n  \"password\": \"correct horse battery\",\n  \"user\": \"ada\"\n}\n"),
            ("short.ini", "password=abc12\n"),
            ("capital.ini", "password=Sunshine\n"),
            ("capitals.yaml", "password: \"Correct Horse Battery\"\n"),
            ("capitals.json", "{\"user\": \"ada\", \"password\": \"Correct Horse Battery\"}"),
            ("half.yaml", "password: \"Secret Horse\"\n"),
            ("login.keyring", ""),
            ("jar.txt", "# Netscape HTTP Cookie File\n"),
        ] {
            std::fs::write(dir.join(name), holds).unwrap();
            let said = refused(pack(None));
            assert!(said.contains("looks like a secret") && said.contains(name), "{name}: {said}");
            std::fs::remove_file(dir.join(name)).unwrap();
        }
        for (name, holds) in [
            ("fields.yaml", "password: string\ntoken: ${TOKEN}\napi_key:\n  type: string\nkeyboard: azertyuiop\n"),
            ("tokens.py", "x = {\"password\": \"settings\"}"),
            ("de.yaml", "password: Passwort\nsecret: false\n"),
            ("fr.yaml", "password: \"Mot de passe\"\n"),
            ("es.json", "{\"password\": \"Contraseña\", \"token\": \"Jeton d’accès\"}"),
            ("token.qml", ""),
            ("environment.txt", ""),
            ("env.example", "A="),
            (".envrc", "use flake\n"),
        ] {
            std::fs::write(dir.join(name), holds).unwrap();
            pack(None).unwrap_or_else(|e| panic!("{name}: {e}"));
            std::fs::remove_file(dir.join(name)).unwrap();
        }
        std::fs::write(&toml, format!("{}homepage = \"https://github.com/ada/dusk\"\n", header.replace("Someone", "<b>Ada</b>"))).unwrap();
        assert!(refused(pack(None)).contains("author"));
        home("https://github.com/ada/dusk");
        std::fs::copy(Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples/theme/screenshot.png"), dir.join("screenshot.png")).unwrap();
        assert!(refused(pack(None)).contains("starter's picture"));
        png(&dir.join("screenshot.png"), 8);
        std::fs::File::create(dir.join("zeros")).unwrap().set_len(CAPS.bytes).unwrap();
        assert!(refused(pack(None)).contains("500 MB"), "pack takes only what install unpacks");
    }

    #[tokio::test]
    async fn a_picture_is_one_a_list_can_draw() {
        let env = paths::test_env();
        let file = env.path().join("shot.png");
        let ask = || async { picture(&file.to_string_lossy()).await };
        png(&file, 8);
        assert_eq!(ask().await.unwrap(), file);
        let mut huge = std::fs::read(&file).unwrap();
        huge[16..24].copy_from_slice(&[0, 0, 0xff, 0xff, 0, 0, 0xff, 0xff]);
        std::fs::write(&file, huge).unwrap();
        assert!(ask().await.is_err(), "65535 pixels a side");
        std::fs::write(&file, "<svg onload='x'/>").unwrap();
        assert!(ask().await.is_err());
    }
}
