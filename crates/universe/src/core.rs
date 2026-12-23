use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use tokio::sync::{Mutex, RwLock};

use crate::config::Config;
use crate::game::Game;
use crate::host::Host;
use crate::library::{self, Resolved};
use crate::modules::{self, HookEnv, Hooker, Module};
use crate::paths;
use crate::session::{Current, Runtime};
use crate::sources::{self, Source, SourceEvent};
use crate::{Error, Result};

// gamescope encodes its screenshot png on one thread: a launcher frame takes ~450 ms at 4K, a busy game's ~4 s.
const FRAME_WAIT: std::time::Duration = std::time::Duration::from_millis(5000);
/// Sekiro minimizes 20 ms after its thaw; a game busier coming back takes longer.
const THAW_SETTLE: std::time::Duration = std::time::Duration::from_secs(5);

/// The module that writes the entries: the core starts it again for a retry or a rewrite.
pub const JOURNAL_MODULE: &str = "journal";

/// Two lifetimes: a caller reborrows the same callback across several awaited calls.
pub type Progress<'a, 'b> = &'a mut (dyn FnMut(u64, u64, &str) + 'b);

fn trash(path: &Path) -> Result<()> {
    // The crate's Display is its Debug: the OS's own words are what a toast can show.
    let why = |e: trash::Error| match e {
        trash::Error::FileSystem { source, .. } => source.to_string(),
        trash::Error::Os { description, .. } | trash::Error::Unknown { description } => description,
        e => e.to_string(),
    };
    trash::delete(path).map_err(|e| Error::Io(format!("trash {}: {}", path.display(), why(e))))
}

/// Returns the archived paths left in `.archive` because their name is taken.
fn unarchive_recordings(root: &Path, id: &str) -> std::io::Result<Vec<PathBuf>> {
    let mut kept = Vec::new();
    let from = root.join(".archive").join(id);
    if from.is_dir() {
        merge_into(&from, &root.join(id), &mut kept)?;
    }
    Ok(kept)
}

/// Never over a path already there: such an entry stays in `from`, listed in `kept`.
fn merge_into(from: &Path, to: &Path, kept: &mut Vec<PathBuf>) -> std::io::Result<()> {
    let to_meta = match to.symlink_metadata() {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return std::fs::rename(from, to),
        meta => meta?,
    };
    if !(from.symlink_metadata()?.is_dir() && to_meta.is_dir()) {
        kept.push(from.to_path_buf());
        return Ok(());
    }
    let names = std::fs::read_dir(from)?.map(|e| e.map(|e| e.file_name())).collect::<std::io::Result<Vec<_>>>()?;
    for name in names {
        merge_into(&from.join(&name), &to.join(&name), kept)?;
    }
    // Refused while a kept entry is still in it.
    let _ = std::fs::remove_dir(from);
    Ok(())
}

const PRESENT_POLL: std::time::Duration = std::time::Duration::from_millis(250);

pub fn title_of(path: &Path) -> String {
    let stem = if path.is_dir() { path.file_name() } else { path.file_stem() }.map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    let mut s = stem.replace('_', " ");
    for (open, close) in [('[', ']'), ('(', ')')] {
        while let (Some(a), Some(b)) = (s.find(open), s.find(close)) {
            if b < a {
                break;
            }
            s.replace_range(a..=b, " ");
        }
    }
    let is_version = |w: &str| {
        w.len() > 1 && w.starts_with(['v', 'V']) && w[1..].chars().all(|c| c.is_ascii_digit() || c == '.') && w[1..].starts_with(|c: char| c.is_ascii_digit())
    };
    let words: Vec<&str> = s.split_whitespace().filter(|w| !is_version(w)).collect();
    words.join(" ").trim_end_matches(['-', ' ']).trim().to_string()
}

/// Added by hand or imported from Lutris: a store that finds it installed takes it over.
fn unclaimed(g: &Game) -> bool {
    matches!(g.source.kind.as_str(), "manual" | "")
}

fn real(p: &Path) -> PathBuf {
    p.canonicalize().unwrap_or_else(|_| p.to_path_buf())
}

fn windows_before_launch() -> Option<Vec<String>> {
    crate::session::read_marker().and_then(|m| m.windows)
}

fn scan_dirs(settings: &serde_json::Map<String, serde_json::Value>) -> Vec<PathBuf> {
    let listed = settings.get("scan_dirs").and_then(|v| v.as_str()).unwrap_or("");
    listed.split(',').map(str::trim).filter(|d| !d.is_empty()).map(paths::expand).collect()
}

/// `dir` is one of the folders games are installed into, or holds one: never a single game's. `roots` are real paths, as
/// `install_roots` gives them.
fn is_root(dir: &Path, roots: &[PathBuf]) -> bool {
    let dir = real(dir);
    dir.parent().is_none() || roots.iter().any(|r| r.starts_with(&dir))
}

/// The library game a store's `sid` stands for: the store's own; else, for an install found in `dir`, a game no store has
/// claimed with that id or the one a Lutris import parked, then one whose exe or folder lies in `dir`. A live game before
/// an archived one, whichever way each is found.
fn store_twin<'a>(games: &'a [Resolved], source: &str, sid: &str, dir: Option<&Path>, roots: &[PathBuf]) -> Option<&'a Resolved> {
    let install = StoreInstall::new(source, sid, dir, roots);
    [true, false].into_iter().find_map(|live| {
        let pool = || games.iter().filter(move |x| x.game.removed_at.is_empty() == live);
        [Twin::Own, Twin::Named, Twin::Within].into_iter().find_map(|how| pool().find(|x| install.is(&x.game, how)))
    })
}

/// Every library game, live or archived, that `store_twin` could take for the store's `sid`.
fn store_twins<'a>(games: &'a [Resolved], source: &str, sid: &str, dir: Option<&Path>, roots: &[PathBuf]) -> Vec<&'a Resolved> {
    let install = StoreInstall::new(source, sid, dir, roots);
    games.iter().filter(|x| [Twin::Own, Twin::Named, Twin::Within].into_iter().any(|how| install.is(&x.game, how))).collect()
}

#[derive(Clone, Copy)]
enum Twin {
    Own,
    Named,
    Within,
}

struct StoreInstall<'a> {
    source: &'a str,
    sid: &'a str,
    found: bool,
    holder: Option<PathBuf>,
}

impl<'a> StoreInstall<'a> {
    fn new(source: &'a str, sid: &'a str, dir: Option<&Path>, roots: &[PathBuf]) -> Self {
        let dir = dir.filter(|d| !d.as_os_str().is_empty());
        StoreInstall { source, sid, found: dir.is_some(), holder: dir.filter(|d| !is_root(d, roots)).map(real) }
    }

    fn is(&self, g: &Game, how: Twin) -> bool {
        if self.sid.is_empty() {
            return false;
        }
        match how {
            Twin::Own => g.source.kind == self.source && g.source.id == self.sid,
            Twin::Named => {
                let parked = || g.extra.get("lutris").and_then(|l| l.get(format!("{}_manifest", self.source))).and_then(|v| v.as_str()) == Some(self.sid);
                self.found && unclaimed(g) && (g.source.id == self.sid || parked())
            }
            Twin::Within => {
                let Some(holder) = self.holder.as_deref().filter(|_| unclaimed(g)) else { return false };
                [(!g.launch.exe.is_empty()).then(|| g.exe_path()), (!g.source.dir.is_empty()).then(|| paths::expand(&g.source.dir))]
                    .into_iter()
                    .flatten()
                    .any(|p| real(&p).starts_with(holder))
            }
        }
    }
}

/// Why `dir` must not go to the trash: games are installed into it, or another game's exe, folder or prefix is in it, or it is
/// inside another game's folder. Archived games count: removing one leaves its files.
fn trash_refusal(dir: &Path, games: &[Resolved], roots: &[PathBuf], except: &[&str]) -> Option<String> {
    if is_root(dir, roots) {
        return Some(format!("refusing to trash {}", dir.display()));
    }
    let real_dir = real(dir);
    let user = games.iter().map(|x| &x.game).filter(|g| !except.contains(&g.id.as_str())).find(|g| {
        let at = |p: &String| (!p.is_empty()).then(|| real(&paths::expand(p)));
        let inside = at(&g.source.dir).is_some_and(|d| real_dir.starts_with(d));
        inside || [&g.launch.exe, &g.source.dir, &g.launch.prefix].into_iter().filter_map(at).any(|p| p.starts_with(&real_dir))
    });
    user.map(|g| format!("refusing to trash {}: {} uses it", dir.display(), g.id))
}

/// Held shared by an install or update of `sid` while its verb runs, alone by a trash, in any process; `None` while ruled out.
fn download_lock(source: &str, sid: &str, alone: bool) -> Result<Option<std::fs::File>> {
    let name: String = format!("{source}-{sid}").chars().map(|c| if c.is_ascii_alphanumeric() || "._-".contains(c) { c } else { '_' }).collect();
    let p = paths::state_home().join("downloads").join(name);
    std::fs::create_dir_all(p.parent().unwrap())?;
    let f = std::fs::OpenOptions::new().create(true).truncate(false).write(true).open(p)?;
    match if alone { f.try_lock() } else { f.try_lock_shared() } {
        Ok(()) => Ok(Some(f)),
        Err(std::fs::TryLockError::WouldBlock) => Ok(None),
        Err(std::fs::TryLockError::Error(e)) => Err(e.into()),
    }
}

/// How a store's report comes in, for `added_at`: a scan finds what was there all along; an install lands the game as new, an
/// add from the store's page unless the library held it already; either brings an archived one back.
#[derive(Clone, Copy)]
enum Arrival {
    Found,
    Installed,
    Added,
}

fn free_id(slug: &str, source: &str, sid: &str, taken: &[String]) -> String {
    let free = |id: &str| !taken.iter().any(|t| t == id) && !paths::game_dir(id).join("game.toml").exists();
    let slug = if slug.is_empty() { crate::slug::slug(&format!("{source} {sid}")) } else { slug.to_string() };
    if free(&slug) {
        return slug;
    }
    let base = format!("{slug}-{source}");
    std::iter::once(base.clone()).chain((2..).map(|n| format!("{base}-{n}"))).find(|id| free(id)).unwrap_or(base)
}

/// What the hooks, `ExecStopPost` and the game need of the launcher's environment.
pub(crate) fn passthrough_env() -> BTreeMap<String, String> {
    let mut env = BTreeMap::new();
    // The GAMESCOPE_*, STEAM_GAME_DISPLAY_0 and SDL_* names are what gamescope exports to its child: a game started from inside it lands on its display.
    for k in [
        "PATH",
        "HOME",
        "XDG_RUNTIME_DIR",
        "DBUS_SESSION_BUS_ADDRESS",
        "WAYLAND_DISPLAY",
        "DISPLAY",
        "XDG_CURRENT_DESKTOP",
        "XDG_SESSION_TYPE",
        "GI_TYPELIB_PATH",
        "RUST_LOG",
        "GAMESCOPE_WAYLAND_DISPLAY",
        crate::nest::OWN_ENV,
        "STEAM_GAME_DISPLAY_0",
        "SDL_VIDEODRIVER",
        "SDL_VIDEO_MINIMIZE_ON_FOCUS_LOSS",
        "vk_xwayland_wait_ready",
    ]
    .into_iter()
    .chain(paths::PROFILE_VARS)
    {
        if let Ok(v) = std::env::var(k) {
            env.insert(k.to_string(), v);
        }
    }
    for var in crate::desktop::HOST_VARS.map(crate::desktop::host_var) {
        if let Ok(v) = std::env::var(&var) {
            env.insert(var, v);
        }
    }
    env.insert("PATH".into(), crate::tools::search_path().to_string_lossy().into_owned());
    env.insert("UNIVERSE_BIN".into(), paths::self_exe().to_string_lossy().to_string());
    env
}

/// The media providers block on the network; a worker thread keeps the runtime free.
pub(crate) async fn blocking<T: Send + 'static>(f: impl FnOnce() -> Result<T> + Send + 'static) -> Result<T> {
    tokio::task::spawn_blocking(f).await.map_err(|e| Error::Io(e.to_string()))?
}

fn load_source_caches(sources: &[Source]) -> BTreeMap<String, Vec<serde_json::Map<String, serde_json::Value>>> {
    let mut caches = BTreeMap::new();
    for m in sources {
        if let Some(v) = std::fs::read_to_string(m.data_dir().join("library.json")).ok().and_then(|s| serde_json::from_str(&s).ok()) {
            caches.insert(m.id().to_string(), v);
        }
    }
    caches
}

/// A store's `update` row may name an install at the published build (`current`), one it would not update (`skipped`), or one it could not be asked about.
fn pending(u: &serde_json::Map<String, serde_json::Value>) -> bool {
    u.get("skipped").and_then(|s| s.as_str()).is_none_or(str::is_empty)
        && u.get("current") != Some(&serde_json::Value::Bool(true))
        && !crate::upstream::unanswered(u)
}

/// A store update: the titles it updated, and the library ids of the games it left because they were running or busy.
#[derive(Debug, Default, PartialEq, serde::Serialize)]
pub struct StoreUpdate {
    pub updated: usize,
    pub busy: Vec<String>,
}

fn runtime_of(c: &Current, seed: Runtime) -> Runtime {
    crate::session::read_marker().filter(|m| m.current.session_id == c.session_id).and_then(|m| m.runtime).unwrap_or(seed)
}

fn change_runtime(c: &Current, seed: Runtime, f: impl FnOnce(&mut Runtime)) -> Result<Runtime> {
    crate::session::change_runtime(&c.session_id, || seed, f)?.ok_or_else(|| Error::NotFound("no session running".into()))
}

pub struct Core {
    pub config: RwLock<Config>,
    pub modules: RwLock<Vec<Module>>,
    pub sources: RwLock<Vec<Source>>,
    pub games: RwLock<Vec<Resolved>>,
    source_libraries: Mutex<BTreeMap<String, Vec<serde_json::Map<String, serde_json::Value>>>>,
    source_logins: Mutex<BTreeMap<String, String>>,
    /// `<source>:<game_id>` → the pid of the source process installing or updating it, while it runs.
    source_jobs: std::sync::Mutex<BTreeMap<String, u32>>,
    logins_probed: tokio::sync::OnceCell<()>,
    pub(crate) scope: std::sync::OnceLock<String>,
    nest: std::sync::OnceLock<Option<crate::nest::Nest>>,
    /// A freeze and the thaw behind it run in order: the hooks behind them toggle state.
    pub(crate) freezes: tokio::sync::Mutex<()>,
    /// HOME's runtime changes run one at a time: each rewrites MangoHud's conf from the state the last one left.
    runtime_changes: tokio::sync::Mutex<()>,
    media_stop: std::sync::atomic::AtomicBool,
    thumbs: crate::thumbs::Maker,
    pub(crate) host: Host,
    pub(crate) component_jobs: std::sync::Mutex<BTreeMap<String, std::sync::Arc<std::sync::atomic::AtomicBool>>>,
    /// The launches of this process still preparing, each by the flag that calls it off.
    pub(crate) launches: std::sync::Mutex<Vec<std::sync::Arc<std::sync::atomic::AtomicBool>>>,
    /// The question being answered, by the flag that calls it off.
    pub(crate) asking: std::sync::Mutex<crate::ask::Asking>,
    pub(crate) prepared: std::sync::Mutex<Option<crate::ask::Begun>>,
    pub(crate) ear: std::sync::Mutex<Option<std::sync::Arc<crate::voice::Ear>>>,
    notice: tokio::sync::watch::Sender<Option<crate::desktop::notify::Notice>>,
    noticing: tokio::sync::Mutex<()>,
}

impl Core {
    fn new(config: Config, host: Host) -> Core {
        let modules = modules::discover(&config);
        let sources = sources::discover(&config);
        let games = library::load_all(&config, &modules);
        let caches = load_source_caches(&sources);
        Core {
            config: RwLock::new(config),
            modules: RwLock::new(modules),
            sources: RwLock::new(sources),
            games: RwLock::new(games),
            source_libraries: Mutex::new(caches),
            source_logins: Mutex::new(BTreeMap::new()),
            source_jobs: std::sync::Mutex::new(BTreeMap::new()),
            logins_probed: tokio::sync::OnceCell::new(),
            scope: std::sync::OnceLock::new(),
            nest: std::sync::OnceLock::new(),
            freezes: tokio::sync::Mutex::new(()),
            runtime_changes: tokio::sync::Mutex::new(()),
            media_stop: std::sync::atomic::AtomicBool::new(false),
            thumbs: crate::thumbs::Maker::default(),
            host,
            component_jobs: std::sync::Mutex::new(BTreeMap::new()),
            launches: std::sync::Mutex::new(Vec::new()),
            asking: Default::default(),
            prepared: std::sync::Mutex::new(None),
            ear: Default::default(),
            notice: Default::default(),
            noticing: Default::default(),
        }
    }

    /// Draws what `set_notice` says as one desktop notification, until it says `None` or the player closes it.
    pub async fn follow_notice(&self, on_action: impl FnMut(&str)) -> Result<()> {
        let _one = self.noticing.lock().await;
        let notices = self.notice.subscribe();
        let conn = zbus::Connection::session().await.map_err(|e| Error::Unavailable(format!("no session bus: {e}")))?;
        crate::desktop::notify::follow(&conn, notices, on_action).await.map_err(Error::Unavailable)
    }

    pub fn set_notice(&self, notice: Option<crate::desktop::notify::Notice>) {
        self.notice.send_replace(notice);
    }

    pub async fn open() -> Result<Core> {
        if let Err(e) = crate::config::migrate(&paths::config_file()) {
            tracing::warn!("{}: {e}", paths::config_file().display());
        }
        let config = Config::load()?;
        let host = Host::live(&config);
        Core::open_with(config, host).await
    }

    pub async fn open_with(config: Config, host: Host) -> Result<Core> {
        std::fs::create_dir_all(paths::games_dir())?;
        crate::ask::sweep();
        crate::extensions::sweep();
        let core = Core::new(config, host);
        if let Err(e) = core.reconcile().await {
            tracing::warn!("session left open: {e}");
        }
        Ok(core)
    }

    /// The core on the default settings, nothing made or reconciled: doctor's, when config.toml does not read.
    pub fn on_defaults() -> Core {
        let config = Config::default();
        let host = Host::live(&config);
        Core::new(config, host)
    }

    async fn refresh_login(&self, m: &Source) {
        let user = self
            .run_verb(m, "status", &[], None)
            .await
            .ok()
            .and_then(|ev| ev.into_iter().find_map(|e| if let SourceEvent::LoggedIn { user } = e { Some(user) } else { None }));
        let mut logins = self.source_logins.lock().await;
        match user {
            Some(u) => logins.insert(m.id().to_string(), u),
            None => logins.remove(m.id()),
        };
    }

    /// Login probes reach the network: once per process, on the first call that reports them.
    async fn ensure_logins(&self) {
        self.logins_probed
            .get_or_init(|| async {
                let sources: Vec<Source> = self.sources.read().await.iter().filter(|m| m.active()).cloned().collect();
                for m in sources {
                    self.refresh_login(&m).await;
                }
            })
            .await;
    }

    pub async fn reload_all(&self) {
        let config = self.config.read().await.clone();
        let modules = self.modules.read().await.clone();
        *self.games.write().await = library::load_all(&config, &modules);
    }

    pub async fn reload_game(&self, id: &str) -> Result<()> {
        let config = self.config.read().await.clone();
        let modules = self.modules.read().await.clone();
        let toml_path = paths::game_dir(id).join("game.toml");
        let mut games = self.games.write().await;
        games.retain(|g| g.game.id != id);
        if toml_path.exists() {
            games.push(library::load_one(Game::load(&toml_path)?, &config, &modules));
        }
        library::sort_default(&mut games);
        Ok(())
    }

    pub async fn list(&self) -> Vec<serde_json::Value> {
        let games = self.games.read().await;
        games.iter().filter(|g| g.game.removed_at.is_empty()).map(|g| g.to_json()).collect()
    }

    pub async fn list_of(&self, fields: &[String]) -> Vec<serde_json::Value> {
        let games = self.games.read().await;
        games.iter().filter(|g| g.game.removed_at.is_empty()).map(|g| g.to_json_of(fields)).collect()
    }

    pub async fn removed(&self) -> Vec<serde_json::Value> {
        let games = self.games.read().await;
        games.iter().filter(|g| !g.game.removed_at.is_empty()).map(|g| g.to_json()).collect()
    }

    pub async fn get(&self, id: &str) -> Result<Resolved> {
        let games = self.games.read().await;
        games.iter().find(|g| g.game.id == id).cloned().ok_or_else(|| Error::NotFound(id.into()))
    }

    /// The sites the game's title can be searched on, each with its link: `[{id, label, url}]`.
    pub async fn search_links(&self, id: &str) -> Result<Vec<serde_json::Value>> {
        Ok(crate::links::search_links(&self.get(id).await?.game.title))
    }

    /// Opens a web link where the session can: `{opened, via, url}`, `via` "browser", "steam" or "none" (nothing here shows it: the caller shows the link).
    pub async fn open_url(&self, url: &str) -> Result<serde_json::Value> {
        crate::links::open(url, self.under_steam()).await
    }

    pub async fn resolve(&self, query: &str) -> Vec<String> {
        library::resolve_query(&self.games.read().await, query).iter().map(|g| g.game.id.clone()).collect()
    }

    pub async fn resolve_one(&self, query: &str) -> Result<String> {
        if self.games.read().await.iter().any(|g| g.game.id == query) {
            return Ok(query.to_string());
        }
        let ids = self.resolve(query).await;
        match ids.len() {
            0 => Err(Error::NotFound(query.into())),
            1 => Ok(ids[0].clone()),
            _ => Err(Error::Ambiguous(ids.join(", "))),
        }
    }

    pub async fn set(&self, id: &str, key: &str, value: &str) -> Result<()> {
        let r = self.get(id).await?;
        let modules = self.modules.read().await.clone();
        let top = key.split('.').next().unwrap_or("");
        let real_key = if modules.iter().any(|m| m.id() == top) { format!("modules.{key}") } else { key.to_string() };
        if let Some(rest) = real_key.strip_prefix("modules.") {
            let (mid, skey) = rest.split_once('.').ok_or_else(|| Error::Invalid(format!("bad key {key}")))?;
            let m = modules.iter().find(|m| m.id() == mid).ok_or_else(|| Error::NotFound(format!("module {mid}")))?;
            if !value.is_empty() {
                m.validate_setting(skey, value, true)?;
            }
        }
        if let Some(rest) = real_key.strip_prefix("sources.") {
            let (sid, skey) = rest.split_once('.').ok_or_else(|| Error::Invalid(format!("bad key {key}")))?;
            let s = self.source_or_hint(sid).await?;
            if !value.is_empty() {
                s.validate_setting(skey, value, true)?;
            }
        }
        let mut value = value.to_string();
        if real_key == "launch.runner" && !value.is_empty() {
            value = crate::runners::spec(&value).ok_or_else(|| Error::Invalid(format!("unknown runner {value}")))?.id.into();
        }
        if let Some(field) = real_key.strip_prefix("launch.") {
            crate::launch_keys::validate(crate::launch_keys::Scope::Game, field, &value)?;
        }
        if let Some(field) = real_key.strip_prefix("version.") {
            value = crate::versions::checked(field, &value)?;
        }
        if let Some(okey) = real_key.strip_prefix("launch.options.") {
            let spec = crate::runners::spec(&r.game.runner_id()).ok_or_else(|| Error::Invalid(format!("{id} has no known runner")))?;
            if !value.is_empty() {
                spec.validate_option(okey, &value)?;
            }
        }
        crate::game::set_key(&r.game.toml_path(), &real_key, &value)?;
        self.reload_game(id).await
    }

    /// One file picked by hand: it lands as new. A ROM import (`import_roms`) finds what was there all along.
    pub async fn add_game(&self, v: &serde_json::Value) -> Result<String> {
        self.add_game_with(v, true).await
    }

    async fn add_game_with(&self, v: &serde_json::Value, stamp: bool) -> Result<String> {
        let field = |k: &str| v.get(k).and_then(|x| x.as_str()).unwrap_or("").trim().to_string();
        let spec = crate::runners::spec(&field("runner")).ok_or_else(|| Error::Invalid(format!("unknown runner '{}'", field("runner"))))?;
        let exe = field("exe");
        if exe.is_empty() {
            return Err(Error::Invalid("a game file is needed".into()));
        }
        let path = paths::expand(&exe);
        let path = if path.is_absolute() { path } else { std::env::current_dir().map(|d| d.join(&path)).unwrap_or(path) };
        if spec.file_required && !path.exists() {
            return Err(Error::NotFound(path.to_string_lossy().into()));
        }
        if let Some(recomp) = crate::recomp::of(spec.id).filter(|r| !r.plays(&path)) {
            return Err(Error::Invalid(format!("{} plays {} only", spec.name, recomp.game)));
        }
        let title = if field("title").is_empty() { title_of(&path) } else { field("title") };
        if title.is_empty() {
            return Err(Error::Invalid("a title is needed".into()));
        }
        let mut g = Game::new(&title);
        if stamp {
            g.mark_added();
        }
        if g.id.is_empty() {
            return Err(Error::Invalid(format!("'{title}' makes no id")));
        }
        if g.toml_path().exists() {
            return Err(Error::Invalid(format!("{} is already in the library", g.id)));
        }
        g.launch.runner = spec.id.into();
        g.launch.exe = path.to_string_lossy().into();
        g.platform = if field("platform").is_empty() { spec.default_platform().into() } else { field("platform") };
        if spec.kind == crate::runners::Kind::Emulator {
            g.launch.arch = String::new();
        }
        if matches!(spec.kind, crate::runners::Kind::Proton | crate::runners::Kind::Wine) {
            let cfg = self.config.read().await.clone();
            g.launch.prefix = cfg.prefixes_root().join(&g.id).to_string_lossy().into();
            g.source.dir = path.parent().map(|p| p.to_string_lossy().into()).unwrap_or_default();
        }
        g.save()?;
        self.reload_game(&g.id).await?;
        Ok(g.id)
    }

    pub async fn runners(&self) -> Vec<serde_json::Value> {
        let cfg = self.config.read().await.clone();
        crate::runners::RUNNERS.iter().map(|s| crate::runners::to_json(s, &cfg)).collect()
    }

    pub async fn set_runner_setting(&self, runner: &str, key: &str, value: &str) -> Result<()> {
        let spec = crate::runners::spec(runner).ok_or_else(|| Error::NotFound(format!("runner {runner}")))?;
        if key == "gamescope" && !matches!(value, "" | "true" | "false") {
            return Err(Error::Invalid("gamescope must be true or false".into()));
        }
        if key == "build" && !matches!(value, "" | "latest") && crate::components::find_build(spec.id, value).is_none_or(|b| b.version != value) {
            return Err(Error::NotFound(format!("{} {value} is not installed: build takes latest, a version Universe installed, or nothing", spec.id)));
        }
        if !matches!(key, "exe" | "args" | "gamescope" | "build") && !value.is_empty() {
            spec.validate_option(key, value)?;
        }
        Config::set_key(&paths::config_file(), &format!("runners.{}.{key}", spec.id), value)?;
        self.reload_config().await
    }

    async fn uninstaller(&self, game: &Game) -> Option<Source> {
        if game.source.id.is_empty() {
            return None;
        }
        self.game_source(game).await.filter(|s| s.can("uninstall"))
    }

    /// The store that removes the game's files itself; `None` when `uninstall` trashes its folder.
    pub async fn uninstall_via(&self, id: &str) -> Result<Option<String>> {
        let r = self.get(id).await?;
        Ok(self.uninstaller(&r.game).await.map(|s| s.name().to_string()))
    }

    /// The game stays in the library with its hours, journal and recordings, not installed.
    pub async fn uninstall(&self, id: &str) -> Result<()> {
        let r = self.get(id).await?;
        let _held = self.hold_files(&[&r.game]).await?;
        match self.uninstaller(&r.game).await {
            Some(m) => {
                self.run_verb(&m, "uninstall", std::slice::from_ref(&r.game.source.id), None).await?;
            }
            None => {
                let mut dir = paths::expand(&r.game.source.dir);
                if r.game.source.dir.is_empty() || !dir.is_dir() {
                    return Err(Error::Invalid(format!("{id} has no install folder")));
                }
                // A Lutris import from before the manifest was looked for above the exe holds the exe's folder, not the install's.
                if r.game.imported_from_lutris() {
                    let stops: Vec<PathBuf> = [&r.game.launch.prefix].into_iter().filter(|p| !p.is_empty()).map(|p| paths::expand(p)).collect();
                    if let Some((root, _)) = crate::lutris::find_gog_manifest(&dir, &stops) {
                        dir = root;
                    }
                }
                let roots = self.install_roots().await;
                if let Some(why) = trash_refusal(&dir, &self.games.read().await, &roots, &[id]) {
                    return Err(Error::Invalid(why));
                }
                trash(&dir)?;
            }
        }
        let toml = r.game.toml_path();
        for key in ["source.dir", "source.build_id", "launch.exe"] {
            crate::game::set_key(&toml, key, "")?;
        }
        self.reload_game(id).await
    }

    pub async fn remove(&self, id: &str, purge: bool) -> Result<()> {
        let r = self.get(id).await?;
        let _held = if purge { Some(self.hold_files(&[&r.game]).await?) } else { None };
        let config = self.config.read().await.clone();
        let prefix = crate::launcher::prefix_of(&r.game, &config);
        if purge && prefix.starts_with(config.prefixes_root()) {
            if let Some(other) = crate::launcher::prefix_sharer(&r.game, &self.games.read().await, &config) {
                return Err(Error::Invalid(format!("refusing to trash {}: {} uses it too", prefix.display(), other.id)));
            }
        }
        if purge && prefix.starts_with(config.prefixes_root()) && prefix.is_dir() {
            self.backup_before(&r.game).await?;
        }
        let root = config.recordings_root();
        let from = root.join(id);
        if from.is_dir() {
            let archive = root.join(".archive");
            std::fs::create_dir_all(&archive)?;
            let mut kept = Vec::new();
            merge_into(&from, &archive.join(id), &mut kept)?;
            for p in kept {
                tracing::warn!("recordings: {} stays, its name is already archived", p.display());
            }
        }
        if purge {
            let logs = paths::game_logs_dir(id);
            if logs.is_dir() && trash(&logs).is_err() {
                tracing::warn!("trash {} failed; left in place", logs.display());
            }
            // Only a prefix under prefixes_root is Universe's: a store's (Steam's compatdata) or an imported one stays.
            if prefix.starts_with(config.prefixes_root()) && prefix.is_dir() && trash(&prefix).is_err() {
                tracing::warn!("trash {} failed; left in place", prefix.display());
            }
        }
        crate::game::set_key(&r.game.toml_path(), "hidden", "true")?;
        let mut g = Game::load(&r.game.toml_path())?;
        g.removed_at = chrono::Local::now().to_rfc3339();
        g.save()?;
        self.reload_game(id).await
    }

    /// Returns the archived recordings left in `.archive` because a file of that name is back in place.
    pub async fn restore(&self, id: &str) -> Result<Vec<PathBuf>> {
        let r = self.get(id).await?;
        if r.game.removed_at.is_empty() {
            return Err(Error::Invalid(format!("{id} is in the library")));
        }
        let root = self.config.read().await.recordings_root();
        let kept = unarchive_recordings(&root, id)?;
        let mut g = Game::load(&r.game.toml_path())?;
        g.removed_at.clear();
        g.hidden = false;
        g.save()?;
        self.reload_game(id).await?;
        Ok(kept)
    }

    /// Whether the first-run setup ran on this machine, in any frontend: one flag for all of them.
    pub fn onboarded(&self) -> bool {
        paths::onboarded_file().exists()
    }

    pub fn mark_onboarded(&self) -> Result<()> {
        let file = paths::onboarded_file();
        if let Some(parent) = file.parent() {
            std::fs::create_dir_all(parent)?;
        }
        std::fs::write(file, "")?;
        Ok(())
    }

    /// For a frontend's start only: it records this version as seen (`changelog::whats_new`).
    pub async fn whats_new(&self) -> Vec<crate::changelog::Release> {
        let shown = self.config.read().await.desktop.whats_new;
        blocking(move || Ok(crate::changelog::whats_new(shown))).await.unwrap_or_default()
    }

    pub async fn discover(&self) -> crate::discover::Report {
        let config = self.config.read().await.clone();
        blocking(move || Ok(crate::discover::run(&config))).await.unwrap_or_default()
    }

    /// What a first run shows, one read for every frontend: `discover()`, the stores already on the machine (signed in, or with their launcher found) and the SD card or second disk, if any.
    pub async fn first_run(&self) -> crate::discover::Setup {
        let report = self.discover().await;
        let sources = self.sources().await;
        let config = self.config.read().await.clone();
        let steam = !self.under_steam();
        blocking(move || {
            let mut setup = crate::discover::setup(report, &sources, &config);
            setup.steam = if steam { crate::steam_shortcut::offer() } else { None };
            Ok(setup)
        })
        .await
        .unwrap_or_default()
    }

    /// Universe in every Steam user's library, Steam closed first and started again when it runs: the first run's one button on a Deck.
    pub async fn steam_add(&self) -> Result<crate::steam_shortcut::Outcome> {
        let out = blocking(move || Ok(crate::steam_shortcut::sync(false, true))).await?;
        match out.ok {
            true => Ok(out),
            false => Err(Error::Unavailable(out.notes.join("; "))),
        }
    }

    /// The games under the emulators' own folders that are not in the library, added when `apply`; their art is the caller's
    /// to fetch after (`media_refresh_many`), so the games are in before the network is asked.
    pub async fn import_roms(&self, apply: bool) -> Result<crate::roms::Report> {
        self.import_roms_in(apply, None).await
    }

    /// `import_roms` for one folder the user points at, read for every installed emulator.
    pub async fn import_folder(&self, dir: &str, apply: bool) -> Result<crate::roms::Report> {
        let dir = paths::expand(dir);
        if !dir.is_dir() {
            return Err(Error::Invalid(format!("{} is not a folder", dir.display())));
        }
        if apply {
            self.remember_rom_folder(&dir).await;
        }
        self.import_roms_in(apply, Some(dir)).await
    }

    /// A config Universe may not write (home-manager's) still imports, and forgets the folder.
    async fn remember_rom_folder(&self, dir: &Path) {
        let mut folders = self.config.read().await.paths.rom_folders.clone();
        if folders.iter().any(|f| paths::expand(f) == dir) {
            return;
        }
        folders.push(dir.to_string_lossy().into());
        let list = toml::Value::Array(folders.into_iter().map(toml::Value::String).collect()).to_string();
        let written = match Config::set_key(&paths::config_file(), "paths.rom_folders", &list) {
            Ok(()) => self.reload_config().await,
            Err(e) => Err(e),
        };
        if let Err(e) = written {
            tracing::warn!("{} not remembered: {e}", dir.display());
        }
    }

    async fn import_roms_in(&self, apply: bool, dir: Option<PathBuf>) -> Result<crate::roms::Report> {
        let config = self.config.read().await.clone();
        let existing: Vec<PathBuf> = self.games.read().await.iter().map(|g| paths::expand(&g.game.launch.exe)).filter(|p| !p.as_os_str().is_empty()).collect();
        let mut report = blocking(move || {
            Ok(match dir {
                Some(dir) => crate::roms::scan_dir(&config, &existing, &dir),
                None => crate::roms::scan(&config, &existing),
            })
        })
        .await?;
        if !apply {
            return Ok(report);
        }
        report.applied = true;
        let mut added = Vec::new();
        for f in std::mem::take(&mut report.imported) {
            match self.add_game_with(&serde_json::json!({"runner": f.runner, "exe": f.path, "title": f.title}), false).await {
                Ok(_) => added.push(f),
                Err(e) => report.skipped.push(crate::roms::Skipped { path: f.path, reason: e.to_string() }),
            }
        }
        report.imported = added;
        Ok(report)
    }

    /// `universe rescan`: config and library reread, then the emulators' folders.
    pub async fn rescan(&self) -> Result<crate::roms::Report> {
        self.reload_config().await?;
        self.import_roms(true).await
    }

    pub async fn import_lutris(&self, apply: bool) -> Result<crate::lutris::Report> {
        let config = self.config.read().await.clone();
        let report = crate::lutris::import(&config, apply)?;
        if apply {
            self.reload_all().await;
        }
        Ok(report)
    }

    pub(crate) fn hook_env_base(&self, r: &Resolved) -> HookEnv {
        let mut env = HookEnv::default();
        env.set("GAME_ID", r.game.id.clone());
        env.set("GAME_SLUG", r.game.id.clone());
        env.set("GAME_TITLE", r.game.title.clone());
        env.set("GAME_DIR", r.game.game_root().to_string_lossy().to_string());
        env.set("GAME_EXE", r.game.exe_path().to_string_lossy().to_string());
        env.set("GAME_TOML", r.game.toml_path().to_string_lossy().to_string());
        env.set("JOURNAL_DIR", r.game.journal_dir().to_string_lossy().to_string());
        env.set("SCREENSHOTS_DIR", r.game.screenshots_dir().to_string_lossy().to_string());
        for (k, v) in passthrough_env() {
            env.set(&k, v);
        }
        env.set("UNIVERSE_GAME_JSON", r.to_json().to_string());
        env
    }

    pub(crate) fn module_env(&self, h: &Hooker, game: Option<&Game>, cfg: &Config, base: &HookEnv) -> HookEnv {
        let mut env = base.clone();
        if let Some(g) = game {
            env.set("RECORDINGS_DIR", cfg.recordings_root().join(&g.id).to_string_lossy().to_string());
        }
        match h {
            Hooker::Module(m) => env.set("MODULE_SETTINGS_JSON", serde_json::Value::Object(m.merged_settings(cfg, game)).to_string()),
            Hooker::Source(s) => {
                env.set("SOURCE_SETTINGS_JSON", serde_json::Value::Object(s.merged_settings(cfg, game)).to_string());
                env.set("SOURCE_GAME_ID", game.map(|g| g.source.id.clone()).unwrap_or_default());
            }
        }
        env
    }

    /// The modules on for the game, then the source it came from when that declares the hook.
    pub(crate) async fn hook_modules(&self, r: &Resolved, hook: &str) -> Vec<Hooker> {
        let cfg = self.config.read().await.clone();
        let mut out: Vec<Hooker> = self.modules_with_hook(&cfg, Some(&r.game), hook).await.into_iter().map(Hooker::Module).collect();
        if let Some(s) = self.game_source(&r.game).await.filter(|s| s.hook(hook).is_some()) {
            out.push(Hooker::Source(s));
        }
        out
    }

    /// The active source the game was installed or found by.
    pub(crate) async fn game_source(&self, game: &Game) -> Option<Source> {
        self.sources.read().await.iter().find(|s| s.active() && s.id() == game.source.kind).cloned()
    }

    /// The active modules declaring `hook` and switched on for `game`, or globally without one; a game's runner kind must be one
    /// the module's `[applies]` takes.
    pub(crate) async fn modules_with_hook(&self, cfg: &Config, game: Option<&Game>, hook: &str) -> Vec<Module> {
        let kind = game.map(Game::runner_kind);
        let runner = game.map(Game::runner_id);
        let platform = game.map(|g| {
            if g.platform.is_empty() {
                crate::runners::spec(&g.runner_id()).map(|s| s.default_platform().to_string()).unwrap_or_default()
            } else {
                g.platform.clone()
            }
        });
        self.modules
            .read()
            .await
            .iter()
            .filter(|m| m.active() && m.hook(hook).is_some() && kind.is_none_or(|k| m.manifest.applies.takes(k)))
            .filter(|m| runner.as_ref().is_none_or(|r| m.manifest.applies.takes_runner(r)))
            .filter(|m| platform.as_deref().is_none_or(|p| m.manifest.applies.takes_platform(p)))
            .filter(|m| m.merged_settings(cfg, game).get("enabled").and_then(|v| v.as_bool()).unwrap_or(true))
            .cloned()
            .collect()
    }

    pub fn nest(&self) -> Option<&crate::nest::Nest> {
        self.nest.get_or_init(|| crate::nest::Nest::open().inspect_err(|e| tracing::debug!("nest: {e}")).ok()).as_ref()
    }

    fn nest_or(&self) -> Result<&crate::nest::Nest> {
        self.nest().ok_or_else(|| Error::Unavailable("not inside gamescope".into()))
    }

    /// Inside Steam's gamescope (Game Mode): Steam owns the HUD, the frame limit, volume, screenshots and power.
    pub fn under_steam(&self) -> bool {
        self.nest().is_some_and(|n| n.steam)
    }

    fn steam_owns(&self, what: &str) -> Result<()> {
        match self.under_steam() {
            true => Err(Error::Unavailable(format!("{what} belongs to Steam in Game Mode"))),
            false => Ok(()),
        }
    }

    pub async fn desktop(&self) -> crate::desktop::Profile {
        crate::desktop::detect(&*self.config.read().await)
    }

    /// The running game's window, as the desktop sees it: `None` before it maps; `Unavailable` where no window list is reachable.
    pub async fn session_window(&self) -> Result<Option<crate::desktop::Toplevel>> {
        if self.current().await.is_none() {
            return Err(Error::NotFound("no session running".into()));
        }
        let windows = crate::desktop::list_windows(self.desktop().await).await.map_err(Error::Unavailable)?;
        self.session_window_of(&windows).await
    }

    async fn session_window_of(&self, windows: &[crate::desktop::Toplevel]) -> Result<Option<crate::desktop::Toplevel>> {
        let Some(c) = self.current().await else { return Err(Error::NotFound("no session running".into())) };
        if self.desktop().await == crate::desktop::Profile::Cosmic {
            let before = windows_before_launch();
            return Ok(match c.gamescope_pid {
                0 => before.and_then(|before| crate::desktop::game_window(windows, &before)),
                _ => crate::desktop::launcher_window(windows, &before.unwrap_or_default(), true),
            });
        }
        if c.gamescope_pid != 0 {
            return Ok(crate::desktop::pick_window(windows, |pid| pid == i64::from(c.gamescope_pid)));
        }
        let Some(cg) = self.host.units.cgroup(&c.unit).await else { return Ok(None) };
        Ok(crate::desktop::pick_window(windows, |pid| crate::desktop::pid_in_cgroup(pid, &cg)))
    }

    /// Waits for the session's window, then focuses it; `None` once the session ended or `timeout` ran out.
    pub async fn wait_session_window(&self, session_id: &str, timeout: std::time::Duration) -> Result<Option<crate::desktop::Toplevel>> {
        if !self.current().await.is_some_and(|c| c.gamescope_pid != 0) {
            crate::desktop::list_windows(self.desktop().await).await.map_err(Error::Unavailable)?;
        }
        let deadline = std::time::Instant::now() + timeout;
        loop {
            let Some(c) = self.current().await else { return Ok(None) };
            if c.session_id != session_id {
                return Ok(None);
            }
            // On the launcher's gamescope the shell's toplevel is the gamescope's; without the extension a stand-in carries its pid.
            // Under Steam nothing shows a window no app id claims: each new window of the game takes the launcher's as it maps.
            if c.gamescope_pid != 0 && self.under_steam() {
                self.nest_or()?.show(c.launcher_pid, true, Some(&c.unit))?;
            }
            let window = if c.gamescope_pid == 0 {
                self.session_window().await?
            } else if self.nest_or()?.game_shown(c.launcher_pid, Some(&c.unit))? {
                match self.session_window().await {
                    Err(Error::Unavailable(_)) => Some(crate::desktop::Toplevel { pid: i64::from(c.gamescope_pid), focused: true, ..Default::default() }),
                    w => w?,
                }
            } else {
                None
            };
            if let Some(w) = window {
                if !w.id.is_empty() {
                    if let Err(e) = crate::desktop::activate_window(self.desktop().await, &w.id).await {
                        tracing::warn!("activate {}: {e}", w.id);
                    }
                }
                return Ok(Some(w));
            }
            if std::time::Instant::now() > deadline {
                return Ok(None);
            }
            tokio::time::sleep(std::time::Duration::from_millis(150)).await;
        }
    }

    /// The window a recording takes: HOME's pick at once when it is the game's only one or full screen, else once unchanged for
    /// `grace`. A launcher that opened first is left for the game's window later (`wait_window_left`).
    pub async fn wait_recorded_window(&self, session_id: &str, timeout: Duration, grace: Duration) -> Result<Option<crate::desktop::Toplevel>> {
        // gamescope's own window shows the launcher and the game alike.
        if self.current().await.is_some_and(|c| c.gamescope_pid != 0) {
            return self.wait_session_window(session_id, timeout).await;
        }
        let profile = self.desktop().await;
        let deadline = Instant::now() + timeout;
        let mut seen: Option<(String, Instant)> = None;
        while self.current().await.is_some_and(|c| c.session_id == session_id) {
            let late = Instant::now() >= deadline;
            let mut windows = crate::desktop::list_windows(profile).await.map_err(Error::Unavailable)?;
            match self.session_window_of(&windows).await? {
                Some(w) => {
                    windows.retain(|other| other.id != w.id);
                    let alone = self.session_window_of(&windows).await?.is_none();
                    let since = seen.as_ref().filter(|(id, _)| *id == w.id).map_or_else(Instant::now, |(_, at)| *at);
                    if alone || w.fullscreen || since.elapsed() >= grace || late {
                        return Ok(Some(w));
                    }
                    seen = Some((w.id, since));
                }
                None => seen = None,
            }
            if late {
                break;
            }
            tokio::time::sleep(Duration::from_millis(150)).await;
        }
        Ok(None)
    }

    /// Waits until a recording of `window` should move on: it closed, or it was not full screen and the game now is, in another,
    /// or HOME's pick stays another for `SETTLED` polls. `false` once the session ended or `timeout` ran out.
    pub async fn wait_window_left(&self, session_id: &str, window: &str, timeout: Duration, poll: Duration) -> Result<bool> {
        const SETTLED: u32 = 5;
        let profile = self.desktop().await;
        crate::desktop::list_windows(profile).await.map_err(Error::Unavailable)?;
        let deadline = Instant::now() + timeout;
        let mut passed_over = 0;
        while self.current().await.is_some_and(|c| c.session_id == session_id) {
            // A list that fails says nothing of the window: a locked GNOME turns the extension off.
            if let Ok(windows) = crate::desktop::list_windows(profile).await {
                match windows.iter().find(|w| w.id == window) {
                    None => return Ok(true),
                    Some(w) if w.fullscreen || w.minimized || w.hidden => passed_over = 0,
                    Some(_) => match self.session_window_of(&windows).await.ok().flatten().filter(|g| g.id != window) {
                        Some(g) if g.fullscreen || passed_over >= SETTLED => return Ok(true),
                        Some(_) => passed_over += 1,
                        None => passed_over = 0,
                    },
                }
            }
            if Instant::now() >= deadline {
                break;
            }
            tokio::time::sleep(poll).await;
        }
        Ok(false)
    }

    pub async fn focus_session(&self) -> Result<()> {
        let Some(c) = self.current().await else { return Err(Error::NotFound("no session running".into())) };
        if c.gamescope_pid != 0 {
            let n = self.nest_or()?;
            n.show(c.launcher_pid, true, Some(&c.unit))?;
            self.unminimize_game(n);
            return Ok(());
        }
        let w = self.session_window().await?.ok_or_else(|| Error::NotFound("the game has no window yet".into()))?;
        match crate::desktop::activate_window(self.desktop().await, &w.id).await {
            Ok(true) => Ok(()),
            Ok(false) => Err(Error::NotFound("the game's window is gone".into())),
            Err(e) => Err(Error::Unavailable(e)),
        }
    }

    pub async fn focus_pid(&self, pid: u32) -> Result<()> {
        if pid == std::process::id() {
            if let Some(n) = self.nest() {
                let unit = self.current().await.map(|c| c.unit);
                return n.show(self.launcher_pid(), false, unit.as_deref());
            }
        }
        self.activate_largest(&[i64::from(pid)]).await
    }

    async fn activate_largest(&self, pids: &[i64]) -> Result<()> {
        let profile = self.desktop().await;
        let windows = crate::desktop::list_windows(profile).await.map_err(Error::Unavailable)?;
        let w = match profile {
            crate::desktop::Profile::Cosmic => self.cosmic_window(&windows, pids),
            _ => windows.iter().filter(|w| pids.contains(&w.pid) && !w.hidden).max_by_key(|w| w.width * w.height).cloned(),
        };
        let w = w.ok_or_else(|| {
            let pids: Vec<String> = pids.iter().map(i64::to_string).collect();
            Error::NotFound(format!("no window of pid {}", pids.join(" or ")))
        })?;
        crate::desktop::activate_window(profile, &w.id).await.map_err(Error::Unavailable)?;
        Ok(())
    }

    /// The window `pids` name where the desktop gives none: this launcher's, else Universe Desktop's when it launched the game.
    fn cosmic_window(&self, windows: &[crate::desktop::Toplevel], pids: &[i64]) -> Option<crate::desktop::Toplevel> {
        let before = windows_before_launch().unwrap_or_default();
        if pids.contains(&i64::from(std::process::id())) {
            return crate::desktop::launcher_window(windows, &before, self.nest().is_some_and(|n| !n.steam));
        }
        let app = crate::session::read_marker().is_some_and(|m| m.current.app_pid != 0 && pids.contains(&i64::from(m.current.app_pid)));
        let desktop = windows.iter().find(|w| app && w.wm_class.as_deref() == Some(crate::desktop::DESKTOP_APP));
        desktop.cloned().or_else(|| app.then(|| crate::desktop::launcher_window(windows, &before, false)).flatten())
    }

    /// The focused window is the launcher's by its app id, the game's by not having been there before its launch.
    async fn cosmic_focus(&self) -> Result<crate::desktop::HostFocus> {
        let windows = crate::desktop::list_windows(crate::desktop::Profile::Cosmic).await.map_err(Error::Unavailable)?;
        let Some(focused) = windows.iter().find(|w| w.focused) else { return Ok(crate::desktop::HostFocus::default()) };
        let before = windows_before_launch();
        let listed = before.is_some();
        let before = before.unwrap_or_default();
        let current = self.current().await;
        let nested = current.as_ref().is_some_and(|c| c.gamescope_pid != 0) || self.nest().is_some_and(|n| !n.steam);
        let launcher = crate::desktop::launcher_window(&windows, &before, nested).is_some_and(|w| w.id == focused.id);
        let session = match current {
            None => false,
            Some(c) if c.gamescope_pid != 0 => launcher,
            Some(_) => {
                listed
                    && !before.contains(&focused.id)
                    && ![crate::desktop::LAUNCHER_APP, crate::desktop::DESKTOP_APP].contains(&focused.wm_class.as_deref().unwrap_or_default())
            }
        };
        Ok(crate::desktop::HostFocus { launcher, session })
    }

    /// This process and, unless it is Steam's, the gamescope it runs in: the toplevel the desktop shows for the launcher.
    fn launcher_pids(&self) -> Vec<i64> {
        let own = i64::from(std::process::id());
        match self.nest().filter(|n| !n.steam) {
            Some(n) => vec![own, i64::from(n.pid)],
            None => vec![own],
        }
    }

    /// Whether the desktop puts its own volume bar over any window: a bar of the launcher's would be a second one.
    pub async fn desktop_draws_volume(&self) -> bool {
        self.desktop().await == crate::desktop::Profile::Cosmic
    }

    /// Whether the desktop has the launcher's window focused, or its running game's; `Unavailable` where the profile cannot tell.
    /// On a screen of its own and under Steam's Game Mode there is nothing else to focus: the launcher always is.
    pub async fn host_focus(&self) -> Result<crate::desktop::HostFocus> {
        if self.under_steam() || crate::nest::own() == Some(crate::nest::Own::Drm) {
            return Ok(crate::desktop::HostFocus { launcher: true, session: false });
        }
        let profile = self.desktop().await;
        if profile == crate::desktop::Profile::Cosmic {
            return self.cosmic_focus().await;
        }
        let pid = crate::desktop::focused_pid(profile).await.map_err(Error::Unavailable)?;
        let launcher = self.launcher_pids();
        let current = if pid > 0 && !launcher.contains(&pid) { self.current().await } else { None };
        let gamescope = current.as_ref().map_or(0, |c| i64::from(c.gamescope_pid));
        let cgroup = match &current {
            Some(c) if gamescope == 0 => self.host.units.cgroup(&c.unit).await,
            _ => None,
        };
        Ok(crate::desktop::HostFocus::of(pid, &launcher, |p| {
            (gamescope != 0 && p == gamescope) || cgroup.as_deref().is_some_and(|cg| crate::desktop::pid_in_cgroup(p, cg))
        }))
    }

    /// Raises the launcher's window on the desktop (gamescope's when it runs nested): HOME pressed while another app has the focus.
    pub async fn summon(&self) -> Result<()> {
        self.activate_largest(&self.launcher_pids()).await
    }

    /// Raises the window of the app that launched the running game (Universe Desktop's): Home in the overlay over its gamescope.
    pub async fn summon_app(&self) -> Result<()> {
        let pid = self.current().await.map_or(0, |c| c.app_pid);
        if pid == 0 {
            return Err(Error::NotFound("no app launched a running game".into()));
        }
        self.activate_largest(&[i64::from(pid)]).await
    }

    pub fn nest_game_shown(&self) -> Result<bool> {
        let unit = crate::session::read_marker().map(|m| m.current.unit);
        self.nest_or()?.game_shown(self.launcher_pid(), unit.as_deref())
    }

    /// The launcher the running game was started from, as the marker says; this process before a launch.
    fn launcher_pid(&self) -> u32 {
        crate::session::read_marker().map(|m| m.current.launcher_pid).filter(|p| *p != 0).unwrap_or_else(std::process::id)
    }

    pub fn nest_overlay(&self, window: u32, input: bool, opacity: u32) -> Result<()> {
        let n = self.nest_or()?;
        n.set_card(window, "STEAM_OVERLAY", 1)?;
        n.set_card(window, "STEAM_INPUT_FOCUS", u32::from(input))?;
        n.set_card(window, "_NET_WM_WINDOW_OPACITY", opacity)?;
        if !input {
            self.unminimize_game(n);
        }
        Ok(())
    }

    fn unminimize_game(&self, n: &crate::nest::Nest) {
        let Some(marker) = crate::session::read_marker() else { return };
        if let Err(e) = n.unminimize(self.launcher_pid(), &marker.current.unit) {
            tracing::debug!("nest: unminimize: {e}");
        }
    }

    /// Its own connection: the events it waits on would pile up on the shared one.
    pub(crate) fn keep_game_unminimized(&self) {
        let Some(marker) = crate::session::read_marker() else { return };
        if self.nest().is_none() {
            return;
        }
        let launcher = self.launcher_pid();
        std::thread::spawn(move || {
            if let Err(e) = crate::nest::Nest::open().and_then(|n| n.keep_unminimized(launcher, &marker.current.unit, THAW_SETTLE)) {
                tracing::debug!("nest: unminimize: {e}");
            }
        });
    }

    /// The game as gamescope last painted it, without the overlay: `state/frame.png`, or `None` when nothing was painted in time.
    pub fn nest_frame(&self) -> Result<Option<String>> {
        let started = std::time::Instant::now();
        let shot = self.nest_or()?.frame(&paths::state_home().join("frame.png"), crate::nest::Shot::BasePlane, FRAME_WAIT, || {})?;
        match &shot {
            Some(_) => tracing::debug!("nest: frame in {} ms", started.elapsed().as_millis()),
            None => tracing::warn!("nest: no frame within {} ms", FRAME_WAIT.as_millis()),
        }
        Ok(shot.map(|p| p.to_string_lossy().to_string()))
    }

    async fn mangoapp_draws(&self, c: &crate::session::Current, r: &Resolved) -> bool {
        let gamescope = c.gamescope_pid != 0 || (r.effective.gamescope && crate::runners::on_path(&self.config.read().await.launch.gamescope_bin).is_some());
        gamescope && crate::launcher::mangoapp_installed()
    }

    async fn write_layer_conf(&self, c: &crate::session::Current, r: &Resolved, rt: &Runtime) -> Result<()> {
        let limited = crate::library::Effective { fps_limit: rt.fps_limit.clone(), ..r.effective.clone() };
        let hz = crate::launcher::fps_limit_hz(&limited, crate::desktop::screen_mode(&c.screen).await);
        let mangoapp = self.mangoapp_draws(c, r).await;
        Ok(std::fs::write(
            crate::launcher::layer_conf_path(),
            crate::launcher::layer_conf_text((!mangoapp).then_some(c.id.as_str()), hz, mangoapp || !rt.mangohud),
        )?)
    }

    // Steam's gamescope never held `[launch]`'s filter.
    async fn launch_runtime(&self, c: &Current, r: &Resolved) -> Runtime {
        Runtime::at_launch(&r.effective, c.gamescope_pid != 0 && !self.under_steam(), &self.config.read().await.launch)
    }

    /// The running game's HUD, frame rate limit and filter as HOME left them, its settings untouched.
    pub async fn runtime(&self) -> Result<Runtime> {
        let Some(c) = self.current().await else { return Err(Error::NotFound("no session running".into())) };
        let r = self.get(&c.id).await?;
        Ok(runtime_of(&c, self.launch_runtime(&c, &r).await))
    }

    /// MangoHud rereads its conf on inotify's `IN_MODIFY`, and a frozen game's on the thaw: the write is the reload.
    pub async fn set_fps_limit(&self, value: &str) -> Result<()> {
        self.steam_owns("The frame rate limit")?;
        crate::launcher::parse_fps_limit(value)?;
        let value = match value.trim() {
            "" => "auto",
            v => v,
        };
        let _changing = self.runtime_changes.lock().await;
        let Some(c) = self.current().await else { return Err(Error::NotFound("no session running".into())) };
        let r = self.get(&c.id).await?;
        let rt = change_runtime(&c, self.launch_runtime(&c, &r).await, |rt| rt.fps_limit = value.to_owned())?;
        self.write_layer_conf(&c, &r, &rt).await
    }

    /// The SysV queue outlives mangoapp: told with none running, the next to start obeys.
    pub(crate) fn apply_mangoapp(&self, shown: bool, tell: bool) -> Result<()> {
        std::fs::write(crate::launcher::mangoapp_conf_path(), crate::launcher::mangoapp_conf_text(shown))?;
        if tell {
            if let Err(e) = crate::mangoapp::set_shown(shown) {
                tracing::debug!("mangoapp: {e}");
            }
        }
        Ok(())
    }

    /// `None` flips it; returns the new state.
    pub async fn set_mangohud(&self, on: Option<bool>) -> Result<bool> {
        self.steam_owns("The performance overlay")?;
        let _changing = self.runtime_changes.lock().await;
        let Some(c) = self.current().await else { return Err(Error::NotFound("no session running".into())) };
        // The watcher's library is loaded once: the running game may have been added since.
        self.reload_game(&c.id).await?;
        let r = self.get(&c.id).await?;
        let mangoapp = self.mangoapp_draws(&c, &r).await;
        if !mangoapp && crate::runners::on_path("mangohud").is_none() {
            return Err(Error::Unavailable("MangoHud is not installed: nothing draws the HUD".into()));
        }
        let mut was = false;
        let rt = change_runtime(&c, self.launch_runtime(&c, &r).await, |rt| {
            was = rt.mangohud;
            rt.mangohud = on.unwrap_or(!was);
        })?;
        let on = rt.mangohud;
        if mangoapp {
            self.apply_mangoapp(on, true)?;
        } else {
            self.write_layer_conf(&c, &r, &rt).await?;
            if on != was {
                if let Err(e) = crate::mangoapp::layer_toggle(&c.id) {
                    tracing::debug!("mangohud layer: {e}");
                }
            }
        }
        Ok(on)
    }

    pub async fn nest_filter(&self, filter: &str, sharpness: Option<u32>) -> Result<()> {
        let _changing = self.runtime_changes.lock().await;
        self.nest_or()?.set_filter(filter, sharpness)?;
        if let Some(c) = self.current().await {
            let r = self.get(&c.id).await?;
            let seed = self.launch_runtime(&c, &r).await;
            crate::session::change_filter(&c.session_id, || seed, filter, sharpness)?;
        }
        Ok(())
    }

    pub async fn volume(&self, change: &str, value: u8) -> Result<serde_json::Value> {
        use crate::controller::volume::Change;
        let change = match change {
            "up" => Change::Up,
            "down" => Change::Down,
            "mute" => Change::ToggleMute,
            "set" => Change::Set(value),
            "get" => Change::Get,
            other => return Err(Error::Invalid(format!("volume: up, down, mute, set or get, not '{other}'"))),
        };
        if change != Change::Get {
            self.steam_owns("Volume")?;
        }
        let step = self.config.read().await.controller.volume_step;
        let level = crate::controller::volume::change(change, step, self.desktop().await).await.map_err(Error::Unavailable)?;
        Ok(serde_json::json!({"percent": level.percent, "muted": level.muted, "output": level.output}))
    }

    pub async fn outputs(&self) -> Result<Vec<crate::sound::Output>> {
        blocking(|| crate::sound::outputs().map_err(Error::Unavailable)).await
    }

    /// The new sink's level, as `volume("get")` reads it.
    pub async fn set_output(&self, id: &str) -> Result<serde_json::Value> {
        self.steam_owns("The sound output")?;
        if !self.outputs().await?.iter().any(|o| o.id == id) {
            return Err(Error::Invalid(format!("output: no '{id}' (universe output lists them)")));
        }
        let id = id.to_owned();
        blocking(move || crate::sound::select(&id).map_err(Error::Unavailable)).await?;
        self.volume("get", 0).await
    }

    /// What logind would carry out now: `inhibited` and `challenge` stay listed, the call itself says why or asks for a password.
    pub async fn power_actions(&self) -> Vec<&'static str> {
        let mut ids = Vec::new();
        if self.under_steam() {
            return ids;
        }
        for action in crate::logind::PowerAction::ALL {
            if crate::logind::can(action).await.is_some_and(|answer| answer != "no" && answer != "na") {
                ids.push(action.id());
            }
        }
        ids
    }

    pub async fn power(&self, action: &str) -> Result<()> {
        self.steam_owns("Power")?;
        let Some(action) = crate::logind::PowerAction::parse(action) else {
            return Err(Error::Invalid(format!("power: suspend, reboot or power_off, not '{action}'")));
        };
        crate::logind::request(action).await.map_err(Error::Unavailable)
    }

    pub async fn host_gamescope(&self, screen: &str) -> Option<(String, Vec<String>)> {
        let cfg = self.config.read().await.clone();
        crate::launcher::host_gamescope_for(&cfg, screen).await
    }

    /// A Deck's panel, on the launcher's own gamescope straight on it: gamescope changes the panel's mode on the fly.
    fn refresh_control(&self) -> Option<crate::hardware::Control> {
        let model = crate::deck::model()?;
        if crate::nest::own() != Some(crate::nest::Own::Drm) {
            return None;
        }
        let (min, max) = model.refresh_range();
        let now = self.nest()?.refresh().ok().flatten().unwrap_or(max).clamp(min, max);
        Some(crate::hardware::Control::range("refresh", "Refresh rate", "The panel's refresh: lower saves battery.", now, (min, max, 1), "Hz"))
    }

    /// Outside Steam's Game Mode: the backlight, a Deck panel's refresh, the APU's power limit and GPU clock, SteamOS's fan curve.
    pub async fn system_controls(&self) -> Vec<crate::hardware::Control> {
        if self.under_steam() {
            return vec![];
        }
        let m = &self.host.machine;
        let mut out: Vec<crate::hardware::Control> = [m.brightness(), self.refresh_control(), m.tdp(), m.gpu_clock()].into_iter().flatten().collect();
        out.extend(m.fan().await);
        out
    }

    pub(crate) async fn apply_system_one(&self, id: &str, value: &str) -> Result<()> {
        let m = &self.host.machine;
        let number = || value.parse::<u32>().map_err(|_| Error::Invalid(format!("{id}: a number, not '{value}'")));
        match id {
            "brightness" => m.set_brightness(number()?).await,
            "tdp" => m.set_tdp(number()?).await,
            "gpu" => m.set_gpu_clock(value).await,
            "refresh" => {
                let c = self.refresh_control().ok_or_else(|| Error::Unavailable("no refresh rate to set here".into()))?;
                self.nest_or()?.set_refresh(number()?.clamp(c.min, c.max))
            }
            "fan" => match value {
                "on" | "off" => m.set_fan(value == "on").await,
                _ => Err(Error::Invalid(format!("fan: on or off, not '{value}'"))),
            },
            other => Err(Error::Invalid(format!("no system control '{other}'"))),
        }
    }

    /// The machine's control `id` as it reads now, `value` checked against it before anything changes.
    async fn system_control(&self, id: &str, value: &str) -> Result<crate::hardware::Control> {
        self.steam_owns("The system's controls")?;
        if !crate::hardware::CONTROLS.contains(&id) {
            return Err(Error::Invalid(format!("no system control '{id}'")));
        }
        let control = self.system_controls().await.into_iter().find(|c| c.id == id);
        let control = control.ok_or_else(|| Error::Unavailable(format!("this machine has no {id} control")))?;
        control.check(value)?;
        Ok(control)
    }

    async fn put_system_back(&self, was: &crate::hardware::Control) {
        if let Err(e) = self.apply_system_one(was.id, &was.value).await {
            tracing::warn!("system.{} back to {}: {e}", was.id, was.value);
        }
    }

    /// The machine's own value: kept in `[system]` to be put back at the next start, but for the backlight, which the
    /// system keeps; applied now unless the running game holds its own, and what that session's end puts back.
    pub async fn set_system(&self, id: &str, value: &str) -> Result<()> {
        let was = self.system_control(id, value).await?;
        let running = self.current().await;
        let held = match &running {
            Some(c) => self.get(&c.id).await.is_ok_and(|r| r.game.system.get(id).is_some_and(|v| !v.is_empty())),
            None => false,
        };
        if !held {
            self.apply_system_one(id, value).await?;
        }
        if id != "brightness" {
            if let Err(e) = Config::set_key(&paths::config_file(), &format!("system.{id}"), value) {
                if !held {
                    self.put_system_back(&was).await;
                }
                return Err(e);
            }
            self.reload_config().await?;
        }
        if let Some(c) = &running {
            crate::session::system_ends_at(&c.session_id, id, value)?;
        }
        Ok(())
    }

    /// Kept in `game.toml [system]`, put on by its launches and taken off by their ends; applied now when `game` runs.
    pub async fn set_system_for(&self, game: &str, id: &str, value: &str) -> Result<()> {
        let was = self.system_control(id, value).await?;
        let r = self.get(game).await?;
        let running = self.current().await.filter(|c| c.id == game);
        if running.is_some() {
            self.apply_system_one(id, value).await?;
        }
        if let Err(e) = crate::game::set_key(&r.game.toml_path(), &format!("system.{id}"), value) {
            if running.is_some() {
                self.put_system_back(&was).await;
            }
            return Err(e);
        }
        if let Some(c) = &running {
            crate::session::system_before(&c.session_id, id, &was.value)?;
        }
        self.reload_game(game).await
    }

    /// The machine's own value, which `game` then follows: its `[system]` lets the control go, and keeps it on a refusal.
    pub async fn set_system_all(&self, game: &str, id: &str, value: &str) -> Result<()> {
        let r = self.get(game).await?;
        let key = format!("system.{id}");
        crate::game::set_key(&r.game.toml_path(), &key, "")?;
        self.reload_game(game).await?;
        if let Err(e) = self.set_system(id, value).await {
            crate::game::set_key(&r.game.toml_path(), &key, r.game.system.get(id).map_or("", String::as_str))?;
            self.reload_game(game).await?;
            return Err(e);
        }
        Ok(())
    }

    /// `[system]` put back: the power limit and the clocks do not outlive a reboot; a running game's own over it.
    pub async fn apply_system(&self) {
        if self.under_steam() {
            return;
        }
        let saved = self.config.read().await.system.clone();
        let mut values: BTreeMap<String, String> =
            crate::hardware::CONTROLS.iter().filter_map(|id| saved.get(id).map(|v| (id.to_string(), v.to_string()))).collect();
        if let Some(c) = self.current().await {
            values.extend(self.get(&c.id).await.map(|r| r.game.system).unwrap_or_default().into_iter().filter(|(_, v)| !v.is_empty()));
        }
        for (id, value) in values.iter().filter(|(_, v)| !v.is_empty()) {
            if let Err(e) = self.apply_system_one(id, value).await {
                tracing::warn!("system.{id} = {value}: {e}");
            }
        }
    }

    pub fn keyboard_layout(&self) -> crate::keyboard::Layout {
        crate::keyboard::probe()
    }

    pub async fn screenshot(&self) -> Result<String> {
        self.screenshot_with(|| {}).await
    }

    /// `grabbed` runs once, as soon as a hook says it holds the pixels (a hook that never says is taken at its path): the cue need not wait for the file.
    pub async fn screenshot_with(&self, mut grabbed: impl FnMut() + Send) -> Result<String> {
        self.steam_owns("Screenshots")?;
        let cfg = self.config.read().await.clone();
        let (game, env) = match self.current().await {
            Some(c) => {
                let r = self.get(&c.id).await?;
                let mut env = self.hook_env_base(&r);
                env.set("SESSION_ID", c.session_id);
                env.set("SESSION_SCREEN", c.screen);
                (Some(r.game), env)
            }
            // The launcher's own screen: no game, a directory no listing shows.
            None => {
                let mut env = HookEnv::default();
                for (k, v) in passthrough_env() {
                    env.set(&k, v);
                }
                env.set("SESSION_SCREEN", crate::desktop::pick_screen(""));
                env.set("SCREENSHOTS_DIR", paths::state_home().join("screenshots").to_string_lossy().to_string());
                (None, env)
            }
        };
        let shooters = self.modules_with_hook(&cfg, game.as_ref(), "screenshot").await;
        if shooters.is_empty() {
            return Err(Error::Unavailable("no enabled module takes screenshots".into()));
        }
        let (started, mut failures, mut grab) = (std::time::Instant::now(), Vec::new(), None);
        let mut cue = || {
            if grab.is_none() {
                grab = Some(started.elapsed());
                grabbed();
            }
        };
        for m in shooters.into_iter().map(Hooker::Module) {
            let menv = self.module_env(&m, game.as_ref(), &cfg, &env);
            let out = modules::run_lines(&m, "screenshot", &menv, |line| {
                if line.trim() == crate::screenshots::GRABBED {
                    cue();
                }
            })
            .await?;
            let path = out.stdout.lines().map(str::trim).rfind(|l| !l.is_empty() && *l != crate::screenshots::GRABBED).unwrap_or_default().to_string();
            if out.status == 0 && !path.is_empty() {
                cue();
                let grab = grab.unwrap_or_default().as_millis();
                tracing::info!(target: "screenshot", "screenshot by {}: grabbed after {grab} ms, saved after {} ms", m.id(), started.elapsed().as_millis());
                return Ok(path);
            }
            failures.push(format!("{}: {}", m.id(), out.stderr.trim().lines().last().unwrap_or("no path printed")));
        }
        Err(Error::Io(format!("the screenshot failed ({})", failures.join("; "))))
    }

    /// The player's own shots, newest first; an empty `id` lists every visible game's. Read from disk on every call.
    pub async fn screenshots(&self, id: &str) -> Result<Vec<crate::screenshots::Shot>> {
        let games = self.games.read().await;
        let picked: Vec<&Resolved> = if id.is_empty() {
            games.iter().filter(|g| g.game.removed_at.is_empty() && !g.game.hidden).collect()
        } else {
            vec![games.iter().find(|g| g.game.id == id).ok_or_else(|| Error::NotFound(id.into()))?]
        };
        let mut shots: Vec<crate::screenshots::Shot> = picked.iter().flat_map(|r| crate::screenshots::list(r)).collect();
        shots.sort_by(|a, b| b.path.rsplit('/').next().cmp(&a.path.rsplit('/').next()));
        for shot in &mut shots {
            (shot.thumb, shot.thumb_ready) = self.thumbs.thumb(&shot.game, Path::new(&shot.path));
        }
        Ok(shots)
    }

    /// Shots, recordings and written journal entries as one list, newest first; an empty `id` spans every visible game. The thumbnails not made yet are queued, newest first.
    pub async fn media(&self, id: &str) -> Result<Vec<crate::timeline::MediaRow>> {
        let games = self.games.read().await;
        let picked: Vec<&Resolved> = if id.is_empty() {
            games.iter().filter(|g| g.game.removed_at.is_empty() && !g.game.hidden).collect()
        } else {
            vec![games.iter().find(|g| g.game.id == id).ok_or_else(|| Error::NotFound(id.into()))?]
        };
        let mut rows: Vec<crate::timeline::MediaRow> = Vec::new();
        for r in picked {
            let entries = crate::journal::read_all(&r.game.journal_dir()).unwrap_or_default();
            rows.extend(crate::timeline::rows(r, &entries));
        }
        // Sorted before the thumbnails are asked for, so the newest are queued first.
        rows.sort_by(|a, b| b.when.cmp(&a.when));
        for row in &mut rows {
            if row.kind != "recording" && !row.path.is_empty() {
                (row.thumb, row.thumb_ready) = self.thumbs.thumb(&row.game, Path::new(&row.path));
            }
        }
        Ok(rows)
    }

    pub async fn remove_screenshot(&self, id: &str, name: &str) -> Result<()> {
        let r = self.get(id).await?;
        if !crate::screenshots::is_shot_name(name) {
            return Err(Error::Invalid(format!("not a screenshot name: {name}")));
        }
        let path = r.game.screenshots_dir().join(name);
        if !path.is_file() {
            return Err(Error::NotFound(path.to_string_lossy().into()));
        }
        trash(&path)?;
        let journal_dir = r.game.journal_dir();
        for mut entry in crate::journal::read_all(&journal_dir).unwrap_or_default() {
            if entry.images.iter().any(|i| i.rsplit('/').next() == Some(name)) {
                entry.images.retain(|i| i.rsplit('/').next() != Some(name));
                crate::journal::write(&journal_dir, &entry)?;
            }
        }
        Ok(())
    }

    /// Newest first; an empty `id` lists every visible game. The entry state is read from disk on every call, as `journal` is.
    pub async fn sessions(&self, id: &str) -> Result<Vec<crate::sessions::SessionRow>> {
        let games = self.games.read().await;
        let picked: Vec<&Resolved> = if id.is_empty() {
            games.iter().filter(|g| g.game.removed_at.is_empty() && !g.game.hidden).collect()
        } else {
            vec![games.iter().find(|g| g.game.id == id).ok_or_else(|| Error::NotFound(id.into()))?]
        };
        let mut rows = Vec::new();
        for r in picked {
            let entries = crate::journal::read_all(&r.game.journal_dir()).unwrap_or_default();
            rows.extend(r.sessions.iter().rev().map(|s| crate::sessions::SessionRow::new(s, &r.game.title, entries.iter().find(|e| e.session == s.session))));
        }
        rows.sort_by(|a, b| b.session.ended_at.cmp(&a.session.ended_at));
        Ok(rows)
    }

    /// Hidden and removed games count; `game` `""` is the library, else that game alone, listed even unplayed.
    pub async fn stats(&self, period: &str, anchor: &str, game: &str) -> Result<crate::stats::Recap> {
        let anchor = crate::stats::parse_anchor(anchor)?;
        let games = self.games.read().await;
        let picked: Vec<_> = games
            .iter()
            .filter(|g| game.is_empty() || g.game.id == game)
            .map(|g| crate::stats::Played { id: &g.game.id, title: &g.game.title, sessions: &g.sessions })
            .collect();
        if picked.is_empty() && !game.is_empty() {
            return Err(Error::NotFound(game.into()));
        }
        let mut recap = crate::stats::recap(&picked, period, anchor, crate::stats::today())?;
        if let (false, [one], []) = (game.is_empty(), picked.as_slice(), recap.games.as_slice()) {
            let record = crate::stats::record(one.sessions);
            recap.games.push(crate::stats::Ranked { id: one.id.into(), title: one.title.into(), seconds: 0, sessions: 0, days_played: 0, record });
        }
        Ok(recap)
    }

    /// The unit's journal for one session of `id`, oldest first, the launched command line as its first line; `session_id` `""` is the running
    /// session, else the newest played. The last `tail` lines, every line for 0; empty once the journal has let the unit go, and for an import.
    pub async fn session_log(&self, id: &str, session_id: &str, tail: usize) -> Result<Vec<crate::host::JournalLine>> {
        let r = self.get(id).await?;
        let marker = crate::session::read_marker().filter(|m| m.current.id == id && (session_id.is_empty() || m.current.session_id == session_id));
        let (session, unit, command, started_at) = match marker {
            Some(m) => (m.current.session_id.clone(), m.current.unit.clone(), m.command.clone(), m.current.started_at.clone()),
            None => {
                let s = if session_id.is_empty() {
                    r.sessions.iter().filter(|s| s.source == "universe").max_by(|a, b| a.ended_at.cmp(&b.ended_at))
                } else {
                    r.sessions.iter().find(|s| s.session == session_id)
                };
                let s = s.ok_or_else(|| {
                    Error::NotFound(if session_id.is_empty() { format!("{id}: never played") } else { format!("session {session_id} of {id}") })
                })?;
                (s.session.clone(), s.unit.clone(), s.command.clone(), s.started_at.clone())
            }
        };
        if unit.is_empty() {
            return Ok(vec![]);
        }
        let mut lines = self.host.units.journal(&unit, tail).await;
        if !command.is_empty() {
            let head = crate::host::JournalLine { time: started_at, source: "universe".into(), priority: 6, message: format!("launch {session}: {command}") };
            lines.insert(0, head);
        }
        Ok(lines)
    }

    async fn game_of_session(&self, session_id: &str) -> Option<String> {
        if let Some(id) = crate::session::read_marker().filter(|m| m.current.session_id == session_id).map(|m| m.current.id) {
            return Some(id);
        }
        let games = self.games.read().await;
        games
            .iter()
            .find(|g| g.sessions.iter().any(|s| s.session == session_id))
            .map(|g| g.game.id.clone())
            .or_else(|| crate::session::closing_game(session_id))
    }

    pub async fn file_recording(&self, session_id: &str, path: &str, timeline: Option<&crate::recording::Timeline>) -> Result<String> {
        let id = self.game_of_session(session_id).await.ok_or_else(|| Error::NotFound(format!("session {session_id}")))?;
        let r = self.get(&id).await?;
        let cfg = self.config.read().await.clone();
        let dest = crate::recording::file(&r.game, session_id, Path::new(path), &cfg.recordings_root(), timeline)?;
        self.reload_game(&id).await?;
        Ok(dest.to_string_lossy().to_string())
    }

    pub async fn remove_recording(&self, id: &str, session_id: &str) -> Result<()> {
        let r = self.get(id).await?;
        let s = r.sessions.iter().find(|s| s.session == session_id).ok_or_else(|| Error::NotFound(format!("session {session_id}")))?;
        let Some(path) = s.recording.as_deref().filter(|p| !p.is_empty()) else {
            return Err(Error::NotFound(format!("session {session_id} has no recording")));
        };
        let path = Path::new(path);
        if path.is_file() {
            trash(path)?;
        }
        crate::sessions::update(&r.game.sessions_path(), session_id, |s| s.recording = None)?;
        self.reload_game(id).await
    }

    pub async fn add_entry(&self, session_id: &str, mut entry: crate::journal::Entry) -> Result<()> {
        if entry.session.is_empty() {
            entry.session = session_id.into();
        }
        if entry.session != session_id {
            return Err(Error::Invalid("entry.session does not match".into()));
        }
        entry.validate()?;
        let id = if entry.game.is_empty() { self.game_of_session(session_id).await } else { Some(entry.game.clone()) }
            .ok_or_else(|| Error::NotFound(format!("session {session_id}")))?;
        let r = self.get(&id).await?;
        entry.game = id.clone();
        let journal_dir = r.game.journal_dir();
        crate::journal::fill_timing(std::slice::from_mut(&mut entry), &crate::journal::sessions_by_id(&r.sessions));
        crate::journal::write(&journal_dir, &entry)?;
        self.reload_game(&id).await
    }

    /// Read from disk on every call, a pending entry's timeout judged now; the images come back absolute.
    pub async fn journal(&self, id: &str) -> Result<Vec<crate::journal::Entry>> {
        let r = self.get(id).await?;
        let journal_dir = r.game.journal_dir();
        let mut entries = crate::journal::load(&journal_dir);
        for img in entries.iter_mut().flat_map(|e| e.images.iter_mut()) {
            *img = crate::journal::image_path(&journal_dir, &r.game.screenshots_dir(), img).to_string_lossy().into_owned();
        }
        Ok(entries)
    }

    pub async fn remove_journal_entry(&self, id: &str, session_id: &str) -> Result<()> {
        let r = self.get(id).await?;
        let journal_dir = r.game.journal_dir();
        let entries = crate::journal::read_all(&journal_dir)?;
        let entry = entries.iter().find(|e| e.session == session_id).ok_or_else(|| Error::NotFound(format!("journal entry {session_id}")))?;
        if entry.state == "pending" {
            // The hook's `finally` does not run under SIGTERM: the pending file is ours to drop.
            let _ = self.host.units.stop_unit(&format!("universe-journal-post-process-{session_id}")).await;
        }
        for state in ["pending", "deferred", "failed"] {
            let p = journal_dir.join(format!("{session_id}.{state}.json"));
            if p.is_file() {
                std::fs::remove_file(&p)?;
            }
        }
        let written = journal_dir.join(format!("{session_id}.json"));
        if written.is_file() {
            trash(&written)?;
        }
        // The frames go with the entry; the player's own shots are theirs, not the entry's.
        let shots_dir = r.game.screenshots_dir();
        for rel in &entry.images {
            if rel.starts_with('/') || rel.split('/').any(|seg| seg == "..") {
                continue;
            }
            let p = crate::journal::image_path(&journal_dir, &shots_dir, rel);
            if !p.starts_with(&shots_dir) && p.is_file() {
                trash(&p)?;
            }
        }
        self.reload_game(id).await?;
        Ok(())
    }

    /// Writes one session's entry now: a retry of a deferred or failed one, a first entry for a session that never had one, `rewrite` over a written one.
    pub async fn journal_write(&self, id: &str, session_id: &str, rewrite: bool) -> Result<String> {
        self.start_journal(id, session_id, rewrite, true).await
    }

    /// `asked`: a player's own ask, refused when the module would find nothing to write from; a retry the module owes runs anyway, to clear its state.
    async fn start_journal(&self, id: &str, session_id: &str, rewrite: bool, asked: bool) -> Result<String> {
        let r = self.get(id).await?;
        if crate::sessions::parse_session_id(session_id).is_none() {
            return Err(Error::Invalid(format!("session {session_id} is not a timestamp: there is nothing to write from")));
        }
        let Some(session) = r.sessions.iter().find(|s| s.session == session_id) else {
            return Err(Error::NotFound(format!("session {session_id} of {id}")));
        };
        if r.game.journal_dir().join(format!("{session_id}.json")).is_file() && !rewrite {
            return Err(Error::Invalid(format!("{session_id} already has an entry; ask for a rewrite to replace it")));
        }
        if asked && session.recording.as_deref().unwrap_or_default().is_empty() && !crate::screenshots::any_during(&r, session) {
            return Err(Error::Invalid("this session has no recording and no screenshot to write from".into()));
        }
        let unit = format!("universe-{JOURNAL_MODULE}-post-process-{session_id}");
        if self.host.units.is_active(&unit).await {
            return Err(Error::Busy(format!("the journal is already writing {session_id}")));
        }
        let cfg = self.config.read().await.clone();
        let m = self
            .modules
            .read()
            .await
            .iter()
            .find(|m| m.id() == JOURNAL_MODULE && m.hook("post-process").is_some())
            .cloned()
            .ok_or_else(|| Error::NotFound(format!("module {JOURNAL_MODULE}")))?;
        if !m.enabled {
            return Err(Error::Unavailable(format!("{JOURNAL_MODULE} is not enabled")));
        }
        if !m.available {
            return Err(Error::Unavailable(format!("{JOURNAL_MODULE}: {}", m.unavailable())));
        }
        if m.needs_setup() {
            return Err(Error::Unavailable(format!("{JOURNAL_MODULE}: {} not set", m.unset.join(", "))));
        }
        let mut env = self.post_process_env(&r, session_id);
        // Asked for by hand: the game's own "write an entry after each session" switch does not hold this one back.
        let mut settings = m.merged_settings(&cfg, Some(&r.game));
        settings.insert("enabled".into(), serde_json::Value::Bool(true));
        env.set("MODULE_SETTINGS_JSON", serde_json::Value::Object(settings).to_string());
        if rewrite {
            env.set("JOURNAL_REWRITE", "1");
        }
        let started = modules::run_async(&self.host.units, &Hooker::Module(m), "post-process", &env, session_id, None).await?;
        Ok(started.unwrap_or_default())
    }

    /// The sessions whose entry is owed another run: deferred past their instant, and pending ones whose unit is gone.
    pub async fn due_journals(&self) -> Vec<(String, String)> {
        self.due_journals_of(None).await
    }

    async fn due_journals_of(&self, only: Option<&str>) -> Vec<(String, String)> {
        let now = chrono::Local::now();
        let games = self.games.read().await;
        let mut due = Vec::new();
        for r in games.iter().filter(|r| r.game.removed_at.is_empty() && only.is_none_or(|id| r.game.id == id)) {
            let dir = r.game.journal_dir();
            for (session, until) in crate::journal::deferrals(&dir) {
                if until <= now {
                    due.push((r.game.id.clone(), session));
                }
            }
            for session in crate::journal::unfinished(&dir) {
                let unit = format!("universe-{JOURNAL_MODULE}-post-process-{session}");
                if !self.host.units.is_active(&unit).await {
                    due.push((r.game.id.clone(), session));
                }
            }
        }
        due.sort();
        due.dedup();
        due
    }

    /// Starts the oldest owed entry, one at a time, and says what is left: `{started, due, next}`. A running game holds the sweep back.
    pub async fn sweep_journals(&self) -> serde_json::Value {
        self.sweep_journals_of(None).await
    }

    /// The same sweep, over one game's sessions.
    pub async fn retry_journals(&self, id: &str) -> serde_json::Value {
        self.sweep_journals_of(Some(id)).await
    }

    async fn sweep_journals_of(&self, only: Option<&str>) -> serde_json::Value {
        let mut due = self.due_journals_of(only).await;
        let count = due.len();
        if self.current().await.is_some() {
            return serde_json::json!({"started": null, "due": count, "next": self.waiting_at(None).await, "held": "a game is running"});
        }
        if due.is_empty() {
            return serde_json::json!({"started": null, "due": 0, "next": self.waiting_at(None).await});
        }
        let (id, session) = due.remove(0);
        match self.start_journal(&id, &session, false, false).await {
            // The session just started is owed nothing more: the instant reported is the next one after it.
            Ok(_) => {
                let next = self.waiting_at(Some(&session)).await;
                serde_json::json!({"started": {"game": id, "session": session}, "due": count - 1, "next": next})
            }
            Err(e) => {
                tracing::warn!("journal retry {id} {session}: {e}");
                serde_json::json!({"started": null, "due": count, "next": self.waiting_at(None).await, "error": e.to_string()})
            }
        }
    }

    /// The nearest instant a deferred entry is due, across the library.
    pub async fn next_journal_retry(&self) -> Option<chrono::DateTime<chrono::Local>> {
        let games = self.games.read().await;
        games.iter().filter(|r| r.game.removed_at.is_empty()).flat_map(|r| crate::journal::deferrals(&r.game.journal_dir())).map(|(_, until)| until).min()
    }

    /// That instant as the frontends read it, with one session left out: the one a sweep has just handed to the module.
    async fn waiting_at(&self, skip: Option<&str>) -> String {
        let games = self.games.read().await;
        games
            .iter()
            .filter(|r| r.game.removed_at.is_empty())
            .flat_map(|r| crate::journal::deferrals(&r.game.journal_dir()))
            .filter(|(session, _)| Some(session.as_str()) != skip)
            .map(|(_, until)| until)
            .min()
            .map(|t| t.to_rfc3339())
            .unwrap_or_default()
    }

    /// A pending file whose unit is gone (a reboot) is owed a run, not listed as being written.
    pub async fn pending_journals(&self) -> Vec<serde_json::Value> {
        let games = self.games.read().await;
        let mut out = Vec::new();
        for r in games.iter() {
            for e in crate::journal::pending(&r.game.journal_dir()) {
                if !self.host.units.is_active(&format!("universe-{JOURNAL_MODULE}-post-process-{}", e.session)).await {
                    continue;
                }
                out.push(serde_json::json!({"game": r.game.id, "title": r.game.title, "session": e.session, "started_at": e.started_at}));
            }
        }
        out
    }

    pub async fn modules(&self) -> Vec<serde_json::Value> {
        self.modules.read().await.iter().map(|m| m.to_json()).collect()
    }

    pub async fn reload_modules(&self) {
        let cfg = self.config.read().await.clone();
        *self.modules.write().await = modules::discover(&cfg);
        *self.sources.write().await = sources::discover(&cfg);
    }

    async fn module_or_hint(&self, id: &str) -> Result<Module> {
        if let Some(m) = self.modules.read().await.iter().find(|m| m.id() == id) {
            return Ok(m.clone());
        }
        if self.sources.read().await.iter().any(|s| s.id() == id) {
            return Err(Error::Invalid(format!("{id} is a source, not a module: universe source … {id}")));
        }
        Err(Error::NotFound(format!("module {id}")))
    }

    async fn source_or_hint(&self, id: &str) -> Result<Source> {
        if let Some(s) = self.sources.read().await.iter().find(|s| s.id() == id) {
            return Ok(s.clone());
        }
        if self.modules.read().await.iter().any(|m| m.id() == id) {
            return Err(Error::Invalid(format!("{id} is a module, not a source: universe module … {id}")));
        }
        Err(Error::NotFound(format!("source {id}")))
    }

    /// An empty list is written as `[]`: an absent key would fall back to the defaults, which enable it again.
    fn enabled_list(mut list: Vec<String>, id: &str, enabled: bool) -> String {
        list.retain(|m| m != id);
        if enabled {
            list.push(id.into());
        }
        if list.is_empty() {
            "[]".into()
        } else {
            list.join(",")
        }
    }

    pub async fn enable_module(&self, id: &str, enabled: bool) -> Result<()> {
        let found = self.module_or_hint(id).await?;
        if enabled {
            let why = crate::extensions::withdrawn_why("module", &found.dir);
            if !why.is_empty() {
                return Err(Error::Invalid(format!("{id} was {why}: it stays off")));
            }
        }
        let list = self.config.read().await.modules.enabled.clone();
        Config::set_key(&paths::config_file(), "modules.enabled", &Self::enabled_list(list, id, enabled))?;
        self.reload_config().await
    }

    pub async fn enable_source(&self, id: &str, enabled: bool) -> Result<()> {
        let found = self.source_or_hint(id).await?;
        if enabled {
            let why = crate::extensions::withdrawn_why("source", &found.dir);
            if !why.is_empty() {
                return Err(Error::Invalid(format!("{id} was {why}: it stays off")));
            }
        }
        let list = self.config.read().await.sources.enabled.clone();
        Config::set_key(&paths::config_file(), "sources.enabled", &Self::enabled_list(list, id, enabled))?;
        self.reload_config().await
    }

    pub async fn reload_config(&self) -> Result<()> {
        self.reload_settings().await?;
        self.reload_all().await;
        Ok(())
    }

    /// config.toml and the module list only, not the library: what the controller watcher needs, without a rescan stalling it.
    pub async fn reload_settings(&self) -> Result<()> {
        let cfg = Config::load()?;
        *self.config.write().await = cfg;
        self.reload_modules().await;
        Ok(())
    }

    pub async fn module_settings(&self, module: &str, game_id: &str) -> Result<serde_json::Value> {
        let cfg = self.config.read().await.clone();
        let m = self.module_or_hint(module).await?;
        let game = if game_id.is_empty() { None } else { Some(self.get(game_id).await?.game) };
        Ok(serde_json::Value::Object(m.merged_settings(&cfg, game.as_ref())))
    }

    pub async fn module_setting_choices(&self, module: &str, key: &str) -> Result<Vec<String>> {
        let cfg = self.config.read().await.clone();
        let m = self.module_or_hint(module).await?;
        let settings = m.merged_settings(&cfg, None);
        modules::setting_choices(&m, &settings, key).await
    }

    pub async fn set_module_setting(&self, module: &str, game_id: &str, key: &str, value: &str) -> Result<()> {
        let m = self.module_or_hint(module).await?;
        if !value.is_empty() {
            m.validate_setting(key, value, !game_id.is_empty())?;
        }
        if game_id.is_empty() {
            Config::set_key(&paths::config_file(), &format!("modules.{module}.{key}"), value)?;
            self.reload_config().await
        } else {
            let r = self.get(game_id).await?;
            crate::game::set_key(&r.game.toml_path(), &format!("modules.{module}.{key}"), value)?;
            self.reload_game(game_id).await
        }
    }

    /// `game_id=""` is global only.
    pub async fn source_settings(&self, source: &str, game_id: &str) -> Result<serde_json::Value> {
        let cfg = self.config.read().await.clone();
        let game = if game_id.is_empty() { None } else { Some(self.get(game_id).await?.game) };
        Ok(serde_json::Value::Object(self.source_or_hint(source).await?.merged_settings(&cfg, game.as_ref())))
    }

    pub async fn source_setting_choices(&self, source: &str, key: &str) -> Result<Vec<String>> {
        let cfg = self.config.read().await.clone();
        let m = self.source_or_hint(source).await?;
        let settings = m.merged_settings(&cfg, None);
        sources::setting_choices(&m, &settings, key).await
    }

    /// `game_id=""` writes `config.toml [sources.<id>]`, otherwise a game-scope key into `game.toml [sources.<id>]`.
    pub async fn set_source_setting(&self, source: &str, game_id: &str, key: &str, value: &str) -> Result<()> {
        let m = self.source_or_hint(source).await?;
        if !value.is_empty() {
            m.validate_setting(key, value, !game_id.is_empty())?;
        }
        if game_id.is_empty() {
            Config::set_key(&paths::config_file(), &format!("sources.{source}.{key}"), value)?;
            self.reload_config().await
        } else {
            let r = self.get(game_id).await?;
            crate::game::set_key(&r.game.toml_path(), &format!("sources.{source}.{key}"), value)?;
            self.reload_game(game_id).await
        }
    }

    /// Whether a config key (`keys.sgdb`, `modules.<id>.<key>`, `sources.<id>.<key>`) holds a secret.
    pub async fn is_secret(&self, key: &str) -> bool {
        let named = |settings: &[modules::Setting], key: &str| settings.iter().any(|s| s.key == key && s.kind == "secret");
        match key.splitn(3, '.').collect::<Vec<_>>()[..] {
            ["keys", "sgdb"] => true,
            ["modules", id, key] => self.modules.read().await.iter().any(|m| m.id() == id && named(&m.manifest.settings, key)),
            ["sources", id, key] => self.sources.read().await.iter().any(|m| m.id() == id && named(&m.manifest.settings, key)),
            _ => false,
        }
    }

    pub async fn settings(&self) -> serde_json::Value {
        self.config.read().await.to_json()
    }

    /// `{screen, width, height, refresh}`, zeros when no screen can be read.
    pub async fn screen_mode(&self, screen: &str) -> serde_json::Value {
        let screen = crate::desktop::pick_screen(screen);
        let mode = crate::desktop::screen_mode(&screen).await.unwrap_or_default();
        serde_json::json!({ "screen": screen, "width": mode.width, "height": mode.height, "refresh": mode.refresh, "vrr": mode.vrr })
    }

    pub fn launch_keys(&self, scope: &str, screen: Option<crate::gamescope::Mode>) -> Result<Vec<crate::launch_keys::Row>> {
        let mut rows = crate::launch_keys::rows(crate::launch_keys::Scope::parse(scope)?, screen);
        if self.under_steam() {
            rows.retain(|r| !crate::launch_keys::STEAM_OWNS.contains(&r.key));
        }
        Ok(rows)
    }

    pub async fn gpu(&self) -> serde_json::Value {
        blocking(|| Ok(crate::gpu::detected().map(|g| g.to_json()).unwrap_or(serde_json::Value::Null))).await.unwrap_or(serde_json::Value::Null)
    }

    pub async fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        if let Some(unknown) = crate::config::unknown_key(key) {
            let held = Config::file_set().pointer(&format!("/{}", key.replace('.', "/"))).is_some();
            if !(value.is_empty() && held) {
                return Err(Error::Invalid(unknown));
            }
        }
        if key == "controller.volume_step" {
            crate::controller::volume_step_value(value)?;
        }
        if key.starts_with("controller.ask.") {
            crate::controller::ask_value(key, value)?;
        }
        if key.starts_with("controller.layout.") {
            crate::controller::layout_value(key, value)?;
        }
        if key == "saves.keep" && !value.is_empty() {
            crate::config::SavesConfig::validate_keep(value)?;
        }
        if let Some(field) = key.strip_prefix("launch.") {
            crate::launch_keys::validate(crate::launch_keys::Scope::Global, field, value)?;
        }
        Config::set_key(&paths::config_file(), key, value)?;
        if key.starts_with("controller.") {
            return self.reload_settings().await;
        }
        self.reload_config().await
    }

    pub async fn controller_state(&self) -> serde_json::Value {
        crate::controller::state_json(&self.config.read().await.controller)
    }

    /// The pads readable right now, as `watch` would announce them; for a frontend whose watcher waits on the lock.
    pub async fn controller_pads(&self) -> Vec<serde_json::Value> {
        let cfg = self.config.read().await.controller.clone();
        crate::controller::watch::enumerate_json(&cfg)
    }

    /// The pad `id` (every pad for `all` or empty) dropped and brought back, then the running game's `reconnect` hooks:
    /// `[{id, name, bus, outcome}]`, `outcome` `back`, `asleep` (it switched itself off: its PS or HOME button wakes it),
    /// `cable` (a cable's pad is not re-plugged in software: pull it out and back) or `failed`.
    pub async fn controller_reconnect(&self, id: &str) -> Result<Vec<serde_json::Value>> {
        let all = id.is_empty() || id == "all";
        let pads: Vec<serde_json::Value> = self.controller_pads().await.into_iter().filter(|p| all || p["id"] == id).collect();
        if pads.is_empty() && !all {
            return Err(Error::NotFound(format!("no controller {id}")));
        }
        let wireless = pads.iter().any(|p| p["address"].as_str().is_some_and(|a| !a.is_empty()));
        let conn = if wireless { crate::bluetooth::system().await.inspect_err(|e| tracing::warn!("reconnect: {e}")).ok() } else { None };
        let mut out = Vec::new();
        for p in pads {
            let outcome = match (p["address"].as_str().unwrap_or(""), &conn) {
                ("", _) => "cable",
                (address, Some(conn)) => match crate::bluetooth::reconnect(conn, address).await {
                    Ok(crate::bluetooth::Reconnected::Back) => "back",
                    Ok(crate::bluetooth::Reconnected::Asleep) => "asleep",
                    Err(e) => {
                        tracing::warn!("reconnect {address}: {e}");
                        "failed"
                    }
                },
                (_, None) => "failed",
            };
            out.push(serde_json::json!({"id": p["id"], "name": p["name"], "bus": p["bus"], "outcome": outcome}));
        }
        match self.reconnect_hooks().await {
            Ok(()) | Err(Error::NotFound(_)) => {}
            Err(e) => tracing::warn!("reconnect hooks: {e}"),
        }
        Ok(out)
    }

    /// Each pad shown, as tests/pads records it (`controller::watch::record_json`), with what every available module's `pads` hook
    /// says of it: a line `{device, vendor, product, <view>: …}` lands on the pad of that sysfs device, else of those ids.
    pub async fn controller_record(&self, id: &str) -> Result<Vec<serde_json::Value>> {
        let mut pads = crate::controller::watch::record_json(id);
        if pads.is_empty() {
            return Err(Error::NotFound(if id.is_empty() { "no controller connected".into() } else { format!("no controller {id}") }));
        }
        let cfg = self.config.read().await.clone();
        let modules = self.modules.read().await.clone();
        let today = format!("captured on {}", chrono::Local::now().format("%Y-%m-%d"));
        for m in modules.into_iter().filter(|m| m.available && m.hook("pads").is_some()) {
            let mut env = crate::modules::HookEnv::default();
            for (k, v) in passthrough_env() {
                env.set(&k, v);
            }
            env.set("MODULE_SETTINGS_JSON", serde_json::Value::Object(m.merged_settings(&cfg, None)).to_string());
            let id = m.id().to_string();
            let out = match crate::modules::run_blocking(&Hooker::Module(m), "pads", &env).await {
                Ok(out) => out,
                Err(e) => {
                    tracing::warn!("{id} pads: {e}");
                    continue;
                }
            };
            for line in out.stdout.lines().filter_map(|l| serde_json::from_str::<serde_json::Map<String, serde_json::Value>>(l).ok()) {
                let ids = |p: &serde_json::Value| {
                    ["vendor", "product"]
                        .iter()
                        .all(|k| line.get(*k).and_then(|v| v.as_u64()) == p["evdev"][*k].as_str().and_then(|h| u64::from_str_radix(h, 16).ok()))
                };
                let device = line.get("device").and_then(|d| d.as_str()).filter(|d| !d.is_empty());
                let Some(pad) = pads.iter().position(|p| device.is_some() && p["device"].as_str() == device).or_else(|| pads.iter().position(ids)) else {
                    continue;
                };
                for (key, view) in line.into_iter().filter(|(k, _)| !matches!(k.as_str(), "device" | "vendor" | "product")) {
                    pads[pad]["source"][&key] = serde_json::json!(today);
                    pads[pad][key] = view;
                }
            }
        }
        for p in &mut pads {
            if let Some(map) = p.as_object_mut() {
                map.remove("device");
            }
        }
        Ok(pads)
    }

    pub async fn set_controller_macro(&self, m: crate::controller::Macro) -> Result<()> {
        m.validate()?;
        let cfg = self.config.read().await.clone();
        let mut list = cfg.controller.macros();
        crate::controller::upsert_macro(&mut list, m);
        crate::controller::write_macros(&list)?;
        self.reload_settings().await
    }

    /// Removes one macro; an empty trigger removes both of the button's.
    pub async fn remove_controller_macro(&self, family: &str, button: &str, trigger: &str) -> Result<()> {
        let cfg = self.config.read().await.clone();
        let mut list = cfg.controller.macros();
        let before = list.len();
        list.retain(|m| !(m.family == family && m.button == button && (trigger.is_empty() || m.trigger == trigger)));
        if list.len() == before {
            return Err(Error::NotFound(format!("no macro on {family} {button} {trigger}")));
        }
        crate::controller::write_macros(&list)?;
        self.reload_settings().await
    }

    /// `Some([])` leaves the slot unbound, `None` restores the seeds.
    pub async fn set_controller_button(&self, family: &str, slot: &str, codes: Option<Vec<String>>) -> Result<()> {
        let f = crate::controller::family_by_id(family).ok_or_else(|| Error::NotFound(format!("family {family}")))?;
        if !f.slots().any(|s| s.id == slot) {
            return Err(Error::NotFound(format!("{} has no button {slot}", f.name)));
        }
        if let Some(list) = &codes {
            for c in list {
                crate::controller::keys::parse_source(c).ok_or_else(|| Error::Invalid(format!("unknown code {c}")))?;
            }
        }
        crate::controller::write_button(family, slot, codes.as_deref())?;
        self.reload_settings().await
    }

    /// The lightbar of pad `id` (an event node of `controller ls`) set to `light`, or forgotten for `None`; saved under the pad's address so it
    /// is put on again at each connect. Forgetting leaves the lightbar as it is until the pad reconnects.
    pub async fn set_controller_light(&self, id: &str, light: Option<crate::controller::light::Light>) -> Result<()> {
        use crate::controller::{light, watch};
        let sysfs = watch::sysfs_dir();
        let event = std::path::Path::new(id);
        let bar = watch::lightbar_of(&sysfs, event).ok_or_else(|| Error::NotFound(format!("{id} has no light")))?;
        let key =
            light::key_of(&watch::uniq_of(&sysfs, event)).ok_or_else(|| Error::Unavailable(format!("{id} reports no address to keep its light under")))?;
        if let Some(l) = light {
            if !bar.writable() {
                return Err(Error::Unavailable(format!(
                    "{id}: the light is not writable by you: install Universe's udev rule (universe doctor says how), then replug the pad"
                )));
            }
            bar.set(l).map_err(|e| Error::Io(format!("{id} light: {e}")))?;
        }
        Config::set_key(&paths::config_file(), &format!("controller.light.{key}"), &light.map(|l| l.stored()).unwrap_or_default())?;
        self.reload_settings().await
    }

    pub async fn doctor(&self) -> Vec<crate::doctor::Check> {
        let cfg = self.config.read().await.clone();
        let modules = self.modules.read().await.clone();
        let sources = self.sources.read().await.clone();
        let conn = if crate::desktop::detect(&cfg) == crate::desktop::Profile::Gnome { crate::host::session_bus().await } else { None };
        let runners: Vec<String> = self.games.read().await.iter().filter(|g| g.game.removed_at.is_empty()).map(|g| g.effective.runner.clone()).collect();
        crate::doctor::run(&cfg, &modules, &sources, conn.as_ref(), &runners).await
    }

    pub async fn source(&self, id: &str) -> Result<Source> {
        let m = self.source_or_hint(id).await?;
        if !m.available {
            return Err(Error::Unavailable(format!("{id}: {}", m.unavailable())));
        }
        if !m.enabled {
            return Err(Error::Unavailable(format!("{id} is disabled")));
        }
        Ok(m)
    }

    pub async fn sources(&self) -> Vec<serde_json::Value> {
        self.ensure_logins().await;
        let cfg = self.config.read().await.clone();
        let sources = self.sources.read().await;
        let caches = self.source_libraries.lock().await;
        let logins = self.source_logins.lock().await;
        sources
            .iter()
            .map(|m| {
                let s = m.merged_settings(&cfg, None);
                let mut j = m.to_json();
                j["games_dir"] = s.get("games_dir").cloned().unwrap_or(serde_json::Value::Null);
                j["scan_dirs"] = scan_dirs(&s).iter().map(|d| d.to_string_lossy().into_owned()).collect();
                j["library_cached"] = serde_json::json!(caches.get(m.id()).map(|v| v.len()).unwrap_or(0));
                j["library_at"] = serde_json::Value::String(Self::library_at(m));
                j["logged_in"] = serde_json::Value::Bool(logins.contains_key(m.id()));
                j["user"] = serde_json::Value::String(logins.get(m.id()).cloned().unwrap_or_default());
                j
            })
            .collect()
    }

    /// When the library was last fetched from the store: the cache file's mtime, RFC 3339; empty without one.
    fn library_at(m: &Source) -> String {
        std::fs::metadata(m.data_dir().join("library.json"))
            .and_then(|md| md.modified())
            .map(|t| chrono::DateTime::<chrono::Local>::from(t).to_rfc3339_opts(chrono::SecondsFormat::Secs, true))
            .unwrap_or_default()
    }

    async fn run_verb(&self, m: &Source, verb: &str, args: &[String], mut progress: Option<Progress<'_, '_>>) -> Result<Vec<SourceEvent>> {
        for bin in &m.manifest.requires.bins {
            crate::tools::ensure(bin, m.id()).await?;
        }
        let settings = m.merged_settings(&*self.config.read().await, None);
        self.verb_events(m, verb, args, &settings, &[], |done, total, message| {
            if let Some(p) = progress.as_mut() {
                p(done, total, message);
            }
        })
        .await
    }

    /// The game's settings and hook environment, as its hooks get them. Like the hooks, no tool is fetched first: that future holds a
    /// progress callback no thread can take, and this one is sent to another by a frontend.
    pub(crate) async fn run_verb_for(&self, m: &Source, verb: &str, args: &[String], game: &Resolved, extra: &[(String, String)]) -> Result<Vec<SourceEvent>> {
        let settings = m.merged_settings(&*self.config.read().await, Some(&game.game));
        let mut env = self.hook_env_base(game).vars;
        env.extend_from_slice(extra);
        self.verb_events(m, verb, args, &settings, &env, |_, _, _| {}).await
    }

    async fn verb_events(
        &self,
        m: &Source,
        verb: &str,
        args: &[String],
        settings: &serde_json::Map<String, serde_json::Value>,
        env: &[(String, String)],
        mut progress: impl FnMut(u64, u64, &str),
    ) -> Result<Vec<SourceEvent>> {
        let mut events = Vec::new();
        let key = (matches!(verb, "install" | "update") && !args.is_empty()).then(|| format!("{}:{}", m.id(), args[0]));
        let _download = match &key {
            Some(_) => Some(
                download_lock(m.id(), &args[0], false)?
                    .ok_or_else(|| Error::Busy(format!("{}'s download is being deleted: try again when that ends", args[0])))?,
            ),
            None => None,
        };
        let (ask, asked) = tokio::sync::watch::channel(None::<(String, String)>);
        let run = sources::run(
            m,
            settings,
            verb,
            args,
            env,
            |pid| {
                if let Some(k) = &key {
                    self.source_jobs.lock().unwrap().insert(k.clone(), pid);
                }
            },
            |ev| {
                if let SourceEvent::Progress { done, total, message } = &ev {
                    progress(*done, *total, message);
                }
                if let SourceEvent::Window { class, title } = &ev {
                    ask.send_replace(Some((class.clone(), title.clone())));
                }
                events.push(ev);
            },
        );
        let result = tokio::select! {
            result = run => result,
            () = self.present(asked) => unreachable!("present never returns"),
        };
        if let Some(k) = &key {
            self.source_jobs.lock().unwrap().remove(k);
        }
        result?;
        Ok(events)
    }

    /// A source's `window` event: while its verb runs, that window stays the one the launcher's gamescope shows, since a
    /// window of the same program mapped after it would take gamescope's pick back.
    async fn present(&self, mut asked: tokio::sync::watch::Receiver<Option<(String, String)>>) {
        let Some(nest) = self.nest() else { return std::future::pending().await };
        if asked.wait_for(Option::is_some).await.is_err() {
            return std::future::pending().await;
        }
        let launcher = self.launcher_pid();
        loop {
            if let Some((class, title)) = asked.borrow().clone() {
                if let Err(e) = nest.present(launcher, &class, &title) {
                    tracing::debug!("nest: present {class}: {e}");
                }
            }
            tokio::time::sleep(PRESENT_POLL).await;
        }
    }

    /// SIGTERMs the source process installing or updating `game_id`; the source stops its downloader and keeps
    /// what it has, so the next `install` resumes. False when nothing was running for it.
    pub fn source_cancel(&self, source: &str, game_id: &str) -> bool {
        let Some(pid) = self.source_jobs.lock().unwrap().get(&format!("{source}:{game_id}")).copied() else { return false };
        rustix::process::Pid::from_raw(pid as i32).is_some_and(|pid| rustix::process::kill_process(pid, rustix::process::Signal::TERM).is_ok())
    }

    pub async fn source_login_url(&self, source: &str) -> Result<String> {
        let m = self.source(source).await?;
        let events = self.run_verb(&m, "login", &[], None).await?;
        events
            .iter()
            .find_map(|e| if let SourceEvent::LoginUrl { url } = e { Some(url.clone()) } else { None })
            .ok_or_else(|| Error::Io("no login_url event".into()))
    }

    pub async fn source_login(&self, source: &str, code: &str) -> Result<String> {
        let m = self.source(source).await?;
        let ev = self.run_verb(&m, "login", &[code.to_string()], None).await?;
        let user = ev.iter().find_map(|e| if let SourceEvent::LoggedIn { user } = e { Some(user.clone()) } else { None }).unwrap_or_default();
        self.source_logins.lock().await.insert(m.id().to_string(), user.clone());
        Ok(user)
    }

    fn game_events(events: &[SourceEvent]) -> Vec<serde_json::Map<String, serde_json::Value>> {
        events.iter().filter_map(|e| if let SourceEvent::Game(g) = e { Some(g.clone()) } else { None }).collect()
    }

    const SIZE_KEYS: [&'static str; 2] = ["download_size", "disk_size"];

    fn save_source_library(m: &Source, games: &[serde_json::Map<String, serde_json::Value>]) {
        let _ = std::fs::create_dir_all(m.data_dir());
        let _ = std::fs::write(m.data_dir().join("library.json"), serde_json::to_string(games).unwrap_or_default());
    }

    /// The store's listing into the cache: on `refresh`, or when there is none yet.
    async fn fetch_source_library(&self, m: &Source, refresh: bool) -> Result<()> {
        let source = m.id();
        if !refresh && self.source_libraries.lock().await.contains_key(source) {
            return Ok(());
        }
        let events = self.run_verb(m, "library", &[], None).await?;
        let mut games = Self::game_events(&events);
        let mut caches = self.source_libraries.lock().await;
        // Sizes come one `info` at a time; a listing without them keeps what was learnt.
        if let Some(old) = caches.get(source) {
            for g in games.iter_mut() {
                let Some(prev) = old.iter().find(|p| p.get("id") == g.get("id")) else { continue };
                for k in Self::SIZE_KEYS {
                    if g.get(k).is_none_or(|v| v.is_null()) {
                        if let Some(v) = prev.get(k).filter(|v| !v.is_null()) {
                            g.insert(k.into(), v.clone());
                        }
                    }
                }
            }
        }
        Self::save_source_library(m, &games);
        caches.insert(source.into(), games);
        Ok(())
    }

    /// Home, Universe's own folders and every folder a source installs into or scans, through symlinks.
    async fn install_roots(&self) -> Vec<PathBuf> {
        let cfg = self.config.read().await.clone();
        let mut roots =
            vec![paths::home(), paths::data_home(), paths::config_home(), paths::state_home(), cfg.games_root(), cfg.prefixes_root(), cfg.recordings_root()];
        for m in self.sources.read().await.iter() {
            let s = m.merged_settings(&cfg, None);
            let games_dir = s.get("games_dir").and_then(|v| v.as_str()).filter(|d| !d.trim().is_empty()).map(|d| paths::expand(d.trim()));
            roots.extend(games_dir.into_iter().chain(scan_dirs(&s)));
        }
        roots.iter().map(|r| real(r)).collect()
    }

    pub async fn source_library(&self, source: &str, refresh: bool) -> Result<Vec<serde_json::Value>> {
        let m = self.source(source).await?;
        self.fetch_source_library(&m, refresh).await?;
        let list = self.source_libraries.lock().await.get(source).cloned().unwrap_or_default();
        // What is on the disk right now: an install's size, a stopped download's folder and bytes.
        let scanned = self.run_verb(&m, "scan", &[], None).await;
        if let Err(e) = &scanned {
            tracing::warn!("{source}: scan failed, listing without disk state: {e}");
        }
        let on_disk: Option<BTreeMap<String, serde_json::Map<String, serde_json::Value>>> = scanned.ok().map(|events| {
            Self::game_events(&events).into_iter().filter_map(|g| g.get("id").and_then(|v| v.as_str()).map(|id| id.to_string()).map(|id| (id, g))).collect()
        });
        let roots = self.install_roots().await;
        let games = self.games.read().await;
        let list: Vec<serde_json::Value> = list
            .into_iter()
            .map(|mut g| {
                let gid = g.get("id").and_then(|v| v.as_str()).unwrap_or("").to_string();
                let found = on_disk
                    .as_ref()
                    .and_then(|m| m.get(&gid))
                    .filter(|d| d.get("installed").and_then(|v| v.as_bool()) == Some(true))
                    .and_then(|d| d.get("dir")?.as_str())
                    .map(paths::expand);
                // An archived game is out of the library: its folder reads as nobody's.
                if let Some(local) = store_twin(&games, source, &gid, found.as_deref(), &roots).filter(|x| x.game.removed_at.is_empty()) {
                    g.insert("installed".into(), serde_json::Value::Bool(local.game.is_installed()));
                    g.insert("game_id".into(), serde_json::Value::String(local.game.id.clone()));
                    g.insert("build".into(), serde_json::Value::String(local.game.source.build_id.clone()));
                } else if let Some(on_disk) = &on_disk {
                    // The cache holds the install state at fetch time; a folder gone since is not installed.
                    let d = on_disk.get(&gid);
                    let installed = d.and_then(|d| d.get("installed")).and_then(|v| v.as_bool()).unwrap_or(false);
                    g.insert("installed".into(), serde_json::Value::Bool(installed));
                    for k in ["dir", "exe", "build"] {
                        g.insert(k.into(), d.filter(|_| installed).and_then(|d| d.get(k)).cloned().unwrap_or(serde_json::Value::Null));
                    }
                }
                // A listing fetched while the download was stopped names its folder too: the scan alone says it is still there.
                if let Some(on_disk) = &on_disk {
                    for k in ["partial_dir", "partial_dirs", "partial_bytes"] {
                        g.insert(k.into(), on_disk.get(&gid).and_then(|d| d.get(k)).cloned().unwrap_or(serde_json::Value::Null));
                    }
                }
                if let Some(d) = on_disk.as_ref().and_then(|m| m.get(&gid)) {
                    let installed = d.get("installed").and_then(|v| v.as_bool()).unwrap_or(false);
                    for k in Self::SIZE_KEYS {
                        if let Some(v) = d.get(k).filter(|v| !v.is_null()) {
                            if installed || g.get(k).is_none_or(|v| v.is_null()) {
                                g.insert(k.into(), v.clone());
                            }
                        }
                    }
                }
                serde_json::Value::Object(g)
            })
            .collect();
        Ok(list)
    }

    pub async fn source_search(&self, source: &str, query: &str) -> Result<Vec<serde_json::Value>> {
        let m = self.source(source).await?;
        let events = self.run_verb(&m, "search", &[query.to_string()], None).await?;
        Ok(Self::game_events(&events).into_iter().map(serde_json::Value::Object).collect())
    }

    /// The source's raw `info` payload; the `download_size` and `disk_size` it reports are added to it and
    /// remembered in the library cache, so the listing carries them from then on.
    pub async fn source_info(&self, source: &str, game_id: &str) -> Result<serde_json::Value> {
        let m = self.source(source).await?;
        let events = self.run_verb(&m, "info", &[game_id.to_string()], None).await?;
        let Some((data, sizes)) = events.iter().find_map(|e| match e {
            SourceEvent::Info { data, download_size, disk_size } => Some((data.clone(), [*download_size, *disk_size])),
            _ => None,
        }) else {
            return Ok(serde_json::Value::Null);
        };
        let sizes: Vec<(&str, u64)> = Self::SIZE_KEYS.iter().zip(sizes).filter_map(|(k, v)| v.map(|v| (*k, v))).collect();
        if sizes.is_empty() {
            return Ok(data);
        }
        let mut data = data;
        if let Some(obj) = data.as_object_mut() {
            for (k, v) in &sizes {
                obj.insert((*k).into(), serde_json::json!(v));
            }
        }
        let mut caches = self.source_libraries.lock().await;
        if let Some(games) = caches.get_mut(source) {
            if let Some(g) = games.iter_mut().find(|g| g.get("id").and_then(|v| v.as_str()) == Some(game_id)) {
                for (k, v) in &sizes {
                    g.insert((*k).into(), serde_json::json!(v));
                }
                // The file's mtime is `library_at`, the store fetch; learning a size must not move it.
                let path = m.data_dir().join("library.json");
                let fetched = std::fs::metadata(&path).and_then(|md| md.modified()).ok();
                Self::save_source_library(&m, games);
                if let Some(t) = fetched {
                    let _ = std::fs::File::options().write(true).open(&path).and_then(|f| f.set_modified(t));
                }
            }
        }
        Ok(data)
    }

    /// Creates the game when owned and installed, updates its source fields otherwise.
    async fn apply_source_game(&self, source: &str, g: &serde_json::Map<String, serde_json::Value>, create: bool, arrival: Arrival) -> Result<Option<String>> {
        let field = |k: &str| g.get(k).and_then(|v| v.as_str()).unwrap_or("").to_string();
        let (sid, title, dir, exe, build) = (field("id"), field("title"), field("dir"), field("exe"), field("build"));
        let owned = g.get("owned").and_then(|v| v.as_bool());
        let installed = g.get("installed").and_then(|v| v.as_bool()).unwrap_or(!dir.is_empty());
        if sid.is_empty() || title.is_empty() {
            return Ok(None);
        }
        let cfg = self.config.read().await.clone();
        let claim = installed && owned == Some(true);
        let arriving = create && claim;
        let found = (installed && !dir.is_empty()).then(|| paths::expand(&dir));
        let roots = if found.is_some() { self.install_roots().await } else { Vec::new() };
        let (existing, taken) = {
            let games = self.games.read().await;
            let slug = crate::slug::slug(&title);
            let ours = |g: &Game| g.source.kind == source || unclaimed(g);
            let existing = store_twin(&games, source, &sid, found.as_deref(), &roots)
                .or_else(|| games.iter().find(|x| x.game.id == slug && x.game.source.id.is_empty() && ours(&x.game)))
                .map(|x| x.game.clone());
            let taken = if existing.is_none() && arriving { games.iter().map(|x| x.game.id.clone()).collect() } else { Vec::new() };
            (existing, taken)
        };
        let was_in = existing.as_ref().is_some_and(|g| g.removed_at.is_empty());
        let mut game = match existing {
            Some(g) if g.source.kind == source || claim => g,
            Some(_) => return Ok(None),
            None => {
                if !arriving {
                    return Ok(None);
                }
                let mut ng = Game::new(&title);
                ng.id = free_id(&ng.id, source, &sid, &taken);
                let (prefix, proton) = (field("prefix"), field("proton"));
                ng.launch.prefix = if Path::new(&prefix).is_absolute() { prefix } else { cfg.prefixes_root().join(&ng.id).to_string_lossy().into() };
                if Path::new(&proton).is_absolute() {
                    ng.launch.proton = proton;
                }
                ng
            }
        };
        let lands = match arrival {
            Arrival::Found => false,
            Arrival::Installed => game.added_at.is_empty() || !game.removed_at.is_empty(),
            Arrival::Added => !was_in,
        };
        if arriving && lands {
            if !game.removed_at.is_empty() {
                match unarchive_recordings(&cfg.recordings_root(), &game.id) {
                    Ok(kept) => kept.iter().for_each(|p| tracing::warn!("recordings: {} stays archived, its name is taken", p.display())),
                    Err(e) => tracing::warn!("recordings of {}: {e}", game.id),
                }
            }
            game.mark_added();
        }
        if !exe.is_empty() && !dir.is_empty() {
            let relative = Path::new(&exe).strip_prefix(&dir).unwrap_or_else(|_| Path::new(&exe));
            if game.launch.exe.is_empty()
                || (!game.is_installed()
                    && !game.source.dir.is_empty()
                    && relative.is_relative()
                    && game.exe_path() == paths::expand(&game.source.dir).join(relative))
            {
                game.launch.exe = Path::new(&dir).join(&exe).to_string_lossy().into();
            }
        }
        if !dir.is_empty() {
            game.source.dir = dir.clone();
        }
        if !build.is_empty() {
            game.source.build_id = build;
        }
        if claim {
            game.source.kind = source.into();
        }
        game.source.id = sid;
        // umu-run's GAMEID and STORE pick the game's protonfixes.
        for (key, value) in [(&mut game.launch.umu_id, field("umu_id")), (&mut game.launch.store, field("store"))] {
            if key.is_empty() {
                *key = value;
            }
        }
        if let Some(spec) = crate::runners::spec(&field("runner")).filter(|_| game.launch.runner.is_empty()) {
            game.launch.runner = spec.id.into();
            game.platform = spec.default_platform().into();
            if matches!(spec.kind, crate::runners::Kind::Linux | crate::runners::Kind::Emulator) {
                game.launch.arch.clear();
            }
        }
        if let Some(y) = g.get("release_year").and_then(|v| v.as_u64()) {
            if game.release_year == 0 {
                game.release_year = y as u32;
            }
        }
        if let Some(d) = g.get("dlcs").and_then(|v| v.as_array()) {
            game.source.dlcs = d.iter().filter_map(|v| v.as_str().map(|s| s.to_string())).collect();
        }
        game.save()?;
        let art: BTreeMap<String, String> =
            g.get("art").and_then(|v| v.as_object()).into_iter().flatten().filter_map(|(slot, url)| Some((slot.clone(), url.as_str()?.to_string()))).collect();
        let steam_appid = g.get("steam_appid").and_then(|v| v.as_u64().or_else(|| v.as_str()?.parse().ok())).unwrap_or(0);
        if let Err(e) = crate::media::note_source_art(&game.media_dir(), &art, steam_appid) {
            tracing::warn!("{}: art from {source} not kept: {e}", game.id);
        }
        self.reload_game(&game.id).await?;
        Ok(Some(game.id))
    }

    pub async fn active_source_ids(&self) -> Vec<String> {
        self.sources.read().await.iter().filter(|m| m.active()).map(|m| m.id().to_string()).collect()
    }

    /// Scans the installed games of one source (all active ones when empty); returns the games that became that source's: one it
    /// already had is updated and not listed again. Their art is the caller's to fetch after, as `import_roms`'s is.
    pub async fn source_scan(&self, source: &str, mut progress: Option<Progress<'_, '_>>) -> Result<Vec<String>> {
        let ids: Vec<String> = if source.is_empty() { self.active_source_ids().await } else { vec![self.source(source).await?.id().to_string()] };
        let mut found: Vec<String> = Vec::new();
        for sid in ids {
            let m = self.source(&sid).await?;
            if let Err(e) = self.fetch_source_library(&m, false).await {
                tracing::warn!("{sid}: library unavailable, scanning without ownership: {e}");
            }
            let events = match self.run_verb(&m, "scan", &[], progress.as_deref_mut()).await {
                Ok(events) => events,
                Err(e) if source.is_empty() => {
                    tracing::warn!("{sid}: scan failed: {e}");
                    continue;
                }
                Err(e) => return Err(e),
            };
            let had: std::collections::HashSet<String> =
                self.games.read().await.iter().filter(|g| g.game.source.kind == sid).map(|g| g.game.id.clone()).collect();
            for g in Self::game_events(&events) {
                if let Ok(Some(id)) = self.apply_source_game(&sid, &g, true, Arrival::Found).await {
                    if !had.contains(&id) && !found.contains(&id) {
                        found.push(id);
                    }
                }
            }
        }
        Ok(found)
    }

    pub async fn source_install(&self, source: &str, game_id: &str, progress: Option<Progress<'_, '_>>) -> Result<String> {
        let m = self.source(source).await?;
        let events = self.run_verb(&m, "install", &[game_id.to_string()], progress).await?;
        let mut id = String::new();
        for mut g in Self::game_events(&events) {
            g.entry("owned".to_string()).or_insert(serde_json::Value::Bool(true));
            g.entry("installed".to_string()).or_insert(serde_json::Value::Bool(true));
            if let Ok(Some(i)) = self.apply_source_game(source, &g, true, Arrival::Installed).await {
                id = i;
            }
        }
        Ok(id)
    }

    /// Brings in the one install of `game_id` the source's `scan` finds, and nothing else: its library id, whose art the caller fetches.
    pub async fn source_adopt(&self, source: &str, game_id: &str, progress: Option<Progress<'_, '_>>) -> Result<String> {
        let m = self.source(source).await?;
        let mut g = self.scanned_install(&m, game_id, progress).await?;
        // Offline, a scan cannot tell what the account owns; the listing the page showed can.
        if !g.get("owned").is_some_and(|v| v.is_boolean()) {
            let listed = self.source_libraries.lock().await.get(source).is_some_and(|list| {
                list.iter().any(|l| l.get("id").and_then(|v| v.as_str()) == Some(game_id) && l.get("owned").and_then(|v| v.as_bool()) == Some(true))
            });
            g.insert("owned".into(), serde_json::Value::Bool(listed));
        }
        let title = g.get("title").and_then(|v| v.as_str()).unwrap_or(game_id).to_string();
        self.apply_source_game(source, &g, true, Arrival::Added).await?.ok_or_else(|| Error::Invalid(format!("{} does not list {title} as yours", m.name())))
    }

    async fn scanned_install(&self, m: &Source, game_id: &str, progress: Option<Progress<'_, '_>>) -> Result<serde_json::Map<String, serde_json::Value>> {
        let events = self.run_verb(m, "scan", &[], progress).await?;
        Self::game_events(&events)
            .into_iter()
            .find(|g| g.get("id").and_then(|v| v.as_str()) == Some(game_id) && g.get("installed").and_then(|v| v.as_bool()) == Some(true))
            .ok_or_else(|| Error::NotFound(format!("{} finds no install of {game_id}", m.id())))
    }

    /// Removes the install of `game_id` the source's `scan` finds when no library game stands for it, through the store when it
    /// uninstalls, else its folder to the trash: the folder. One the library holds goes through `uninstall`. Without an install,
    /// a stopped download of it is discarded the same way.
    pub async fn source_trash(&self, source: &str, game_id: &str) -> Result<String> {
        let m = self.source(source).await?;
        let _download = download_lock(m.id(), game_id, true)?.ok_or_else(|| Error::Busy(format!("{game_id} is downloading: cancel it first")))?;
        let found: Vec<_> = Self::game_events(&self.run_verb(&m, "scan", &[], None).await?)
            .into_iter()
            .filter(|g| g.get("id").and_then(|v| v.as_str()) == Some(game_id))
            .collect();
        let installed = |g: &&serde_json::Map<String, serde_json::Value>| g.get("installed").and_then(|v| v.as_bool()) == Some(true);
        if let Some(g) = found.iter().find(installed) {
            return self.trash_install(&m, game_id, g).await;
        }
        let partial = found.iter().find(|g| g.get("partial_dir").and_then(|v| v.as_str()).is_some_and(|d| !d.is_empty()));
        match partial {
            Some(g) => self.discard_download(&m, game_id, g).await,
            None => Err(Error::NotFound(format!("{} finds no install of {game_id}", m.id()))),
        }
    }

    /// Trashes before the store forgets, so a failure leaves a row to discard again; a store with `uninstall` alone removes its own.
    async fn discard_download(&self, m: &Source, game_id: &str, g: &serde_json::Map<String, serde_json::Value>) -> Result<String> {
        let shown = paths::expand(g.get("partial_dir").and_then(|v| v.as_str()).unwrap_or_default());
        let named: Option<Vec<PathBuf>> = g
            .get("partial_dirs")
            .and_then(|v| v.as_array())
            .map(|dirs| dirs.iter().filter_map(|d| d.as_str()).filter(|d| !d.is_empty()).map(paths::expand).collect());
        let dirs: Vec<PathBuf> = named.unwrap_or_else(|| vec![shown.clone()]).into_iter().filter(|d| d.is_dir()).collect();
        let roots = self.install_roots().await;
        let archived = {
            let games = self.games.read().await;
            let twin = store_twin(&games, m.id(), game_id, None, &roots).filter(|x| !x.game.removed_at.is_empty());
            let except: Vec<&str> = twin.map(|x| x.game.id.as_str()).into_iter().collect();
            if let Some(why) = dirs.iter().find_map(|d| trash_refusal(d, &games, &roots, &except)) {
                return Err(Error::Invalid(why));
            }
            twin.map(|x| x.game.clone())
        };
        let _held = match &archived {
            Some(g) => Some(self.hold_files(&[g]).await?),
            None => None,
        };
        if !m.can("discard") && m.can("uninstall") {
            self.run_verb(m, "uninstall", &[game_id.to_string()], None).await?;
            return Ok(shown.to_string_lossy().into());
        }
        for d in &dirs {
            trash(d)?;
        }
        if m.can("discard") {
            self.run_verb(m, "discard", &[game_id.to_string()], None).await?;
        }
        Ok(shown.to_string_lossy().into())
    }

    async fn trash_install(&self, m: &Source, game_id: &str, g: &serde_json::Map<String, serde_json::Value>) -> Result<String> {
        let source = m.id();
        let dir = g
            .get("dir")
            .and_then(|v| v.as_str())
            .filter(|d| !d.is_empty())
            .map(paths::expand)
            .filter(|d| d.is_dir())
            .ok_or_else(|| Error::NotFound(format!("{source} finds no folder of {game_id}")))?;
        let roots = self.install_roots().await;
        let archived = {
            let games = self.games.read().await;
            let twin = store_twin(&games, source, game_id, Some(&dir), &roots);
            if let Some(x) = twin.filter(|x| x.game.removed_at.is_empty()) {
                return Err(Error::Invalid(format!("{} is {}'s: uninstall it from the library", dir.display(), x.game.id)));
            }
            let except: Vec<&str> = twin.map(|x| x.game.id.as_str()).into_iter().collect();
            if let Some(why) = trash_refusal(&dir, &games, &roots, &except) {
                return Err(Error::Invalid(why));
            }
            twin.map(|x| x.game.clone())
        };
        let _held = match &archived {
            Some(g) => Some(self.hold_files(&[g]).await?),
            None => None,
        };
        // A store that uninstalls forgets the install too; its folder alone in the trash would leave it listed as installed.
        if m.can("uninstall") {
            self.run_verb(m, "uninstall", &[game_id.to_string()], None).await?;
        } else {
            trash(&dir)?;
        }
        Ok(dir.to_string_lossy().into())
    }

    pub async fn source_updates(&self) -> Result<Vec<serde_json::Value>> {
        let mut out = Vec::new();
        let sources: Vec<Source> = self.sources.read().await.iter().filter(|m| m.active()).cloned().collect();
        let listed = futures_util::future::join_all(sources.iter().map(|m| self.run_verb(m, "update", &[], None))).await;
        for (m, listed) in sources.iter().zip(listed) {
            let events = match listed {
                Ok(events) => events,
                Err(e) => {
                    tracing::warn!("{}: no updates listed: {e}", m.id());
                    continue;
                }
            };
            for e in events {
                if let SourceEvent::Update(mut u) = e {
                    if pending(&u) {
                        u.insert("source".into(), serde_json::Value::String(m.id().into()));
                        out.push(serde_json::Value::Object(u));
                    }
                }
            }
        }
        Ok(out)
    }

    /// Each install the source's `scan` finds, by the store's id; `None` when the scan fails.
    async fn installed_dirs(&self, m: &Source) -> Option<BTreeMap<String, PathBuf>> {
        match self.run_verb(m, "scan", &[], None).await {
            Ok(events) => Some(
                Self::game_events(&events)
                    .into_iter()
                    .filter(|g| g.get("installed").and_then(|v| v.as_bool()) == Some(true))
                    .filter_map(|g| Some((g.get("id")?.as_str()?.to_string(), paths::expand(g.get("dir")?.as_str()?))))
                    .collect(),
            ),
            Err(e) => {
                tracing::warn!("{}: scan failed, so no update reaches a busy game it may hold: {e}", m.id());
                None
            }
        }
    }

    /// Every pending title when `game_id` is empty, a busy game's left as it is.
    pub async fn source_update(&self, source: &str, game_id: &str, mut progress: Option<Progress<'_, '_>>) -> Result<StoreUpdate> {
        let m = self.source(source).await?;
        let targets: Vec<String> = if game_id.is_empty() {
            let ev = self.run_verb(&m, "update", &[], progress.as_deref_mut()).await?;
            ev.iter()
                .filter_map(|e| {
                    if let SourceEvent::Update(u) = e {
                        u.get("id").and_then(|v| v.as_str()).filter(|_| pending(u)).map(|s| s.to_string())
                    } else {
                        None
                    }
                })
                .collect()
        } else {
            vec![game_id.to_string()]
        };
        let roots = self.install_roots().await;
        // Scanned once when a game no store claimed may stand for a title; `Some(None)`: that scan failed.
        let mut found: Option<Option<BTreeMap<String, PathBuf>>> = None;
        let imports = self.games.read().await.iter().any(|x| unclaimed(&x.game));
        let mut done = StoreUpdate::default();
        for t in targets {
            if imports && found.is_none() {
                found = Some(self.installed_dirs(&m).await);
            }
            let standing: Vec<Game> = {
                let games = self.games.read().await;
                let dir = found.as_ref().and_then(Option::as_ref).and_then(|f| f.get(&t)).map(PathBuf::as_path);
                let mut twins = store_twins(&games, source, &t, dir, &roots);
                if found.as_ref().is_some_and(Option::is_none) {
                    twins.extend(games.iter().filter(|x| unclaimed(&x.game)));
                }
                twins.into_iter().map(|x| x.game.clone()).collect()
            };
            let _held = match self.hold_files(&standing.iter().collect::<Vec<_>>()).await {
                Err(e) if game_id.is_empty() => {
                    tracing::warn!("{t}: {e}");
                    if matches!(e, Error::Busy(_)) {
                        for g in &standing {
                            if matches!(self.hold_files(&[g]).await, Err(Error::Busy(_))) {
                                done.busy.push(g.id.clone());
                            }
                        }
                    }
                    continue;
                }
                held => held?,
            };
            let events = self.run_verb(&m, "update", std::slice::from_ref(&t), progress.as_deref_mut()).await.map_err(|e| Error::Io(format!("{t}: {e}")))?;
            let mut up = crate::upstream::Upstream::load();
            if up.applied(source, &t) {
                up.save();
            }
            for g in Self::game_events(&events) {
                let _ = self.apply_source_game(source, &g, false, Arrival::Found).await;
            }
            done.updated += 1;
        }
        Ok(done)
    }

    /// Asks Steam, titledb, Sony and the stores again what their answers kept are too old for, then judges every game by
    /// them; `id` limits it to that game's. Never at startup: the library is judged by the answers kept.
    pub async fn check_versions(&self, id: &str) -> Result<()> {
        self.check_versions_with(&crate::upstream::LIVE, id).await
    }

    pub(crate) async fn check_versions_with(&self, net: &crate::upstream::Net, id: &str) -> Result<()> {
        let sources: Vec<Source> = self.sources.read().await.iter().filter(|m| m.active()).cloned().collect();
        let active: Vec<String> = sources.iter().map(|m| m.id().to_string()).collect();
        let wants = {
            let games = self.games.read().await;
            if !id.is_empty() && !games.iter().any(|g| g.game.id == id) {
                return Err(Error::NotFound(id.into()));
            }
            let asked = games.iter().filter(|g| g.game.removed_at.is_empty() && (id.is_empty() || g.game.id == id));
            crate::upstream::wants(asked.map(|g| (&g.game, &g.version)), &active)
        };
        let now = chrono::Utc::now().timestamp();
        let kept = crate::upstream::Upstream::load();
        // One game's check (its page opening) leaves a store that just failed to answer until the next full check.
        let stores: Vec<&Source> = sources
            .iter()
            .filter(|m| wants.stores.contains(m.id()) && kept.store_stale(m.id(), now) && (id.is_empty() || !kept.asked_lately(m.id(), now)))
            .collect();
        let listing = futures_util::future::join_all(stores.iter().map(|m| self.run_verb(m, "update", &[], None)));
        let (listed, mut fresh) = futures_util::future::join(listing, crate::upstream::refresh(net, &kept, &wants, now)).await;
        for (m, listed) in stores.iter().zip(listed) {
            fresh.mark_asked(m.id(), now);
            match listed {
                Ok(events) => fresh.set_store(m.id(), events.into_iter().filter_map(|e| if let SourceEvent::Update(u) = e { Some(u) } else { None }), now),
                Err(e) => tracing::warn!("{}: no updates listed: {e}", m.id()),
            }
        }
        // Read again: a store update may have marked its row while the network answered.
        let mut up = crate::upstream::Upstream::load().with_sources(&active);
        up.absorb(fresh);
        up.save();
        let mut rebased = Vec::new();
        for r in self.games.write().await.iter_mut() {
            r.check = crate::upstream::check(&r.game, &r.version, &up);
            if let Some(seen) = crate::upstream::rebase(&r.game, &r.version, &r.check) {
                rebased.push((r.game.id.clone(), seen, r.version.installed.clone()));
            }
        }
        for (id, seen, installed) in rebased {
            self.set(&id, "version.seen", &seen).await?;
            self.set(&id, "version.seen_installed", &installed).await?;
        }
        Ok(())
    }

    /// Takes `build`, else upstream's newest build asked for anew, as the one installed: after a game is updated by hand.
    /// Returns what `version.seen` now holds.
    pub async fn mark_current(&self, id: &str, build: &str) -> Result<String> {
        self.mark_current_with(&crate::upstream::LIVE, id, build).await
    }

    pub(crate) async fn mark_current_with(&self, net: &crate::upstream::Net, id: &str, build: &str) -> Result<String> {
        let r = self.get(id).await?;
        if let Some(why) = crate::upstream::mark_refusal(&r.game, &r.version, &r.check.store) {
            return Err(Error::Invalid(why));
        }
        let build = match build.trim() {
            "" => crate::upstream::newest(net, &r.game, &r.version).await?,
            b if b.bytes().all(|c| c.is_ascii_digit()) => b.to_string(),
            b => return Err(Error::Invalid(format!("{b}: a build is a number"))),
        };
        self.set(id, "version.seen", &build).await?;
        self.set(id, "version.seen_installed", &r.version.installed).await?;
        Ok(build)
    }

    /// `{source, fetched_at, total, unlocked, items}` from the game's cache; through its source's `achievements`
    /// verb, else an enabled module's `achievements` hook, when `refresh` or when there is no cache yet.
    pub async fn achievements(&self, id: &str, refresh: bool) -> Result<serde_json::Value> {
        use crate::achievements::{self as ach, Achievement};
        let r = self.get(id).await?;
        let cached = ach::read(&ach::path(&r.game));
        if let (Some(c), false) = (&cached, refresh) {
            return Ok(c.to_json());
        }
        let capable = self.sources.read().await.iter().any(|s| s.id() == r.game.source.kind && s.can("achievements"));
        let listed = if capable && !r.game.source.id.is_empty() {
            let m = self.source(&r.game.source.kind).await?;
            let events = self.run_verb(&m, "achievements", std::slice::from_ref(&r.game.source.id), None).await?;
            let items = events
                .into_iter()
                .filter_map(
                    |e| if let SourceEvent::Achievement(a) = e { serde_json::from_value::<Achievement>(serde_json::Value::Object(a)).ok() } else { None },
                )
                .collect();
            Some((m.id().to_string(), items, String::new()))
        } else {
            self.provided_achievements(&r).await?
        };
        match listed {
            Some((provider, items, note)) => self.file_achievements(&r, provider, items, note).await,
            None => match cached {
                Some(c) if !refresh => Ok(c.to_json()),
                _ => Err(Error::Unavailable(format!("{}: no source or module lists its achievements", r.game.title))),
            },
        }
    }

    /// Files a fresh list as the game's cache, keeping an unlock the provider has not heard of yet.
    async fn file_achievements(&self, r: &Resolved, provider: String, items: Vec<crate::achievements::Achievement>, note: String) -> Result<serde_json::Value> {
        use crate::achievements::{self as ach, Achievement, Cache};
        let path = ach::path(&r.game);
        let items = items.into_iter().filter(|a| !a.key.is_empty()).map(|a| Achievement { unlocked_at: ach::normalized_time(&a.unlocked_at), ..a }).collect();
        let fresh = Cache { source: provider, fetched_at: chrono::Local::now().to_rfc3339(), items, note, ..Default::default() };
        // Read again: an unlock a hook filed while the store answered must not be lost.
        let cache = ach::read(&path).map(|c| c.refreshed(fresh.clone())).unwrap_or(fresh);
        ach::write(&path, &cache)?;
        self.reload_game(&r.game.id).await?;
        Ok(cache.to_json())
    }

    /// The list an enabled module's `achievements` hook prints (one Achievement JSON object a line) for a game no source
    /// lists, with the module's id; `None` when no module serves the game.
    async fn provided_achievements(&self, r: &Resolved) -> Result<Option<(String, Vec<crate::achievements::Achievement>, String)>> {
        let cfg = self.config.read().await.clone();
        let Some(m) = self.modules_with_hook(&cfg, Some(&r.game), "achievements").await.into_iter().next() else { return Ok(None) };
        let provider = m.id().to_string();
        let h = Hooker::Module(m);
        let env = self.module_env(&h, Some(&r.game), &cfg, &self.hook_env_base(r));
        let out = modules::run_lines(&h, "achievements", &env, |_| {}).await?;
        if out.status != 0 {
            return Err(Error::Io(format!("{provider}: {}", out.stderr.trim().lines().last().unwrap_or("the achievements hook failed"))));
        }
        let (mut items, mut note) = (Vec::new(), String::new());
        for line in out.stdout.lines().filter_map(|l| serde_json::from_str::<serde_json::Map<String, serde_json::Value>>(l).ok()) {
            match line.get("event").and_then(|e| e.as_str()) {
                Some("note") => note = line.get("text").and_then(|t| t.as_str()).unwrap_or_default().to_string(),
                None | Some("achievement") => items.extend(serde_json::from_value(serde_json::Value::Object(line)).ok()),
                Some(_) => {}
            }
        }
        Ok(Some((provider, items, note)))
    }

    /// After a session: the cache of a game a module lists the achievements of, from what the session earned.
    pub(crate) async fn refresh_provided_achievements(&self, r: &Resolved) {
        let sourced = self.sources.read().await.iter().any(|s| s.id() == r.game.source.kind && s.can("achievements")) && !r.game.source.id.is_empty();
        if sourced {
            return;
        }
        let filed = match self.provided_achievements(r).await {
            Ok(Some((provider, items, note))) => self.file_achievements(r, provider, items, note).await.map(drop),
            Ok(None) => Ok(()),
            Err(e) => Err(e),
        };
        if let Err(e) = filed {
            tracing::warn!("{}: achievements: {e}", r.game.id);
        }
    }

    /// An unlock a session saw, filed ahead of the store's own list; false when the cache had it already.
    pub async fn achievement_unlocked(&self, id: &str, item: serde_json::Value) -> Result<bool> {
        use crate::achievements::{self as ach, Achievement, Cache};
        let r = self.get(id).await?;
        let mut item: Achievement = serde_json::from_value(item)?;
        if item.key.is_empty() {
            return Err(Error::Invalid("an achievement needs a key".into()));
        }
        item.unlocked_at = if item.unlocked_at.is_empty() { chrono::Local::now().to_rfc3339() } else { ach::normalized_time(&item.unlocked_at) };
        let path = ach::path(&r.game);
        let mut cache = ach::read(&path).unwrap_or_else(|| Cache { source: r.game.source.kind.clone(), ..Default::default() });
        if !cache.unlock(item) {
            return Ok(false);
        }
        ach::write(&path, &cache)?;
        self.reload_game(&r.game.id).await?;
        Ok(true)
    }

    /// Stamps the game's latest unlocks for the UI to show again; the keys stamped. Only the running game has a UI watching it.
    pub async fn achievements_replay(&self, id: &str, count: Option<usize>) -> Result<Vec<String>> {
        use crate::achievements as ach;
        let r = self.get(id).await?;
        if self.current().await.is_none_or(|c| c.id != r.game.id) {
            return Err(Error::Invalid(format!("{} is not running: a replay shows over the running game", r.game.title)));
        }
        let path = ach::path(&r.game);
        let mut cache = ach::read(&path).unwrap_or_default();
        let keys = cache
            .stamp_replay(count, chrono::Local::now().to_rfc3339())
            .map(|p| p.keys.clone())
            .ok_or_else(|| Error::Invalid(format!("{}: nothing unlocked to replay", r.game.title)))?;
        ach::write(&path, &cache)?;
        self.reload_game(&r.game.id).await?;
        Ok(keys)
    }

    /// The whole library when `id` is empty; returns (changed, total). `media_cancel` stops a library run between games.
    pub async fn media_refresh(&self, id: &str, force: bool, progress: Option<Progress<'_, '_>>) -> Result<(usize, usize)> {
        if !id.is_empty() {
            return self.refresh_media_of(&[self.resolve_one(id).await?], force, progress, false).await;
        }
        let ids: Vec<String> = self.games.read().await.iter().filter(|g| g.game.removed_at.is_empty()).map(|g| g.game.id.clone()).collect();
        self.refresh_media_of(&ids, force, progress, true).await
    }

    /// The games no refresh has reached yet, or left a 1× Steam hero (`media::unfetched`), for a frontend's start to hand `media_refresh_many`.
    pub async fn media_unfetched(&self) -> Vec<String> {
        let games: Vec<(String, PathBuf, u64)> = self
            .games
            .read()
            .await
            .iter()
            .filter(|g| g.game.removed_at.is_empty())
            .map(|g| (g.game.id.clone(), g.game.media_dir(), g.game.metadata.steam_appid))
            .collect();
        blocking(move || Ok(games.into_iter().filter(|(_, dir, appid)| crate::media::unfetched(dir, *appid)).map(|(id, ..)| id).collect()))
            .await
            .unwrap_or_default()
    }

    /// Several games' art in turn, what an import just added: `media_cancel` stops it between games.
    pub async fn media_refresh_many(&self, ids: &[String], force: bool, progress: Option<Progress<'_, '_>>) -> Result<(usize, usize)> {
        self.refresh_media_of(ids, force, progress, true).await
    }

    async fn refresh_media_of(&self, ids: &[String], force: bool, mut progress: Option<Progress<'_, '_>>, stoppable: bool) -> Result<(usize, usize)> {
        use std::sync::atomic::Ordering;
        let cfg = self.config.read().await.clone();
        let total = ids.len();
        let mut changed = 0;
        if stoppable {
            self.media_stop.store(false, Ordering::SeqCst);
        }
        for (i, gid) in ids.iter().enumerate() {
            if stoppable && self.media_stop.load(Ordering::SeqCst) {
                break;
            }
            let Ok(r) = self.get(gid).await else { continue };
            if let Some(p) = progress.as_mut() {
                p(i as u64, total as u64, &r.game.title);
            }
            let cfg = cfg.clone();
            let game = r.game.clone();
            match crate::media::refresh(&cfg, &game, force).await {
                Ok(true) => {
                    changed += 1;
                    let _ = self.reload_game(gid).await;
                }
                Ok(false) => {}
                Err(e) => tracing::warn!("media {gid}: {e}"),
            }
        }
        Ok((changed, total))
    }

    pub fn media_cancel(&self) {
        self.media_stop.store(true, std::sync::atomic::Ordering::SeqCst);
    }

    pub async fn media_set_slot(&self, id: &str, slot: &str, path: &str) -> Result<String> {
        let r = self.get(id).await?;
        let placed = crate::media::set_slot(&r.game, slot, Path::new(path))?;
        self.reload_game(id).await?;
        Ok(placed.to_string_lossy().into())
    }

    pub async fn media_set_url(&self, id: &str, slot: &str, url: &str) -> Result<String> {
        let r = self.get(id).await?;
        let game = r.game.clone();
        let (slot, url) = (slot.to_string(), url.to_string());
        let placed = crate::media::set_slot_url(&game, &slot, &url).await?;
        self.reload_game(id).await?;
        Ok(placed.to_string_lossy().into())
    }

    pub async fn media_unset(&self, id: &str, slot: &str) -> Result<bool> {
        let r = self.get(id).await?;
        let gone = crate::media::unset(&r.game, slot)?;
        self.reload_game(id).await?;
        Ok(gone)
    }

    pub async fn media_candidates(&self, id: &str, slot: &str, page: u32) -> Result<crate::media::CandidatePage> {
        let r = self.get(id).await?;
        let cfg = self.config.read().await.clone();
        let game = r.game.clone();
        let slot = slot.to_string();
        crate::media::candidates(&cfg, &game, &slot, page).await
    }

    pub async fn media_search(&self, id: &str, query: &str) -> Result<Vec<crate::media::Hit>> {
        let r = self.get(id).await?;
        let cfg = self.config.read().await.clone();
        let game = r.game.clone();
        let query = query.to_string();
        crate::media::search(&cfg, &game, &query).await
    }

    pub async fn media_status(&self, id: &str) -> Result<Vec<crate::media::MediaStatus>> {
        let games: Vec<crate::game::Game> = if id.is_empty() {
            self.games.read().await.iter().filter(|g| g.game.removed_at.is_empty()).map(|g| g.game.clone()).collect()
        } else {
            vec![self.get(id).await?.game]
        };
        let cfg = self.config.read().await.clone();
        Ok(games.iter().map(|g| crate::media::status(&cfg, g)).collect())
    }

    pub async fn media_pin(&self, id: &str, provider: &str, provider_id: &str) -> Result<()> {
        let key = match provider {
            "sgdb" => "metadata.sgdb_id",
            "gamesdb" => "metadata.gamesdb_id",
            "steam" => "metadata.steam_appid",
            _ => return Err(Error::Invalid(format!("unknown provider {provider}"))),
        };
        self.set(id, key, provider_id).await
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn trash_puts_a_file_in_the_xdg_trash() {
        let env = crate::paths::test_env();
        let doomed = env.path().join("game.toml");
        std::fs::write(&doomed, "x").unwrap();
        super::trash(&doomed).unwrap();
        assert!(!doomed.exists());
        assert!(env.path().join("home/.local/share/Trash/files/game.toml").is_file());
        assert!(matches!(super::trash(&doomed), Err(crate::Error::Io(_))), "a missing file is a typed error");
    }

    use super::*;

    /// A `fake` source whose script is a shell case over the verb; every Universe home under one tempdir.
    fn fake_source(script: &str) -> crate::paths::TestEnv {
        named_source("fake", script)
    }

    fn named_source(id: &str, script: &str) -> crate::paths::TestEnv {
        let dir = crate::paths::test_env();
        std::fs::write(dir.path().join("config/config.toml"), format!("[modules]\nenabled = []\n[sources]\nenabled = [\"{id}\"]\n")).unwrap();
        let src = dir.path().join("sources").join(id);
        std::fs::create_dir_all(&src).unwrap();
        std::fs::write(src.join("source.toml"), format!("api = 2\nid = \"{id}\"\nname = \"Fake\"\nexe = \"run\"\n")).unwrap();
        std::fs::write(src.join("run"), format!("#!/bin/sh\ncase \"$1\" in\n{script}\nesac\necho '{{\"event\":\"done\"}}'\n")).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(src.join("run"), std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        dir
    }

    async fn open() -> Core {
        Core::open_with(crate::config::Config::load().unwrap(), Host::memory().0).await.unwrap()
    }

    #[tokio::test]
    async fn a_rom_folder_picked_by_hand_is_read_again() {
        let env = fake_source("");
        let (emu, roms) = (env.path().join("bin/dolphin-emu"), env.path().join("My ROMs, sorted"));
        for dir in [emu.parent().unwrap(), &roms] {
            std::fs::create_dir_all(dir).unwrap();
        }
        std::fs::write(&emu, "#!/bin/sh\n").unwrap();
        Config::set_key(&paths::config_file(), "runners.dolphin.exe", &emu.to_string_lossy()).unwrap();
        std::fs::write(roms.join("First.rvz"), "").unwrap();
        let core = open().await;
        assert_eq!(core.import_folder(&roms.to_string_lossy(), true).await.unwrap().imported.len(), 1);
        core.import_folder(&roms.to_string_lossy(), true).await.unwrap();
        std::fs::write(roms.join("Second.rvz"), "").unwrap();
        let later = open().await;
        assert_eq!(later.config.read().await.paths.rom_folders, [roms.to_string_lossy()]);
        let again: Vec<String> = later.import_roms(true).await.unwrap().imported.into_iter().map(|f| f.id).collect();
        assert_eq!(again, ["second"]);
    }

    #[tokio::test]
    async fn the_first_run_flag_is_one_file_any_frontend_reads() {
        let _env = fake_source("");
        let core = open().await;
        assert!(!core.onboarded());
        core.mark_onboarded().unwrap();
        assert!(core.onboarded() && paths::onboarded_file().is_file());
        assert!(open().await.onboarded(), "another process sees it");
    }

    #[tokio::test]
    async fn a_broken_config_is_kept_byte_for_byte_and_the_core_opens_on_the_defaults() {
        use std::os::unix::fs::PermissionsExt;
        let env = crate::paths::test_env();
        let config = paths::config_file();
        let folder = env.path().join("config");
        let kept_files = || {
            let mut kept: Vec<_> = std::fs::read_dir(&folder).unwrap().flatten().map(|e| e.path()).filter(|p| p != &config).collect();
            kept.sort();
            kept
        };
        let first = b"[launch]\nhdr = \"maybe\" # mine\n\xff".to_vec();
        std::fs::write(&config, &first).unwrap();
        std::fs::set_permissions(&config, std::fs::Permissions::from_mode(0o600)).unwrap();
        assert!(Config::load().is_err() && crate::config::broken(&config));
        let kept = crate::config::start_on_defaults(&config).unwrap().expect("a broken file is set aside");
        assert_eq!(std::fs::read(&kept).unwrap(), first, "the broken file, byte for byte");
        assert_eq!(std::fs::metadata(&kept).unwrap().permissions().mode() & 0o777, 0o600, "as private as it was");
        assert!(kept.file_name().unwrap().to_string_lossy().starts_with("config.toml.broken-"));
        assert!(!crate::config::broken(&config));
        let core = Core::open_with(Config::load().unwrap(), Host::memory().0).await.unwrap();
        assert!(!core.config.read().await.launch.hdr, "on the defaults");

        let learned = "[controller.buttons.xbox]\nsouth = [\"BTN_EAST\"] # swapped\n";
        std::fs::write(&config, format!("not toml [\n{learned}")).unwrap();
        let again = crate::config::start_on_defaults(&config).unwrap().unwrap();
        assert_ne!(again, kept, "an earlier one is never written over");
        assert_eq!(std::fs::read(&kept).unwrap(), first);
        assert!(!std::fs::read_to_string(&config).unwrap().contains("controller"), "a file that is no TOML carries nothing over");

        std::fs::write(&config, format!("[launch]\nhdr = \"maybe\"\n{learned}")).unwrap();
        crate::config::start_on_defaults(&config).unwrap().unwrap();
        let carried = Config::load().unwrap();
        assert!(!carried.launch.hdr && carried.controller.buttons["xbox"]["south"] == ["BTN_EAST"], "the pad setup carried over");
        std::fs::write(&config, "[controller]\nhold_ms = \"long\"\n").unwrap();
        crate::config::start_on_defaults(&config).unwrap().unwrap();
        assert!(!std::fs::read_to_string(&config).unwrap().contains("controller"), "a [controller] that is itself broken stays behind");

        std::fs::write(&config, "schema = 2\n# fixed meanwhile\n").unwrap();
        assert_eq!(crate::config::start_on_defaults(&config).unwrap(), None, "a file that loads again stays");
        assert_eq!(std::fs::read_to_string(&config).unwrap(), "schema = 2\n# fixed meanwhile\n");

        std::fs::write(&config, "not toml [").unwrap();
        std::fs::set_permissions(&config, std::fs::Permissions::from_mode(0o444)).unwrap();
        assert!(!crate::config::broken(&config), "a read-only file is not offered");
        assert!(crate::config::start_on_defaults(&config).is_err(), "a read-only file is fixed where it is written");
        assert_eq!((std::fs::read_to_string(&config).unwrap(), kept_files().len()), ("not toml [".to_string(), 4), "nothing kept or written");
    }

    /// A library of one game with two played sessions, and a `journal` module whose post-process hook is a stub.
    fn journal_sandbox(provider: &str) -> crate::paths::TestEnv {
        let dir = crate::paths::test_env();
        std::fs::write(
            dir.path().join("config/config.toml"),
            format!("[modules]\nenabled = [\"journal\"]\n[modules.journal]\nprovider = \"{provider}\"\n[sources]\nenabled = []\n"),
        )
        .unwrap();
        let m = dir.path().join("modules/journal");
        std::fs::create_dir_all(m.join("bin")).unwrap();
        std::fs::write(
            m.join("module.toml"),
            "api = 2\nid = \"journal\"\nname = \"Play journal\"\n[hooks]\npost-process = \"bin/process\"\n\n[[settings]]\nkey = \"provider\"\ntype = \"enum\"\ndefault = \"\"\nscope = \"global\"\nrequired = true\nchoices = [\"codex\", \"stub\"]\n",
        )
        .unwrap();
        std::fs::write(m.join("bin/process"), "#!/bin/sh\n").unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(m.join("bin/process"), std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        let mut g = Game::new("Sample");
        g.launch.exe = dir.path().join("sample.exe").to_string_lossy().into();
        g.modules.insert("journal".into(), toml::from_str("enabled = false").unwrap());
        g.save().unwrap();
        for sid in ["20260910-100000", "20260911-200000"] {
            crate::sessions::append(
                &g.sessions_path(),
                &crate::sessions::Session {
                    session: sid.into(),
                    game: "sample".into(),
                    started_at: "2026-09-10T10:00:00+02:00".into(),
                    ended_at: "2026-09-10T11:00:00+02:00".into(),
                    duration_s: 3600,
                    recording: Some("/mnt/rec.mkv".into()),
                    ..Default::default()
                },
            )
            .unwrap();
        }
        dir
    }

    fn memory(core: &Core) -> &std::sync::Arc<crate::host::Memory> {
        match &core.host.units {
            crate::host::Units::Memory(m) => m,
            _ => unreachable!("the tests run on the memory host"),
        }
    }

    fn screenshot_sandbox(body: &str) -> crate::paths::TestEnv {
        use std::os::unix::fs::PermissionsExt;
        let dir = journal_sandbox("stub");
        std::fs::write(dir.path().join("config/config.toml"), "[modules]\nenabled = [\"screenshot\"]\n[sources]\nenabled = []\n").unwrap();
        let m = dir.path().join("modules/screenshot");
        std::fs::create_dir_all(m.join("bin")).unwrap();
        std::fs::write(m.join("module.toml"), "api = 2\nid = \"screenshot\"\nname = \"Screenshots\"\n[hooks]\nscreenshot = \"bin/shot\"\n").unwrap();
        std::fs::write(m.join("bin/shot"), format!("#!/bin/sh\n{body}\n")).unwrap();
        std::fs::set_permissions(m.join("bin/shot"), std::fs::Permissions::from_mode(0o755)).unwrap();
        dir
    }

    #[tokio::test]
    async fn a_screenshot_off_a_session_is_the_launchers_and_no_games() {
        let dir = screenshot_sandbox("echo \"$SCREENSHOTS_DIR/${GAME_ID:-none}.png\"");
        let shot = open().await.screenshot().await.unwrap();
        assert_eq!(shot, dir.path().join("state/screenshots/none.png").to_string_lossy(), "no game stands in for the launcher");
    }

    #[tokio::test]
    async fn a_shots_grab_is_told_once_as_the_hook_prints_it() {
        let dir = screenshot_sandbox("echo grabbed\nsleep 0.3\necho grabbed\necho \"$SCREENSHOTS_DIR/x.png\"");
        let mut grabs = Vec::new();
        let shot = open().await.screenshot_with(|| grabs.push(std::time::Instant::now())).await.unwrap();
        let returned = std::time::Instant::now();
        assert!(shot.ends_with("/x.png"), "{shot}: the path alone");
        assert_eq!(grabs.len(), 1, "one shot, one grab");
        assert!(returned - grabs[0] >= std::time::Duration::from_millis(250), "told at the line, not with the path");

        std::fs::write(dir.path().join("modules/screenshot/bin/shot"), "#!/bin/sh\necho \"$SCREENSHOTS_DIR/y.png\"\n").unwrap();
        let mut grabs = 0;
        open().await.screenshot_with(|| grabs += 1).await.unwrap();
        assert_eq!(grabs, 1, "a hook that never says is taken at its path");
    }

    #[tokio::test]
    async fn a_failed_screenshot_says_why_and_a_missing_module_says_so() {
        let dir = screenshot_sandbox("echo 'shell refused' >&2\nexit 1");
        let err = open().await.screenshot().await.unwrap_err().to_string();
        assert!(err.contains("screenshot: shell refused"), "{err}");

        std::fs::write(dir.path().join("config/config.toml"), "[modules]\nenabled = []\n[sources]\nenabled = []\n").unwrap();
        let err = open().await.screenshot().await.unwrap_err();
        assert!(matches!(err, Error::Unavailable(_)), "{err}");
    }

    #[tokio::test]
    async fn an_entry_is_written_on_demand_whatever_the_games_own_switch_says() {
        let _dir = journal_sandbox("stub");
        let core = open().await;
        let unit = core.journal_write("sample", "20260910-100000", false).await.unwrap();
        assert_eq!(unit, "universe-journal-post-process-20260910-100000");
        let spec = memory(&core).spec(&unit).expect("the hook unit started");
        let settings: serde_json::Value = serde_json::from_str(&spec.env["MODULE_SETTINGS_JSON"]).unwrap();
        assert_eq!(settings["enabled"], serde_json::json!(true), "a hand-asked entry ignores the game's own switch");
        assert_eq!(settings["provider"], serde_json::json!("stub"));
        assert_eq!(spec.env["SESSION_ID"], "20260910-100000");
        assert_eq!(spec.env["RECORDING_PATH"], "/mnt/rec.mkv");
        assert_eq!(spec.env.get("JOURNAL_REWRITE"), None);
        assert_eq!(spec.env["SESSION_DURATION_S"], "3600");

        memory(&core).finish(&unit, 0);
        let journal_dir = core.get("sample").await.unwrap().game.journal_dir();
        crate::journal::write(&journal_dir, &crate::journal::Entry { session: "20260910-100000".into(), title: "Done".into(), ..Default::default() }).unwrap();
        let err = core.journal_write("sample", "20260910-100000", false).await.unwrap_err();
        assert!(matches!(err, Error::Invalid(_)), "{err}");
        let unit = core.journal_write("sample", "20260910-100000", true).await.unwrap();
        let spec = memory(&core).spec(&unit).expect("the rewrite unit started");
        assert_eq!(spec.env["JOURNAL_REWRITE"], "1");
        assert!(matches!(core.journal_write("sample", "lutris", false).await, Err(Error::Invalid(_))), "a session with no timestamp has nothing to read");
        assert!(matches!(core.journal_write("sample", "20990101-000000", false).await, Err(Error::NotFound(_))));
    }

    #[tokio::test]
    async fn a_session_with_nothing_captured_is_refused_its_entry_and_told_why() {
        let _dir = journal_sandbox("stub");
        let core = open().await;
        let game = core.get("sample").await.unwrap().game;
        let bare = "20260912-100000";
        crate::sessions::append(
            &game.sessions_path(),
            &crate::sessions::Session {
                session: bare.into(),
                game: "sample".into(),
                started_at: "2026-09-12T10:00:00+02:00".into(),
                ended_at: "2026-09-12T11:00:00+02:00".into(),
                duration_s: 3600,
                ..Default::default()
            },
        )
        .unwrap();
        let core = open().await;
        let err = core.journal_write("sample", bare, false).await.unwrap_err();
        assert!(matches!(err, Error::Invalid(ref m) if m.contains("no recording and no screenshot")), "{err}");
        assert!(memory(&core).spec(&format!("universe-journal-post-process-{bare}")).is_none(), "no run that would write nothing");

        std::fs::create_dir_all(game.screenshots_dir()).unwrap();
        std::fs::write(game.screenshots_dir().join("20260912-110100.png"), b"").unwrap();
        assert!(core.journal_write("sample", bare, false).await.is_ok(), "a shot inside the module's window is enough to write from");
        memory(&core).finish(&format!("universe-journal-post-process-{bare}"), 0);
        std::fs::remove_file(game.screenshots_dir().join("20260912-110100.png")).unwrap();

        let past = (chrono::Local::now() - chrono::Duration::minutes(1)).to_rfc3339();
        std::fs::create_dir_all(game.journal_dir()).unwrap();
        std::fs::write(
            game.journal_dir().join(format!("{bare}.deferred.json")),
            format!(r#"{{"session":"{bare}","game":"sample","provider":"stub","until":"{past}","reason":"codex quota reached","attempts":1}}"#),
        )
        .unwrap();
        assert_eq!(core.sweep_journals().await["started"]["session"], bare, "a retry the module owes still runs, so it can clear its own state");
    }

    #[tokio::test]
    async fn the_sweep_starts_one_owed_entry_at_a_time() {
        let _dir = journal_sandbox("stub");
        let core = open().await;
        let journal_dir = core.get("sample").await.unwrap().game.journal_dir();
        std::fs::create_dir_all(&journal_dir).unwrap();
        let report = core.sweep_journals().await;
        assert_eq!((report["started"].as_object(), report["due"].as_u64(), report["next"].as_str()), (None, Some(0), Some("")));

        let soon = (chrono::Local::now() + chrono::Duration::hours(3)).to_rfc3339();
        let past = (chrono::Local::now() - chrono::Duration::minutes(1)).to_rfc3339();
        for (sid, until) in [("20260911-200000", &soon), ("20260910-100000", &past)] {
            std::fs::write(
                journal_dir.join(format!("{sid}.deferred.json")),
                format!(r#"{{"session":"{sid}","game":"sample","provider":"stub","until":"{until}","reason":"codex quota reached","attempts":1}}"#),
            )
            .unwrap();
        }
        assert_eq!(core.due_journals().await, vec![("sample".to_string(), "20260910-100000".to_string())], "only the one whose instant has passed");
        let report = core.sweep_journals().await;
        assert_eq!(report["started"]["session"], "20260910-100000");
        assert_eq!(report["due"], 0);
        assert_eq!(report["next"].as_str(), Some(soon.as_str()), "the timer is armed on the next one still waiting, not the one just started");
        std::fs::remove_file(journal_dir.join("20260910-100000.deferred.json")).unwrap();
        std::fs::write(journal_dir.join("20260910-100000.pending.json"), r#"{"session":"20260910-100000","game":"sample","provider":"stub"}"#).unwrap();
        let writing: Vec<_> = core.pending_journals().await.iter().map(|v| v["session"].clone()).collect();
        assert_eq!(writing, vec![serde_json::json!("20260910-100000")], "the run the sweep started is being written");
        std::fs::remove_file(journal_dir.join("20260910-100000.pending.json")).unwrap();

        // A pending file whose unit is gone (a reboot, a stopped hook) is owed a run too, however long it has sat there.
        std::fs::write(journal_dir.join("20260911-200000.pending.json"), r#"{"session":"20260911-200000","game":"sample","provider":"stub"}"#).unwrap();
        std::fs::remove_file(journal_dir.join("20260911-200000.deferred.json")).unwrap();
        assert_eq!(core.due_journals().await, vec![("sample".to_string(), "20260911-200000".to_string())]);
        assert!(core.pending_journals().await.is_empty(), "and is not shown as being written");
        let stale = std::fs::OpenOptions::new().write(true).open(journal_dir.join("20260911-200000.pending.json")).unwrap();
        stale.set_modified(std::time::SystemTime::now() - std::time::Duration::from_secs(3 * 3600)).unwrap();
        assert_eq!(
            crate::journal::load(&journal_dir).iter().find(|e| e.session == "20260911-200000").map(|e| e.state.clone()),
            Some("failed".to_string()),
            "it lists as timed out"
        );
        assert_eq!(core.due_journals().await, vec![("sample".to_string(), "20260911-200000".to_string())], "and is still owed a run");
    }

    #[tokio::test]
    async fn a_module_waiting_on_a_setting_writes_nothing_and_doctor_says_so() {
        let _dir = journal_sandbox("");
        let core = open().await;
        let module = core.modules().await.into_iter().find(|m| m["id"] == "journal").unwrap();
        assert_eq!(module["unset"], serde_json::json!(["provider"]), "the module is on, but it cannot guess its writing model");
        let err = core.journal_write("sample", "20260910-100000", false).await.unwrap_err();
        assert!(matches!(err, Error::Unavailable(ref m) if m.contains("provider")), "{err}");
        let checks = core.doctor().await;
        let check = checks.iter().find(|c| c.module == "journal" && c.check == "provider").expect("a doctor line for the choice it waits on");
        assert!(!check.ok && check.fix.contains("universe module set journal provider="));
        core.set_module_setting("journal", "", "provider", "stub").await.unwrap();
        assert!(core.journal_write("sample", "20260910-100000", false).await.is_ok(), "chosen, the module writes");
    }

    #[tokio::test]
    async fn settings_carry_the_keys_the_file_sets() {
        let _dir = fake_source("library) ;;");
        let core = open().await;
        let s = core.settings().await;
        assert_eq!(s["launch"]["esync"], serde_json::json!(true), "the resolved view fills the defaults in");
        assert_eq!(s["set"], serde_json::json!({"modules": {"enabled": []}, "sources": {"enabled": ["fake"]}}), "`set` is the file alone");
        core.set_setting("launch.esync", "false").await.unwrap();
        assert_eq!(core.settings().await["set"]["launch"]["esync"], serde_json::json!(false));
    }

    #[tokio::test]
    async fn a_write_over_a_bad_value_set_under_a_running_core_names_the_bad_key_and_keeps_its_bytes() {
        let _env = crate::paths::test_env();
        let config = paths::config_file();
        std::fs::write(&config, "schema = 2\n").unwrap();
        let core = Core::open().await.unwrap();
        let bad = "schema = 2\n[launch]\nhdr = \"yes\"\n";
        std::fs::write(&config, bad).unwrap();
        let err = core.set_setting("launch.fsync", "false").await.unwrap_err().to_string();
        assert!(err.contains("launch.hdr") && !err.contains("launch.fsync"), "{err}");
        assert_eq!(std::fs::read_to_string(&config).unwrap(), bad);
        core.set_setting("launch.hdr", "true").await.expect("setting the bad key itself mends the file");
    }

    #[tokio::test]
    async fn a_config_that_turned_unreadable_under_a_running_core_refuses_the_write_and_keeps_its_bytes() {
        use std::os::unix::fs::PermissionsExt;
        let _env = crate::paths::test_env();
        let config = paths::config_file();
        std::fs::write(&config, "schema = 2\n# mine\n").unwrap();
        let core = Core::open().await.unwrap();
        std::fs::set_permissions(&config, std::fs::Permissions::from_mode(0o200)).unwrap();
        let set = core.set_setting("launch.hdr", "true").await;
        std::fs::set_permissions(&config, std::fs::Permissions::from_mode(0o644)).unwrap();
        assert!(set.is_err());
        assert_eq!(std::fs::read_to_string(&config).unwrap(), "schema = 2\n# mine\n");
    }

    #[tokio::test]
    async fn sizes_learnt_by_info_survive_a_refresh_and_leave_library_at_alone() {
        let _dir = fake_source(
            r#"library) echo '{"event":"game","id":"1","title":"One","owned":true,"installed":false}' ;;
info) echo '{"event":"info","data":{"folder_name":"One"},"download_size":700,"disk_size":1000}' ;;
scan) echo '{"event":"game","id":"1","title":"One","owned":true,"installed":false,"partial_dir":"/g/One","partial_bytes":300}' ;;"#,
        );
        let core = open().await;
        assert_eq!(core.sources().await[0]["library_at"], "", "no fetch yet");
        let list = core.source_library("fake", true).await.unwrap();
        assert!(list[0].get("download_size").is_none());
        assert_eq!((list[0]["partial_dir"].as_str(), list[0]["partial_bytes"].as_u64()), (Some("/g/One"), Some(300)), "the disk state rides on every listing");
        let at = core.sources().await[0]["library_at"].as_str().unwrap().to_string();
        assert!(!at.is_empty());
        std::fs::File::options()
            .write(true)
            .open(paths::sources_data_dir("fake").join("library.json"))
            .unwrap()
            .set_modified(std::time::SystemTime::UNIX_EPOCH + std::time::Duration::from_secs(1_700_000_000))
            .unwrap();
        let at = core.sources().await[0]["library_at"].as_str().unwrap().to_string();
        let info = core.source_info("fake", "1").await.unwrap();
        assert_eq!((info["download_size"].as_u64(), info["disk_size"].as_u64(), info["folder_name"].as_str()), (Some(700), Some(1000), Some("One")));
        assert_eq!(core.sources().await[0]["library_at"], at, "learning a size is not a fetch");
        let list = core.source_library("fake", false).await.unwrap();
        assert_eq!(list[0]["download_size"], 700);
        let list = core.source_library("fake", true).await.unwrap();
        assert_eq!(
            (list[0]["download_size"].as_u64(), list[0]["disk_size"].as_u64()),
            (Some(700), Some(1000)),
            "a listing without sizes keeps the learnt ones"
        );
        assert!(core.sources().await[0]["library_at"].as_str().unwrap() >= at.as_str());
        let saved: Vec<serde_json::Value> =
            serde_json::from_str(&std::fs::read_to_string(paths::sources_data_dir("fake").join("library.json")).unwrap()).unwrap();
        assert_eq!(saved[0]["disk_size"], 1000, "the file carries them too");
    }

    #[tokio::test]
    async fn a_store_scan_preserves_a_hand_set_program_on_a_missing_drive() {
        let dir = fake_source(
            r#"scan) printf '{"event":"game","id":"7","title":"Quest","owned":true,"installed":true,"dir":"%s/installed/Quest","exe":"bin/quest.sh"}\n' "$UNIVERSE_DATA_HOME" ;;"#,
        );
        let installed = dir.path().join("data/installed/Quest");
        std::fs::create_dir_all(installed.join("bin")).unwrap();
        std::fs::write(installed.join("bin/quest.sh"), "#!/bin/sh\n").unwrap();
        let core = open().await;
        core.source_scan("fake", None).await.unwrap();
        for custom in [dir.path().join("unmounted/Quest/bin/quest.sh"), installed.join("custom.sh")] {
            let custom = custom.to_str().unwrap();
            core.set("quest", "launch.exe", custom).await.unwrap();
            let reopened = open().await;
            assert!(!reopened.get("quest").await.unwrap().game.is_installed());
            reopened.source_scan("fake", None).await.unwrap();
            let game = reopened.get("quest").await.unwrap().game;
            assert_eq!(game.launch.exe, custom, "a scan must keep the player's program even when its drive is missing");
            assert!(!game.is_installed(), "the store's installed program is not the player's program");
        }
    }

    #[tokio::test]
    async fn listing_takes_the_install_state_from_the_disk_not_the_cache() {
        let _dir = fake_source(
            r#"library) echo '{"event":"game","id":"1","title":"Gone","owned":true,"installed":true,"dir":"/g/Gone","exe":"gone.exe","build":"7"}'; echo '{"event":"game","id":"2","title":"New","owned":true,"installed":false}' ;;
scan) echo '{"event":"game","id":"2","title":"New","owned":true,"installed":true,"dir":"/g/New","exe":"new.exe","build":"9","disk_size":500}' ;;"#,
        );
        let core = open().await;
        let list = core.source_library("fake", true).await.unwrap();
        assert_eq!((list[0]["installed"].as_bool(), list[0]["dir"].as_str(), list[0]["exe"].as_str()), (Some(false), None, None), "removed since the fetch");
        assert_eq!(
            (list[1]["installed"].as_bool(), list[1]["dir"].as_str(), list[1]["build"].as_str(), list[1]["disk_size"].as_u64()),
            (Some(true), Some("/g/New"), Some("9"), Some(500)),
            "installed since the fetch"
        );
    }

    #[tokio::test]
    async fn cancel_sigterms_the_running_install_and_nothing_else() {
        if crate::testbus::races_processes("a SIGTERM ends a running install") {
            return;
        }
        // The downloader child is detached from the pipes and killed on TERM, as the gog source does with gogdl; polled, as bash's wait can spin on a trapped TERM.
        let _dir = fake_source(
            r#"install) sleep 30 >/dev/null 2>&1 & dl=$!; trap 'kill $dl; exit 143' TERM; echo '{"event":"progress","done":1,"total":10,"message":"10%"}'; while kill -0 $dl 2>/dev/null; do sleep 0.05; done; exit 1 ;;"#,
        );
        let core = open().await;
        assert!(!core.source_cancel("fake", "1"), "nothing running");
        let seen = std::cell::Cell::new(0u64);
        let mut p = |done: u64, _total: u64, _m: &str| seen.set(done);
        let install = core.source_install("fake", "1", Some(&mut p));
        // The progress line comes after the trap, so a TERM sent once it is seen lands on the trap.
        let cancel = async {
            while seen.get() == 0 {
                tokio::time::sleep(std::time::Duration::from_millis(20)).await;
            }
            assert!(core.source_cancel("fake", "1"));
        };
        let (result, ()) =
            tokio::time::timeout(std::time::Duration::from_secs(5), async { tokio::join!(install, cancel) }).await.expect("cancel ends the install");
        let err = result.unwrap_err().to_string();
        assert!(err.contains("143"), "{err}: the source exits on the TERM");
        assert_eq!(seen.get(), 1, "progress reached the caller before the cancel");
        assert!(core.source_jobs.lock().unwrap().is_empty(), "the registry is cleared on the way out");
    }

    #[tokio::test]
    async fn an_install_stamps_the_arrival_a_scan_does_not_and_a_removed_game_comes_back() {
        let _dir = fake_source(
            r#"scan) echo '{"event":"game","id":"1","title":"Old","owned":true,"installed":true,"dir":"/g/Old","exe":"old.exe"}' ;;
install) echo '{"event":"game","id":"2","title":"New","owned":true,"installed":true,"dir":"/g/New","exe":"new.exe"}' ;;"#,
        );
        let core = open().await;
        assert_eq!(core.source_scan("fake", None).await.unwrap(), ["old"]);
        let old = core.get("old").await.unwrap().to_json();
        assert_eq!(old["added_at"], "", "a scan finds what was there all along");
        let id = core.source_install("fake", "2", None).await.unwrap();
        assert_eq!(id, "new");
        let new = core.get("new").await.unwrap().to_json();
        let first = new["added_at"].as_str().unwrap().to_string();
        assert!(!first.is_empty(), "an install lands the game as new");
        core.source_install("fake", "2", None).await.unwrap();
        assert_eq!(core.get("new").await.unwrap().to_json()["added_at"], first, "an update keeps the arrival");
        let recordings = core.config.read().await.recordings_root().join("new");
        std::fs::create_dir_all(&recordings).unwrap();
        std::fs::write(recordings.join("a.mkv"), "a").unwrap();
        core.remove("new", false).await.unwrap();
        assert!(core.list().await.iter().all(|g| g["id"] != "new"));
        assert!(!recordings.exists(), "its recordings archived");
        core.source_install("fake", "2", None).await.unwrap();
        let back = core.get("new").await.unwrap().to_json();
        assert!(core.list().await.iter().any(|g| g["id"] == "new"), "back from the archive");
        assert_eq!((back["removed"].as_bool(), back["hidden"].as_bool()), (Some(false), Some(false)));
        assert!(back["added_at"].as_str().unwrap() >= first.as_str(), "re-stamped");
        assert!(recordings.join("a.mkv").is_file(), "with its recordings");
    }

    #[tokio::test]
    async fn a_games_art_and_steam_app_id_from_its_store_wait_for_the_next_refresh() {
        let _dir = fake_source(
            r#"scan) echo '{"event":"game","id":"9","title":"Art","owned":true,"installed":true,"dir":"/g/Art","exe":"a.exe","steam_appid":"367520","art":{"box_front":"https://x/tall.jpg","logo":"https://x/logo.png","cover":"https://x/no.png"}}' ;;"#,
        );
        let core = open().await;
        core.source_scan("fake", None).await.unwrap();
        let game = core.get("art").await.unwrap().game;
        let sync: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(game.media_dir().join(".sync.json")).unwrap()).unwrap();
        assert_eq!(sync["source_appid"], 367520);
        assert_eq!(
            sync["source_art"],
            serde_json::json!({"box_front": "https://x/tall.jpg", "logo": "https://x/logo.png"}),
            "a slot the core has not is dropped"
        );
        assert_eq!(game.metadata.steam_appid, 0, "the store's word is not a pin");
    }

    #[tokio::test]
    async fn a_title_two_stores_sell_is_two_games_and_one_added_by_hand_is_taken_over() {
        let _dir = fake_source(
            r#"scan) echo '{"event":"game","id":"1","title":"Control","owned":true,"installed":true,"dir":"/g/Control","exe":"c.sh","umu_id":"umu-870780","store":"egs","runner":"linux"}'; echo '{"event":"game","id":"2","title":"Manual","owned":true,"installed":true,"dir":"/g/Manual","exe":"m.exe"}'; echo '{"event":"game","id":"3","title":"Loose","owned":null,"installed":true,"dir":"/g/Loose","exe":"l.exe"}' ;;"#,
        );
        let mut other = Game::new("Control");
        other.source.kind = "gog".into();
        other.source.id = "9".into();
        other.save().unwrap();
        Game::new("Manual").save().unwrap();
        Game::new("Loose").save().unwrap();
        let core = open().await;
        assert_eq!(core.source_scan("fake", None).await.unwrap().len(), 2);
        let gog = core.get("control").await.unwrap().game;
        assert_eq!((gog.source.kind.as_str(), gog.source.id.as_str(), gog.source.dir.as_str()), ("gog", "9", ""), "the other store's game is left alone");
        let fake = core.get("control-fake").await.unwrap().game;
        assert_eq!((fake.source.kind.as_str(), fake.source.id.as_str(), fake.source.dir.as_str()), ("fake", "1", "/g/Control"));
        assert_eq!((fake.launch.umu_id.as_str(), fake.launch.store.as_str()), ("umu-870780", "egs"));
        assert_eq!((fake.launch.runner.as_str(), fake.platform.as_str(), fake.launch.arch.as_str()), ("linux", "linux", ""), "a native build runs as one");
        let manual = core.get("manual").await.unwrap().game;
        assert_eq!(
            (manual.source.kind.as_str(), manual.source.id.as_str()),
            ("fake", "2"),
            "a game added by hand is the store's once found installed and owned"
        );
        let loose = core.get("loose").await.unwrap().game;
        assert_eq!((loose.source.kind.as_str(), loose.source.id.as_str()), ("manual", ""), "ownership unknown: nothing is claimed");

        assert!(core.source_scan("fake", None).await.unwrap().is_empty(), "a second scan lists nothing it had");
        assert_eq!(core.list().await.len(), 4, "and finds the same entries");
        core.set("control-fake", "launch.umu_id", "umu-1").await.unwrap();
        core.source_scan("fake", None).await.unwrap();
        assert_eq!(core.get("control-fake").await.unwrap().game.launch.umu_id, "umu-1", "a value set by hand stays");
    }

    #[tokio::test]
    async fn an_install_links_the_imported_game_in_its_folder_unwritten_and_a_scan_claims_it_whatever_its_title() {
        let dir = named_source("gog", "");
        let pc = dir.path().join("games/PC");
        let (dishonored, cells, asylum, gone) = (pc.join("Dishonored"), pc.join("Dead Cells"), pc.join("Batman Arkham Asylum GOTY"), pc.join("Gone"));
        let exe = dishonored.join("Binaries/Win32/Dishonored.exe");
        std::fs::create_dir_all(exe.parent().unwrap()).unwrap();
        std::fs::write(&exe, "").unwrap();
        for d in [&cells, &asylum, &gone] {
            std::fs::create_dir_all(d).unwrap();
        }
        let row = |id: &str, title: &str, at: &Path, owned: &str| {
            format!(r#"{{"event":"game","id":"{id}","title":"{title}","owned":{owned},"installed":true,"dir":"{}","exe":"x.exe"}}"#, at.display())
        };
        let rows = [
            row("1701063787", "Dishonored: Definitive Edition", &dishonored, "true"),
            row("1237807960", "Dead Cells", &cells, "true"),
            row("1482504285", "Batman: Arkham Asylum", &asylum, "true"),
            row("7", "Gone", &gone, "true"),
            row("9", "Everything", &pc, "null"),
        ];
        let echo: Vec<String> = rows.iter().map(|r| format!("echo '{r}'")).collect();
        let script = format!("library|scan) {} ;;", echo.join("; "));
        std::fs::write(dir.path().join("sources/gog/run"), format!("#!/bin/sh\ncase \"$1\" in\n{script}\nesac\necho '{{\"event\":\"done\"}}'\n")).unwrap();
        std::fs::write(
            dir.path().join("config/config.toml"),
            format!("[modules]\nenabled = []\n[sources]\nenabled = [\"gog\"]\n[sources.gog]\nscan_dirs = \"{}\"\n", pc.display()),
        )
        .unwrap();
        let mut imported = Game::new("Dishonored");
        imported.source.kind = "lutris".into();
        imported.source.dir = exe.parent().unwrap().to_string_lossy().into();
        imported.launch.exe = exe.to_string_lossy().into();
        imported.save().unwrap();
        let mut parked = Game::new("Dead Cells");
        parked.source.kind = "lutris".into();
        let elsewhere = dir.path().join("elsewhere/deadcells.exe");
        std::fs::create_dir_all(elsewhere.parent().unwrap()).unwrap();
        std::fs::write(&elsewhere, "").unwrap();
        parked.launch.exe = elsewhere.to_string_lossy().into();
        parked.extra.insert("lutris".into(), toml::Value::Table(toml::Table::from_iter([("gog_manifest".to_string(), toml::Value::from("1237807960"))])));
        parked.save().unwrap();
        let mut archived = Game::new("Gone");
        archived.source.kind = "lutris".into();
        archived.launch.exe = gone.join("gone.exe").to_string_lossy().into();
        archived.removed_at = "2026-01-01T00:00:00+01:00".into();
        archived.save().unwrap();
        let mut archived_own = Game::new("Dishonored GOG");
        archived_own.source.kind = "gog".into();
        archived_own.source.id = "1701063787".into();
        archived_own.removed_at = "2026-01-01T00:00:00+01:00".into();
        archived_own.save().unwrap();
        let before: Vec<Vec<u8>> = [&imported, &parked].iter().map(|g| std::fs::read(g.toml_path()).unwrap()).collect();
        let core = open().await;
        assert_eq!(core.sources().await[0]["scan_dirs"], serde_json::json!([pc]), "where the page says it looked");
        for id in ["dishonored", "dead-cells"] {
            assert_eq!(core.get(id).await.unwrap().game.source.kind, "manual", "{id}: an old Lutris import reads as added by hand");
        }

        let list = core.source_library("gog", true).await.unwrap();
        let linked: Vec<(&str, &str, bool)> =
            list.iter().map(|g| (g["id"].as_str().unwrap(), g["game_id"].as_str().unwrap_or(""), g["installed"].as_bool().unwrap())).collect();
        assert_eq!(
            linked,
            [("1701063787", "dishonored", true), ("1237807960", "dead-cells", true), ("1482504285", "", true), ("7", "", true), ("9", "", true)],
            "by the exe in its folder over the store's own archived game, by the id Lutris parked; nobody's, an archived game's, and a scanned folder itself never"
        );
        assert_eq!((list[2]["dir"].as_str(), list[3]["dir"].as_str()), (Some(&*asylum.to_string_lossy()), Some(&*gone.to_string_lossy())));
        let after: Vec<Vec<u8>> = [&imported, &parked].iter().map(|g| std::fs::read(g.toml_path()).unwrap()).collect();
        assert_eq!(before, after, "a listing writes no game.toml");

        core.source_scan("gog", None).await.unwrap();
        let claimed = core.get("dishonored").await.unwrap().game;
        assert_eq!(
            (claimed.source.kind.as_str(), claimed.source.id.as_str(), claimed.source.dir.as_str(), claimed.launch.exe.as_str()),
            ("gog", "1701063787", &*dishonored.to_string_lossy(), &*exe.to_string_lossy()),
            "found by its folder though its title differs; its exe stays"
        );
        assert_eq!(core.get("dead-cells").await.unwrap().game.source.kind, "gog");
        assert!(core.list().await.iter().all(|g| g["id"] != "dishonored-definitive-edition" && g["id"] != "dishonored-gog"), "no second game");
    }

    #[tokio::test]
    async fn adding_one_install_to_the_library_leaves_the_others_out() {
        let _dir = fake_source(
            r#"library) for i in 1 2 3; do echo "{\"event\":\"game\",\"id\":\"$i\",\"title\":\"Game $i\",\"owned\":true,\"installed\":true,\"dir\":\"/g/$i\"}"; done ;;
scan) for i in 1 2 3; do echo "{\"event\":\"game\",\"id\":\"$i\",\"title\":\"Game $i\",\"owned\":null,\"installed\":true,\"dir\":\"/g/$i\",\"exe\":\"g.exe\"}"; done ;;"#,
        );
        let core = open().await;
        core.source_library("fake", true).await.unwrap();
        let id = core.source_adopt("fake", "2", None).await.unwrap();
        assert_eq!(core.list().await.iter().map(|g| g["id"].as_str().unwrap()).collect::<Vec<_>>(), [id.as_str()], "that one alone");
        let game = core.get(&id).await.unwrap().game;
        assert_eq!((game.source.kind.as_str(), game.source.id.as_str(), game.source.dir.as_str()), ("fake", "2", "/g/2"), "owned, as the listing said");
        assert!(!game.added_at.is_empty(), "new to the library");
        let list = core.source_library("fake", false).await.unwrap();
        assert_eq!(list.iter().map(|g| g["game_id"].as_str().unwrap_or("")).collect::<Vec<_>>(), ["", id.as_str(), ""]);
        assert_eq!(core.source_adopt("fake", "2", None).await.unwrap(), id, "added again, the same game");
        assert!(matches!(core.source_adopt("fake", "4", None).await, Err(Error::NotFound(_))));
    }

    #[tokio::test]
    async fn deleting_an_install_nobody_uses_spares_every_folder_a_game_lives_in() {
        let dir = fake_source("");
        let (games, pc) = (dir.path().join("games"), dir.path().join("mnt/PC"));
        let installs = [
            ("home", paths::home()),
            ("root", games.clone()),
            ("scanned", pc.clone()),
            ("held", pc.join("Held")),
            ("linked", pc.join("Linked")),
            ("orphan", pc.join("Orphan")),
            ("kept", pc.join("Kept")),
        ];
        let asked = dir.path().join("asked");
        for (_, d) in &installs {
            std::fs::create_dir_all(d.join("bin")).unwrap();
        }
        let mut echo: Vec<String> = installs
            .iter()
            .map(|(id, d)| format!(r#"echo '{{"event":"game","id":"{id}","title":"{id}","owned":true,"installed":true,"dir":"{}"}}'"#, d.display()))
            .collect();
        echo.push(format!(
            r#"echo '{{"event":"game","id":"stopped","title":"stopped","owned":true,"installed":false,"partial_dir":"{}"}}'"#,
            pc.join("Held").display()
        ));
        std::fs::write(
            dir.path().join("sources/fake/run"),
            format!(
                "#!/bin/sh\ncase \"$1\" in\nscan) {} ;;\nuninstall) echo \"$2\" >> '{}' ;;\nesac\necho '{{\"event\":\"done\"}}'\n",
                echo.join("; "),
                asked.display()
            ),
        )
        .unwrap();
        std::fs::write(
            dir.path().join("config/config.toml"),
            format!(
                "[paths]\ngames_root = \"{}\"\n[modules]\nenabled = []\n[sources]\nenabled = [\"fake\"]\n[sources.fake]\nscan_dirs = \"{}\"\n",
                games.display(),
                pc.display()
            ),
        )
        .unwrap();
        let mut steam = Game::new("Held");
        steam.source.kind = "steam".into();
        steam.launch.exe = pc.join("Held/bin/h.exe").to_string_lossy().into();
        steam.save().unwrap();
        let mut imported = Game::new("Linked");
        imported.source.kind = "lutris".into();
        imported.launch.exe = pc.join("Linked/bin/l.exe").to_string_lossy().into();
        imported.save().unwrap();
        let core = open().await;

        for (id, d) in &installs[..5] {
            assert!(matches!(core.source_trash("fake", id).await, Err(Error::Invalid(_))), "{id} is refused");
            assert!(d.join("bin").is_dir(), "{id} stays");
        }
        assert_eq!(core.source_trash("fake", "orphan").await.unwrap(), pc.join("Orphan").to_string_lossy());
        assert!(!pc.join("Orphan").exists() && paths::home().join(".local/share/Trash/files/Orphan").is_dir(), "to the trash");
        assert!(matches!(core.source_trash("fake", "orphan").await, Err(Error::NotFound(_))), "gone from the disk");
        assert!(!asked.exists(), "a store without the verb is not asked");

        std::fs::write(dir.path().join("sources/fake/source.toml"), "api = 2\nid = \"fake\"\nname = \"Fake\"\nexe = \"run\"\ncapabilities = [\"uninstall\"]\n")
            .unwrap();
        let core = open().await;
        assert!(matches!(core.source_trash("fake", "held").await, Err(Error::Invalid(_))), "the store is asked only past the same guards");
        assert!(matches!(core.source_trash("fake", "stopped").await, Err(Error::Invalid(_))), "a stopped download in a game's folder too");
        let updating = download_lock("fake", "kept", false).unwrap().unwrap();
        assert!(matches!(core.source_trash("fake", "kept").await, Err(Error::Busy(_))), "not while its update runs, in any process");
        drop(updating);
        core.source_trash("fake", "kept").await.unwrap();
        assert_eq!(std::fs::read_to_string(&asked).unwrap(), "kept\n", "a store that uninstalls is asked, so it forgets the install too");
        assert!(pc.join("Kept").is_dir(), "its files are the store's to remove");
    }

    #[tokio::test]
    async fn a_new_game_takes_the_stores_prefix_and_a_purge_trashes_only_universes_own() {
        let dir = fake_source("");
        let store = dir.path().join("steamapps/compatdata/1");
        std::fs::create_dir_all(&store).unwrap();
        let scan = format!(
            r#"scan) echo '{{"event":"game","id":"1","title":"Shared","owned":true,"installed":true,"dir":"/g/Shared","exe":"s.exe","prefix":"{}","proton":"/p/Proton 10.0"}}'; echo '{{"event":"game","id":"2","title":"Own","owned":true,"installed":true,"dir":"/g/Own","exe":"o.exe","prefix":"pfx"}}' ;;"#,
            store.display()
        );
        std::fs::write(dir.path().join("sources/fake/run"), format!("#!/bin/sh\ncase \"$1\" in\n{scan}\nesac\necho '{{\"event\":\"done\"}}'\n")).unwrap();
        let prefixes = dir.path().join("prefixes");
        std::fs::write(
            dir.path().join("config/config.toml"),
            format!("[paths]\nprefixes_root = \"{}\"\n[modules]\nenabled = []\n[sources]\nenabled = [\"fake\"]\n", prefixes.display()),
        )
        .unwrap();
        let core = open().await;
        assert_eq!(core.source_scan("fake", None).await.unwrap().len(), 2);
        let shared = core.get("shared").await.unwrap().game;
        assert_eq!(
            (shared.launch.prefix.as_str(), shared.launch.proton.as_str()),
            (&*store.to_string_lossy(), "/p/Proton 10.0"),
            "the store's prefix and Proton"
        );
        let own = core.get("own").await.unwrap().game;
        assert_eq!((own.launch.prefix.as_str(), own.launch.proton.as_str()), (&*prefixes.join("own").to_string_lossy(), ""), "a relative path is no prefix");
        core.set("shared", "launch.proton", "").await.unwrap();
        core.source_scan("fake", None).await.unwrap();
        assert_eq!(core.get("shared").await.unwrap().game.launch.proton, "", "only a game entering the library takes it");
        std::fs::create_dir_all(prefixes.join("own")).unwrap();
        core.remove("shared", true).await.unwrap();
        core.remove("own", true).await.unwrap();
        assert!(store.is_dir(), "the store's prefix stays");
        assert!(!prefixes.join("own").exists(), "Universe's own goes to the trash");
    }

    #[tokio::test]
    async fn a_purge_keeps_a_prefix_another_library_game_shares() {
        let dir = fake_source("");
        let prefixes = dir.path().join("prefixes");
        std::fs::write(dir.path().join("config/config.toml"), format!("[paths]\nprefixes_root = \"{}\"\n[modules]\nenabled = []\n", prefixes.display()))
            .unwrap();
        let both = prefixes.join("kh");
        std::fs::create_dir_all(&both).unwrap();
        for title in ["One", "Two"] {
            let mut g = Game::new(title);
            g.launch.prefix = both.to_string_lossy().into();
            g.save().unwrap();
        }
        let core = open().await;
        assert!(matches!(core.remove("one", true).await, Err(Error::Invalid(_))));
        assert!(both.is_dir(), "the shared prefix stays");
        assert!(core.list().await.iter().any(|g| g["id"] == "one"), "a refused purge removes nothing");
        core.remove("one", false).await.unwrap();
        core.remove("two", true).await.unwrap();
        assert!(!both.exists(), "a removed game no longer holds it");
    }

    #[tokio::test]
    async fn an_uninstall_goes_through_a_store_that_does_them_and_trashes_the_folder_otherwise() {
        let dir = fake_source("");
        let (one, two, asked) = (dir.path().join("g/One"), dir.path().join("g/Two"), dir.path().join("asked"));
        for d in [&one, &two] {
            std::fs::create_dir_all(d).unwrap();
        }
        let script = format!(
            r#"scan) echo '{{"event":"game","id":"1","title":"One","owned":true,"installed":true,"dir":"{}","exe":"o.exe"}}'; echo '{{"event":"game","id":"2","title":"Two","owned":true,"installed":true,"dir":"{}","exe":"t.exe"}}' ;;
uninstall) echo '{{"event":"window","class":"steam","title":""}}'; echo "$2" >> '{}' ;;"#,
            one.display(),
            two.display(),
            asked.display()
        );
        std::fs::write(dir.path().join("sources/fake/run"), format!("#!/bin/sh\ncase \"$1\" in\n{script}\nesac\necho '{{\"event\":\"done\"}}'\n")).unwrap();
        let manifest = dir.path().join("sources/fake/source.toml");
        std::fs::write(&manifest, "api = 2\nid = \"fake\"\nname = \"Fake\"\nexe = \"run\"\ncapabilities = [\"uninstall\"]\n").unwrap();
        let core = open().await;
        assert_eq!(core.source_scan("fake", None).await.unwrap().len(), 2);
        assert_eq!(core.uninstall_via("one").await.unwrap().as_deref(), Some("Fake"));
        core.uninstall("one").await.unwrap();
        assert_eq!(std::fs::read_to_string(&asked).unwrap(), "1\n", "the store was asked");
        assert!(one.is_dir(), "the store removes its own files");
        let g = core.get("one").await.unwrap().game;
        assert_eq!((g.source.dir.as_str(), g.launch.exe.as_str()), ("", ""), "not installed any more");
        std::fs::write(&manifest, "api = 2\nid = \"fake\"\nname = \"Fake\"\nexe = \"run\"\n").unwrap();
        let three = dir.path().join("g/Three");
        let bin = three.join("Binaries/Win32");
        std::fs::create_dir_all(&bin).unwrap();
        std::fs::write(three.join("goggame-3.info"), r#"{"gameId":"3","rootGameId":"3","name":"Three"}"#).unwrap();
        let mut imported = Game::new("Three");
        imported.source.kind = "lutris".into();
        imported.source.dir = bin.to_string_lossy().into();
        imported.launch.exe = bin.join("three.exe").to_string_lossy().into();
        imported.extra.insert("lutris".into(), toml::Value::Table(toml::Table::from_iter([("slug".to_string(), toml::Value::from("three"))])));
        imported.save().unwrap();
        let core = open().await;
        assert_eq!(core.uninstall_via("two").await.unwrap(), None);
        core.uninstall("two").await.unwrap();
        assert!(!two.exists(), "without the capability the folder goes to the trash");
        assert_eq!(std::fs::read_to_string(&asked).unwrap(), "1\n");
        core.uninstall("three").await.unwrap();
        assert!(!three.exists(), "an old Lutris import's install is its GOG folder, not its exe's");
    }

    #[tokio::test]
    async fn a_failing_source_leaves_the_others_scanned_and_listed() {
        let dir = fake_source(
            r#"scan) echo '{"event":"game","id":"1","title":"Old","owned":true,"installed":true,"dir":"/g/Old","exe":"old.exe"}' ;;
update) echo '{"event":"update","id":"1","title":"Old","local_build":"1","remote_build":"2","version":"2","date":""}'; echo '{"event":"update","id":"2","title":"Current","local_build":"2","remote_build":"2","version":"2","date":"","current":true}'; echo '{"event":"update","id":"3","title":"Unowned","local_build":"1","remote_build":"2","version":"2","date":"","skipped":"not owned"}'; echo '{"event":"update","id":"4","title":"Reuploaded","local_build":"upload 7","remote_build":"upload 7","version":"","date":""}' ;;"#,
        );
        let bad = dir.path().join("sources/bad");
        std::fs::create_dir_all(&bad).unwrap();
        std::fs::write(bad.join("source.toml"), "api = 2\nid = \"bad\"\nexe = \"run\"\n").unwrap();
        std::fs::write(bad.join("run"), "#!/bin/sh\necho 'store down' >&2\nexit 1\n").unwrap();
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(bad.join("run"), std::fs::Permissions::from_mode(0o755)).unwrap();
        std::fs::write(dir.path().join("config/config.toml"), "[modules]\nenabled = []\n[sources]\nenabled = [\"bad\", \"fake\"]\n").unwrap();
        let core = open().await;
        assert_eq!(core.source_scan("", None).await.unwrap().len(), 1, "the failing store is skipped");
        assert!(core.source_scan("bad", None).await.unwrap_err().to_string().contains("store down"), "named, its failure is the answer");
        let updates = core.source_updates().await.unwrap();
        assert_eq!(
            updates.iter().map(|u| (u["id"].as_str(), u["source"].as_str())).collect::<Vec<_>>(),
            [(Some("1"), Some("fake")), (Some("4"), Some("fake"))],
            "a current or skipped row is none; one with equal build labels still is"
        );
    }

    #[tokio::test]
    async fn achievements_come_from_the_source_once_and_a_session_unlock_outlives_a_refresh() {
        let _dir = fake_source(
            r#"scan) echo '{"event":"game","id":"1","title":"Old","owned":true,"installed":true,"dir":"/g/Old","exe":"old.exe"}' ;;
achievements) [ "$2" = 1 ] || exit 3; echo "$2" >> "$SOURCE_DATA_DIR/asked"; echo '{"event":"achievement","key":"a","name":"A","unlocked_at":"2024-05-01T20:11:04+0000","rarity":3.5}'; echo '{"event":"achievement","key":"b","name":"B","hidden":true}'; echo '{"event":"achievement","name":"no key"}' ;;"#,
        );
        let toml = PathBuf::from(std::env::var_os("UNIVERSE_SOURCES_PATH").unwrap()).join("fake/source.toml");
        let text = std::fs::read_to_string(&toml).unwrap();
        std::fs::write(&toml, format!("{text}capabilities = [\"achievements\"]\n")).unwrap();
        let core = open().await;
        core.source_scan("fake", None).await.unwrap();
        assert_eq!(core.get("old").await.unwrap().to_json()["achievements"], serde_json::json!({"total": 0, "unlocked": 0}));
        let asked = || std::fs::read_to_string(paths::sources_data_dir("fake").join("asked")).unwrap_or_default().lines().count();

        let list = core.achievements("old", false).await.unwrap();
        assert_eq!((list["total"].as_u64(), list["unlocked"].as_u64(), list["source"].as_str()), (Some(2), Some(1), Some("fake")), "a keyless one is dropped");
        assert_eq!(list["items"][0]["unlocked_at"], "2024-05-01T20:11:04+00:00");
        assert_eq!((list["items"][0]["rarity"].as_f64(), list["items"][1]["hidden"].as_bool()), (Some(3.5), Some(true)));
        assert_eq!(core.get("old").await.unwrap().to_json()["achievements"], serde_json::json!({"total": 2, "unlocked": 1}));
        core.achievements("old", false).await.unwrap();
        assert_eq!(asked(), 1, "the cache answers");

        let b = serde_json::json!({"key": "b", "name": "B", "unlocked_at": "2026-09-24T20:30:00+02:00"});
        assert!(core.achievement_unlocked("old", b.clone()).await.unwrap());
        assert!(!core.achievement_unlocked("old", b).await.unwrap(), "once");
        assert!(core.achievement_unlocked("old", serde_json::json!({"name": "x"})).await.is_err());
        assert_eq!(core.get("old").await.unwrap().to_json()["achievements"]["unlocked"], 2);

        let list = core.achievements("old", true).await.unwrap();
        assert_eq!(asked(), 2);
        assert_eq!(list["items"][1]["unlocked_at"], "2026-09-24T20:30:00+02:00", "the store has not synced it yet");
    }

    #[tokio::test]
    async fn cloud_saves_ask_the_games_source_with_its_settings_and_its_hook_environment() {
        let _dir = fake_source(
            r#"scan) echo '{"event":"game","id":"1","title":"Old","owned":true,"installed":true,"dir":"/g/Old","exe":"old.exe"}' ;;
cloud-saves) [ "$2" = 1 ] || exit 3
  case "$SOURCE_SETTINGS_JSON" in *'"cloud_saves":true'*) on=true ;; *) on=false ;; esac
  case "$UNIVERSE_GAME_JSON" in *'"id":"old"'*) ;; *) exit 4 ;; esac
  echo "{\"event\":\"cloud\",\"enabled\":$on,\"state\":\"$3\",\"message\":\"$GAME_ID\",\"at\":\"\",\"locations\":[]}" ;;"#,
        );
        let toml = PathBuf::from(std::env::var_os("UNIVERSE_SOURCES_PATH").unwrap()).join("fake/source.toml");
        let text = std::fs::read_to_string(&toml).unwrap();
        let setting = "[[settings]]\nkey = \"cloud_saves\"\ntype = \"bool\"\ndefault = false\nscope = \"game\"\n";
        std::fs::write(&toml, format!("{text}capabilities = [\"cloud-saves\"]\n{setting}")).unwrap();
        let core = open().await;
        core.source_scan("fake", None).await.unwrap();

        let data = core.game_data("old").await.unwrap();
        assert_eq!(data["saves"]["cloud"], serde_json::json!({"enabled": false, "state": "status", "message": "old", "at": "", "locations": []}));
        core.set_source_setting("fake", "old", "cloud_saves", "true").await.unwrap();
        let cloud = core.saves_cloud("old", "keep-cloud").await.unwrap();
        assert_eq!((cloud["enabled"].as_bool(), cloud["state"].as_str()), (Some(true), Some("keep-cloud")), "the game's own setting");
        assert!(matches!(core.saves_cloud("old", "sideways").await, Err(Error::Invalid(_))));
    }

    #[tokio::test]
    async fn a_game_whose_source_lists_no_achievements_says_so() {
        let _dir = fake_source(r#"scan) echo '{"event":"game","id":"1","title":"Old","owned":true,"installed":true,"dir":"/g/Old","exe":"old.exe"}' ;;"#);
        let core = open().await;
        core.source_scan("fake", None).await.unwrap();
        assert!(matches!(core.achievements("old", false).await, Err(Error::Unavailable(_))));
        core.achievement_unlocked("old", serde_json::json!({"key": "k"})).await.unwrap();
        assert_eq!(core.achievements("old", false).await.unwrap()["unlocked"], 1, "a cache stands on its own");
        assert!(matches!(core.achievements("old", true).await, Err(Error::Unavailable(_))), "a refresh has nowhere to go");
        assert!(matches!(core.achievements_replay("old", None).await, Err(Error::Invalid(_))), "no game running, no one to show it");
    }

    /// `journal_sandbox`'s game, with a `trophies` module whose `achievements` hook runs `body`.
    fn provider_sandbox(body: &str) -> crate::paths::TestEnv {
        use std::os::unix::fs::PermissionsExt;
        let dir = journal_sandbox("stub");
        std::fs::write(dir.path().join("config/config.toml"), "[modules]\nenabled = [\"trophies\"]\n[sources]\nenabled = []\n").unwrap();
        let m = dir.path().join("modules/trophies");
        std::fs::create_dir_all(m.join("bin")).unwrap();
        std::fs::write(m.join("module.toml"), "api = 2\nid = \"trophies\"\nname = \"Trophies\"\n[hooks]\nachievements = \"bin/list\"\n").unwrap();
        std::fs::write(m.join("bin/list"), format!("#!/bin/sh\n{body}\n")).unwrap();
        std::fs::set_permissions(m.join("bin/list"), std::fs::Permissions::from_mode(0o755)).unwrap();
        dir
    }

    #[tokio::test]
    async fn a_module_lists_the_achievements_of_a_game_no_store_has_with_their_grades() {
        let _dir = provider_sandbox(
            r#"echo "{\"key\":\"1\",\"name\":\"$GAME_TITLE\",\"grade\":\"Platinum\",\"hardcore\":true,\"unlocked_at\":\"2026-10-01T12:00:00+0000\"}"
echo '{"event":"achievement","key":"2","name":"Two","grade":"bronze"}'
echo '{"event":"achievement","key":"3","name":"Three","grade":"diamond"}'
echo '{"event":"achievement","name":"no key"}'
echo 'not json'"#,
        );
        let core = open().await;
        let list = core.achievements("sample", false).await.unwrap();
        assert_eq!((list["source"].as_str(), list["total"].as_u64(), list["unlocked"].as_u64()), (Some("trophies"), Some(3), Some(1)));
        let grades: Vec<_> = list["items"].as_array().unwrap().iter().map(|a| a["grade"].as_str().map(String::from)).collect();
        assert_eq!(grades, [Some("platinum".into()), Some("bronze".into()), None], "a grade is one of four, any case; another reads as none");
        assert_eq!(list["items"][0]["name"], "Sample", "the hook runs as a game's hook does");
        let hardcore: Vec<_> = list["items"].as_array().unwrap().iter().map(|a| a["hardcore"].as_bool()).collect();
        assert_eq!(hardcore, [Some(true), Some(false), Some(false)], "hardcore is the provider's word, false when it says nothing");
        assert_eq!(list["items"][0]["unlocked_at"], "2026-10-01T12:00:00+00:00");
        assert_eq!(core.get("sample").await.unwrap().to_json()["achievements"], serde_json::json!({"total": 3, "unlocked": 1}));
    }

    #[tokio::test]
    async fn a_session_ends_with_the_providers_list_filed_and_a_failing_provider_keeps_the_old_one() {
        let dir = provider_sandbox(r#"echo '{"key":"1","name":"One","unlocked_at":"2026-10-01T12:00:00+00:00"}'"#);
        let core = open().await;
        let r = core.get("sample").await.unwrap();
        core.refresh_provided_achievements(&r).await;
        assert_eq!(core.get("sample").await.unwrap().to_json()["achievements"], serde_json::json!({"total": 1, "unlocked": 1}), "filed without being asked");

        std::fs::write(dir.path().join("modules/trophies/bin/list"), "#!/bin/sh\necho 'no profile' >&2\nexit 1\n").unwrap();
        let err = core.achievements("sample", true).await.unwrap_err().to_string();
        assert!(err.contains("trophies: no profile"), "{err}");
        assert_eq!(core.achievements("sample", false).await.unwrap()["total"], 1, "the cache stands");
    }

    #[tokio::test]
    async fn a_game_the_module_does_not_serve_still_has_no_provider() {
        let dir = provider_sandbox("echo '{\"key\":\"1\"}'");
        std::fs::write(
            dir.path().join("modules/trophies/module.toml"),
            "api = 2\nid = \"trophies\"\n[applies]\nrunner_kinds = [\"emulator\"]\n[hooks]\nachievements = \"bin/list\"\n",
        )
        .unwrap();
        assert!(matches!(open().await.achievements("sample", false).await, Err(Error::Unavailable(_))));
    }

    #[tokio::test]
    async fn a_provider_naming_a_runner_serves_only_that_runners_games() {
        let dir = provider_sandbox("echo '{\"key\":\"1\"}'");
        let toml = dir.path().join("modules/trophies/module.toml");
        let ours = core_runner_of_sample().await;
        std::fs::write(&toml, format!("api = 2\nid = \"trophies\"\n[applies]\nrunners = [\"{ours}\"]\n[hooks]\nachievements = \"bin/list\"\n")).unwrap();
        assert_eq!(open().await.achievements("sample", false).await.unwrap()["total"], 1);
        std::fs::write(&toml, "api = 2\nid = \"trophies\"\n[applies]\nrunners = [\"rpcs3-not-this\"]\n[hooks]\nachievements = \"bin/list\"\n").unwrap();
        assert!(matches!(open().await.achievements("sample", true).await, Err(Error::Unavailable(_))));
    }

    async fn core_runner_of_sample() -> String {
        open().await.get("sample").await.unwrap().game.runner_id().to_string()
    }

    #[tokio::test]
    async fn a_module_serves_only_the_platforms_it_names() {
        let dir = provider_sandbox("echo '{\"key\":\"1\"}'");
        std::fs::write(
            dir.path().join("modules/trophies/module.toml"),
            "api = 2\nid = \"trophies\"\n[applies]\nplatforms = [\"Nintendo Wii\"]\n[hooks]\nachievements = \"bin/list\"\n",
        )
        .unwrap();
        let core = open().await;
        assert!(matches!(core.achievements("sample", false).await, Err(Error::Unavailable(_))), "the sample game has no platform");
        core.set("sample", "platform", "Nintendo Wii").await.unwrap();
        assert_eq!(core.achievements("sample", false).await.unwrap()["total"], 1);
    }

    #[tokio::test]
    async fn a_game_scope_source_setting_lands_in_game_toml() {
        let _dir = fake_source(r#"scan) echo '{"event":"game","id":"1","title":"Old","owned":true,"installed":true,"dir":"/g/Old","exe":"old.exe"}' ;;"#);
        let toml = PathBuf::from(std::env::var_os("UNIVERSE_SOURCES_PATH").unwrap()).join("fake/source.toml");
        let text = std::fs::read_to_string(&toml).unwrap();
        std::fs::write(
            &toml,
            format!("{text}[[settings]]\nkey = \"extras\"\ntype = \"bool\"\ndefault = true\nscope = \"game\"\n[[settings]]\nkey = \"region\"\ntype = \"string\"\ndefault = \"eu\"\n"),
        )
        .unwrap();
        let core = open().await;
        core.source_scan("fake", None).await.unwrap();
        core.set_source_setting("fake", "old", "extras", "false").await.unwrap();
        assert!(core.set_source_setting("fake", "old", "region", "us").await.is_err(), "a global key stays global");
        assert!(core.set_source_setting("fake", "old", "extras", "maybe").await.is_err());
        assert_eq!(core.source_settings("fake", "old").await.unwrap()["extras"], false);
        assert_eq!(core.source_settings("fake", "").await.unwrap()["extras"], true);
        assert!(std::fs::read_to_string(core.get("old").await.unwrap().game.toml_path()).unwrap().contains("[sources.fake]"));
        core.set("old", "sources.fake.extras", "true").await.unwrap();
        assert_eq!(core.source_settings("fake", "old").await.unwrap()["extras"], true);
        assert!(core.set("old", "sources.fake.region", "us").await.is_err());
    }

    #[test]
    fn titles_from_files() {
        assert_eq!(title_of(Path::new("/g/F-Zero GX.iso")), "F-Zero GX");
        assert_eq!(title_of(Path::new("/s/SUPER MARIO ODYSSEY v1.0.3 Eur SuperXCi - CLC.xci")), "SUPER MARIO ODYSSEY Eur SuperXCi - CLC");
        assert_eq!(
            title_of(Path::new("/s/Super Mario 3D World and Bowsers Fury V1.1.0 Eur SuperXCi - CLC.xci")),
            "Super Mario 3D World and Bowsers Fury Eur SuperXCi - CLC"
        );
        assert_eq!(title_of(Path::new("/r/Pokemon - HeartGold Version (USA) [rev 1].nds")), "Pokemon - HeartGold Version");
        assert_eq!(title_of(Path::new("/r/mario_kart_wii.wbfs")), "mario kart wii");
    }
}
