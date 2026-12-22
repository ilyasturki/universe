//! A question about a game, answered by the module declaring the `ask` hook (docs/api.md, Assistant).
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;
use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tokio::sync::{mpsc, watch};
use tokio::task::JoinHandle;
use tokio::time::Instant;

use crate::config::Config;
use crate::core::{blocking, Core};
use crate::game::Game;
use crate::library::Resolved;
use crate::modules::{self, Hooker};
use crate::session::Current;
use crate::{paths, saves, Error, Result};

const HOOK: &str = "ask";
const JOURNAL_ENTRIES: usize = 3;
const ACHIEVEMENTS: usize = 10;
const SAVE_BYTES: usize = 48 * 1024;
/// From the press: a first look for a game's saves can fetch ludusavi's manifest, and the question goes without them rather than wait.
const SAVES_WAIT: Duration = Duration::from_secs(3);
const LOCATED_FOR: Duration = Duration::from_secs(10 * 60);
const PICTURE_WAIT: Duration = Duration::from_secs(3);
/// What a prepared question still waits for once it is put.
const GRACE: Duration = Duration::from_millis(500);
/// A press let go before this asks nothing (the UI's `TAP_MS`): the provider's program is not started for it.
const TAP: Duration = Duration::from_millis(300);
/// Its hook's timeout runs from the press.
const PREPARED_FOR: Duration = Duration::from_secs(60);

#[derive(Debug, Clone, Default)]
pub struct Ask {
    pub question: String,
    /// The picture to send, `""` for none; `None` takes it now when the game is the one running.
    pub picture: Option<String>,
    pub dry_run: bool,
    /// The caller's own count of its questions, from 1: what `ask_cancel` names, even before the question gets here. 0 for none.
    pub number: u64,
}

#[derive(Default)]
pub(crate) struct Asking {
    under_way: Option<(u64, Arc<AtomicBool>)>,
    /// Every question numbered up to this one is called off.
    called_off: u64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Turn {
    pub question: String,
    pub answer: String,
    pub sources: Vec<Value>,
    pub asked_at: String,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct History {
    session: String,
    turns: Vec<Turn>,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct Ready {
    pub on: bool,
    pub available: bool,
    pub module: String,
}

fn folder() -> PathBuf {
    paths::state_home().join("ask")
}

fn history_file() -> PathBuf {
    folder().join("history.json")
}

/// What a question holds while it is asked, a picture included: in memory, one directory each, named after the `owner` that asks.
fn desks() -> PathBuf {
    paths::runtime_dir().join("ask")
}

fn private(dir: &Path) -> Result<()> {
    std::fs::DirBuilder::new().recursive(true).mode(0o700).create(dir)?;
    Ok(std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))?)
}

/// A pid and its start time, which a pid used again does not share; `None` once the process is gone. The pid ends at a dash: older versions sweep by it.
fn owner(pid: &str) -> Option<String> {
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
    Some(format!("{pid}-{}", stat.rsplit(')').next()?.split_whitespace().nth(19)?))
}

fn own_desk(name: String) -> PathBuf {
    static SELF: std::sync::LazyLock<String> = std::sync::LazyLock::new(|| {
        let pid = std::process::id().to_string();
        owner(&pid).unwrap_or(pid)
    });
    desks().join(format!("{}-{name}", *SELF))
}

/// Removes what a killed process left.
pub(crate) fn sweep() {
    for e in std::fs::read_dir(desks()).into_iter().flatten().flatten() {
        let name = e.file_name().to_string_lossy().into_owned();
        let alive = owner(name.split('-').next().unwrap_or_default());
        if !alive.is_some_and(|o| name.starts_with(&format!("{o}-"))) {
            let _ = std::fs::remove_dir_all(e.path());
        }
    }
}

const PICTURES: &str = "picture";

fn picture_dir() -> PathBuf {
    static TAKEN: AtomicU32 = AtomicU32::new(0);
    own_desk(format!("{PICTURES}-{}", TAKEN.fetch_add(1, Ordering::Relaxed)))
}

/// Which of this process's own pictures it is, `None` for a file of the player's.
fn taken(picture: &Path) -> Option<u32> {
    let own = own_desk(format!("{PICTURES}-"));
    picture.parent()?.to_str()?.strip_prefix(own.to_str()?)?.parse().ok()
}

fn forget(picture: &str) {
    if let (Some(_), Some(dir)) = (taken(Path::new(picture)), Path::new(picture).parent()) {
        let _ = std::fs::remove_dir_all(dir);
    }
}

/// Those a failed question kept, for another try that never came.
fn forget_before(picture: &str) {
    let Some(kept) = taken(Path::new(picture)) else { return };
    for e in std::fs::read_dir(desks()).into_iter().flatten().flatten() {
        let older = e.path().join("picture.png");
        if taken(&older).is_some_and(|n| n < kept) {
            forget(&older.to_string_lossy());
        }
    }
}

fn turns_of(session: &str) -> Vec<Turn> {
    let history: History = std::fs::read(history_file()).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default();
    if history.session == session {
        history.turns
    } else {
        Vec::new()
    }
}

fn remember(session: &str, turn: Turn) -> Result<()> {
    let mut turns = turns_of(session);
    turns.push(turn);
    private(&folder())?;
    crate::game::atomic_write(&history_file(), &serde_json::to_vec_pretty(&History { session: session.into(), turns })?)
}

/// Where the saves of the game last played or asked about are: ludusavi takes a second to say it.
#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct Located {
    game: String,
    session: String,
    paths: Vec<String>,
    /// Kept to be told from a save written since.
    options: Vec<String>,
}

fn located_file() -> PathBuf {
    folder().join("saves.json")
}

/// For as long as the session lasts, else ten minutes.
fn located(id: &str, session: &str) -> Option<Vec<String>> {
    let since = std::fs::metadata(located_file()).ok()?.modified().ok()?;
    let seen: Located = serde_json::from_slice(&std::fs::read(located_file()).ok()?).ok()?;
    let holds = if session.is_empty() { since.elapsed().is_ok_and(|age| age < LOCATED_FOR) } else { seen.session == session };
    (seen.game == id && holds).then(|| with_new_slots(seen, since))
}

/// A game can write each save to a file of its own: those beside the known ones, of the same kind, written since they were looked for.
fn with_new_slots(seen: Located, since: std::time::SystemTime) -> Vec<String> {
    let kinds: std::collections::HashSet<_> = seen.paths.iter().map(Path::new).filter_map(|p| Some((p.parent()?, p.extension()))).collect();
    let mut paths = seen.paths.clone();
    for (dir, kind) in kinds {
        for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
            let path = e.path();
            let new = path.extension() == kind && e.metadata().is_ok_and(|m| m.is_file() && m.modified().is_ok_and(|at| at >= since));
            let path = path.to_string_lossy().into_owned();
            if new && !seen.paths.contains(&path) && !seen.options.contains(&path) {
                paths.push(path);
            }
        }
    }
    paths
}

/// `ASK_DIR`, removed once dropped.
struct Desk(PathBuf);

impl Desk {
    fn lay() -> Result<Desk> {
        static ASKED: AtomicU32 = AtomicU32::new(0);
        let dir = own_desk(ASKED.fetch_add(1, Ordering::Relaxed).to_string());
        let _ = std::fs::remove_dir_all(&dir);
        private(&dir)?;
        Ok(Desk(dir))
    }
}

impl Drop for Desk {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

#[derive(Default)]
struct Saves {
    read: Vec<Value>,
    /// The last one written, when there are some and none reads as text.
    unread: Option<Value>,
}

/// The module at work before it has the question, and what goes with it being looked for.
pub(crate) struct Begun {
    game: String,
    at: Instant,
    called_off: Arc<AtomicBool>,
    hooker: Hooker,
    hook: JoinHandle<Result<modules::HookOutcome>>,
    lines: mpsc::UnboundedReceiver<String>,
    pack: PathBuf,
    saves: JoinHandle<Saves>,
    picture: Option<watch::Receiver<Option<String>>>,
}

impl Begun {
    fn drop_it(self) {
        self.called_off.store(true, Ordering::Relaxed);
        self.saves.abort();
        if let Some(path) = self.picture.and_then(|p| p.borrow().clone()) {
            forget(&path);
        }
    }
}

/// Written once the hook opens it: a pipe has no writer without a reader. Called off, it is not written at all.
async fn hand_over(pack: Vec<u8>, pipe: &Path, called_off: &AtomicBool) -> std::io::Result<()> {
    use tokio::io::AsyncWriteExt;
    let mut into = loop {
        match tokio::net::unix::pipe::OpenOptions::new().open_sender(pipe) {
            Err(e) if e.raw_os_error() == Some(libc::ENXIO) => tokio::time::sleep(Duration::from_millis(10)).await,
            opened => break opened?,
        }
    };
    if called_off.load(Ordering::Relaxed) {
        return Ok(());
    }
    into.write_all(&pack).await
}

fn error(kind: &str, message: &str) -> Value {
    json!({"event": "error", "kind": kind, "message": message, "retry_at": ""})
}

fn ends(event: &Value) -> bool {
    matches!(event["event"].as_str(), Some("done" | "error"))
}

fn game_part(r: &Resolved) -> Value {
    let mut game = json!({"id": r.game.id, "title": r.game.title});
    if r.game.release_year != 0 {
        game["year"] = json!(r.game.release_year);
    }
    for (key, value) in [("genres", &r.game.metadata.genres), ("developers", &r.game.metadata.developers)] {
        if !value.is_empty() {
            game[key] = json!(value);
        }
    }
    if !r.effective.platform.is_empty() {
        game["platform"] = json!(r.effective.platform);
    }
    game
}

fn play_part(r: &Resolved, running: Option<&Current>) -> Option<Value> {
    let mut play = json!({});
    if !r.sessions.is_empty() {
        play = json!({
            "total_s": r.sessions.iter().map(|s| s.duration_s).sum::<u64>(),
            "first_played": r.sessions.iter().map(|s| s.started_at.as_str()).filter(|s| !s.is_empty()).min(),
            "last_played": r.sessions.iter().map(|s| s.ended_at.as_str()).max(),
        });
        // An imported row holds the time of many sessions, their number unknown.
        if r.sessions.iter().all(|s| s.source != "import-lutris") {
            play["sessions"] = json!(r.sessions.len());
        }
    }
    if let Some(c) = running {
        play["session_started_at"] = json!(c.started_at);
        if let Ok(started) = chrono::DateTime::parse_from_rfc3339(&c.started_at) {
            play["session_s"] = json!((chrono::Utc::now() - started.to_utc()).num_seconds().max(0));
        }
    }
    play.as_object().is_some_and(|p| !p.is_empty()).then_some(play)
}

fn journal_part(r: &Resolved) -> Option<Value> {
    let mut entries = crate::journal::read_all(&r.game.journal_dir()).unwrap_or_default();
    entries.retain(|e| e.state == "written");
    crate::journal::fill_timing(&mut entries, &crate::journal::sessions_by_id(&r.sessions));
    entries.sort_by(|a, b| a.session.cmp(&b.session));
    let last = &entries[entries.len().saturating_sub(JOURNAL_ENTRIES)..];
    let told: Vec<Value> =
        last.iter().map(|e| json!({"started_at": e.started_at, "title": e.title, "text": e.paragraphs.join("\n\n"), "next_up": e.next_up})).collect();
    (!told.is_empty()).then(|| json!(told))
}

fn achievements_part(r: &Resolved) -> Option<Value> {
    let items = crate::achievements::read(&crate::achievements::path(&r.game))?.items;
    let (mut earned, mut locked): (Vec<_>, Vec<_>) = items.iter().partition(|a| !a.unlocked_at.is_empty());
    if items.is_empty() {
        return None;
    }
    let unlocked = earned.len();
    earned.sort_by(|a, b| b.unlocked_at.cmp(&a.unlocked_at));
    locked.sort_by(|a, b| b.rarity.unwrap_or(-1.0).total_cmp(&a.rarity.unwrap_or(-1.0)));
    let earned: Vec<Value> =
        earned.iter().take(ACHIEVEMENTS).map(|a| json!({"name": a.name, "description": a.description, "unlocked_at": a.unlocked_at})).collect();
    let next: Vec<Value> = locked
        .iter()
        .take(ACHIEVEMENTS)
        .map(|a| {
            let mut row = json!({"name": a.name, "rarity": a.rarity});
            if !a.hidden && !a.description.is_empty() {
                row["description"] = json!(a.description);
            }
            row
        })
        .collect();
    Some(json!({"total": items.len(), "unlocked": unlocked, "earned": earned, "next": next}))
}

/// `None` for bytes that are no text a model could read: a binary save, one encoded as a single run of letters, an account's id.
fn readable(bytes: &[u8], room: usize) -> Option<(String, bool)> {
    let head = &bytes[..bytes.len().min(room)];
    let text = match std::str::from_utf8(head) {
        Ok(text) => text,
        // Cut in the middle of a character.
        Err(e) if e.error_len().is_none() && head.len() < bytes.len() => std::str::from_utf8(&head[..e.valid_up_to()]).ok()?,
        Err(_) => return None,
    };
    let text = text.trim_start_matches('\u{feff}').trim();
    let encoded =
        text.len() > 256 && text.chars().filter(|c| !c.is_alphanumeric() && !matches!(c, '+' | '/' | '=' | '-' | '_')).count() * 50 < text.chars().count();
    let binary = text.chars().any(|c| c.is_control() && !c.is_whitespace());
    (!text.is_empty() && !encoded && !binary).then(|| (text.to_string(), head.len() < bytes.len()))
}

fn read_saves(paths: &[String]) -> Saves {
    use std::io::Read;
    let mut dated: Vec<(std::time::SystemTime, &str)> = paths
        .iter()
        .filter_map(|p| {
            let meta = std::fs::metadata(p).ok().filter(|m| m.is_file())?;
            Some((meta.modified().ok()?, p.as_str()))
        })
        .collect();
    dated.sort_by(|a, b| b.cmp(a));
    // One of each file name: the slots beside the last one written tell older states of the same game.
    let mut names = std::collections::HashSet::new();
    dated.retain(|&(_, path)| names.insert(path.rsplit('/').next().unwrap_or(path)));
    let told = |modified: std::time::SystemTime, path: &str| {
        let modified: chrono::DateTime<chrono::Local> = modified.into();
        json!({"path": path, "modified_at": modified.to_rfc3339_opts(chrono::SecondsFormat::Secs, false)})
    };
    let last = dated.first().map(|&(modified, path)| told(modified, path));
    let (mut out, mut room) = (Vec::new(), SAVE_BYTES);
    for (modified, path) in dated {
        let mut bytes = Vec::new();
        let read = std::fs::File::open(path).and_then(|f| f.take(room as u64 + 1).read_to_end(&mut bytes));
        let Some((text, cut)) = read.ok().and_then(|_| readable(&bytes, room)) else { continue };
        room -= text.len().min(room);
        let mut save = told(modified, path);
        save["text"] = json!(text);
        save["cut"] = json!(cut);
        out.push(save);
        if room == 0 {
            break;
        }
    }
    Saves { unread: last.filter(|_| out.is_empty()), read: out }
}

/// The game's own gamescope's display, which the desktop around it cannot picture alone: `universe splash` wrote it for the overlay.
fn own_gamescope(c: &Current) -> Option<Vec<(String, String)>> {
    let text = std::fs::read_to_string(crate::session::display_file(&c.session_id)).ok()?;
    Some(text.lines().filter_map(|l| l.split_once('=')).map(|(k, v)| (k.to_string(), v.to_string())).collect())
}

fn held(path: &Path) -> bool {
    std::fs::metadata(path).is_ok_and(|m| m.len() > 0)
}

/// The program's own exit says little: what counts is the picture at `path`.
async fn pictured_by(cmd: &mut tokio::process::Command, path: &Path) -> bool {
    let quiet = std::process::Stdio::null;
    let run = crate::dies_with_parent(cmd).stdin(quiet()).stdout(quiet()).stderr(quiet()).kill_on_drop(true).status();
    tokio::time::timeout(PICTURE_WAIT, run).await.is_ok_and(|s| s.is_ok_and(|s| s.success())) && held(path)
}

impl Core {
    /// Looks, as the game of `id` starts, for where its saves are: a question then only has to read them. How many files; none without a module to answer.
    pub async fn ask_locate(&self, id: &str) -> Result<usize> {
        let r = self.get(id).await?;
        let cfg = self.config.read().await.clone();
        if self.modules_with_hook(&cfg, Some(&r.game), HOOK).await.is_empty() {
            return Ok(0);
        }
        let session = self.ask_session(id).await;
        Ok(find_saves(&r.game, &cfg, &session).await?.len())
    }

    /// The session `id` is played in, `""` when it is not the game running.
    async fn ask_session(&self, id: &str) -> String {
        self.current().await.filter(|c| c.id == id).map(|c| c.session_id).unwrap_or_default()
    }

    /// Starts, at the press, all that a question of `id` needs but its words, and returns the picture of the game at that moment, `""` without one.
    /// The next `ask` takes it over; `ask_drop` puts it away.
    pub async fn ask_prepare(&self, id: &str) -> Result<String> {
        let r = self.get(id).await?;
        let (tell, picture) = watch::channel(None);
        let begin = async {
            let begun = self.begin_ask(&r, Arc::default(), false, TAP).await?;
            if let Ok(begun) = begun {
                let before = self.prepared.lock().unwrap().replace(Begun { picture: Some(picture), ..begun });
                if let Some(before) = before {
                    before.drop_it();
                }
            }
            Ok::<_, Error>(())
        };
        let (begun, taken) = tokio::join!(begin, self.ask_picture());
        let path = taken.inspect_err(|e| tracing::warn!("ask: no picture: {e}")).unwrap_or_default();
        if begun.is_err() || tell.send(Some(path.clone())).is_err() {
            forget(&path);
            return begun.map(|()| String::new());
        }
        Ok(path)
    }

    /// False when nothing was prepared.
    pub fn ask_drop(&self) -> bool {
        self.prepared.lock().unwrap().take().map(Begun::drop_it).is_some()
    }

    /// The running game as it is now, never among the player's screenshots: gone once the question it goes with is answered.
    async fn ask_picture(&self) -> Result<String> {
        let Some(c) = self.current().await else { return Err(Error::Unavailable("no game is running".into())) };
        let dir = picture_dir();
        private(&dir)?;
        let path = dir.join("picture.png");
        let taken = async {
            self.picture_into(&c, &path).await?;
            Ok(std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?)
        };
        let taken: Result<()> = taken.await;
        if let Err(e) = taken {
            forget(&path.to_string_lossy());
            return Err(e);
        }
        Ok(path.to_string_lossy().into_owned())
    }

    async fn picture_into(&self, c: &Current, path: &Path) -> Result<()> {
        if self.nest().is_some() {
            let into = path.to_path_buf();
            let framed = blocking(move || crate::nest::Nest::open()?.frame(&into, crate::nest::Shot::BasePlane, PICTURE_WAIT, || {})).await?;
            return framed.map(drop).ok_or_else(|| Error::Unavailable("gamescope painted no frame".into()));
        }
        if let Some(display) = own_gamescope(c) {
            if pictured_by(tokio::process::Command::new(paths::self_exe()).arg("nest-shot").arg(path).envs(display), path).await {
                return Ok(());
            }
        }
        // Without its window the desktop's grab would be the whole screen, whatever else is on it.
        let window = self.session_window().await?.ok_or_else(|| Error::Unavailable("the game has no window yet".into()))?;
        if !window.focused {
            return Err(Error::Unavailable("another window is in front of the game".into()));
        }
        let profile = self.desktop().await;
        if !crate::desktop::grabs_alone(profile, &window).await {
            return Err(Error::Unavailable("the desktop cannot picture the game's window alone".into()));
        }
        crate::desktop::screenshot(profile, path, &c.screen, true, false, || {}).await.map_err(Error::Unavailable)
    }

    /// The questions answered in the running play session, oldest first; none when `id` is not the game running.
    pub async fn ask_history(&self, id: &str) -> Result<Vec<Turn>> {
        self.get(id).await?;
        Ok(self.current().await.filter(|c| c.id == id).map(|c| turns_of(&c.session_id)).unwrap_or_default())
    }

    pub async fn ask_ready(&self) -> Ready {
        let modules = self.modules.read().await;
        let answering = |m: &&modules::Module| m.hook(HOOK).is_some();
        let m = modules.iter().filter(answering).find(|m| m.active()).or_else(|| modules.iter().find(answering));
        m.map(|m| Ready { on: m.enabled, available: m.available, module: m.id().into() }).unwrap_or_default()
    }

    /// Calls off the question numbered `number` and any before it, one still on its way here included; 0, the one being answered.
    /// False when none is being answered.
    pub fn ask_cancel(&self, number: u64) -> bool {
        let mut asking = self.asking.lock().unwrap();
        asking.called_off = asking.called_off.max(number);
        let named = asking.under_way.take_if(|(n, _)| number == 0 || *n <= number);
        named.is_some_and(|(_, flag)| !flag.swap(true, Ordering::Relaxed))
    }

    /// Hands each event over as it comes and returns the last, a `done` or an `error`. A question still being answered is called off.
    pub async fn ask(&self, id: &str, ask: &Ask, on_event: &mut (dyn FnMut(&Value) + Send)) -> Result<Value> {
        let question = ask.question.trim();
        if question.is_empty() {
            return Err(Error::Invalid("ask: an empty question".into()));
        }
        self.ask_cancel(0);
        let prepared = if ask.dry_run { None } else { self.prepared.lock().unwrap().take() };
        let begun = prepared.and_then(|p| {
            if p.game == id && p.at.elapsed() < PREPARED_FOR {
                return Some(p);
            }
            p.drop_it();
            None
        });
        // Before the first wait: a call off reaches the question from the moment it is put.
        let called_off = begun.as_ref().map(|b| b.called_off.clone()).unwrap_or_default();
        {
            let mut asking = self.asking.lock().unwrap();
            if ask.number != 0 && ask.number <= asking.called_off {
                called_off.store(true, Ordering::Relaxed);
            }
            asking.under_way = Some((ask.number, called_off.clone()));
        }
        let answered = self.put_to(id, question, ask, begun, &called_off, on_event).await;
        self.asking.lock().unwrap().under_way.take_if(|(_, flag)| Arc::ptr_eq(flag, &called_off));
        answered
    }

    async fn put_to(
        &self,
        id: &str,
        question: &str,
        ask: &Ask,
        begun: Option<Begun>,
        called_off: &Arc<AtomicBool>,
        on_event: &mut (dyn FnMut(&Value) + Send),
    ) -> Result<Value> {
        let r = self.get(id).await?;
        let mut last = None;
        let mut hand_over = |event: &Value| {
            if last.is_none() {
                on_event(event);
                last = ends(event).then(|| event.clone());
            }
        };
        let mut picture = String::new();
        let ran = self.put(&r, question, ask, begun, &mut picture, called_off, &mut hand_over).await;
        if let Some(last) = last {
            if last["event"] == "done" && !ask.dry_run {
                forget(&picture);
            }
            return Ok(last);
        }
        let event = match ran {
            _ if called_off.load(Ordering::Relaxed) => error("cancelled", "called off"),
            Ok(event) => event,
            Err(e) => error("failed", e.message()),
        };
        on_event(&event);
        Ok(event)
    }

    /// The module started `after` this long and the saves looked for; the event that ends the question when none can answer.
    async fn begin_ask(&self, r: &Resolved, called_off: Arc<AtomicBool>, dry_run: bool, after: Duration) -> Result<std::result::Result<Begun, Value>> {
        let cfg = self.config.read().await.clone();
        let Some(module) = self.modules_with_hook(&cfg, Some(&r.game), HOOK).await.into_iter().next() else {
            let modules = self.modules.read().await;
            let lacking = modules.iter().find(|m| m.hook(HOOK).is_some() && m.enabled && !m.available);
            return Ok(Err(match lacking {
                Some(m) => error("setup", &format!("{}: {}", m.id(), m.unavailable())),
                None => error("off", "no module that answers questions is on"),
            }));
        };
        let desk = Desk::lay()?;
        let pack = desk.0.join("ask.json");
        rustix::fs::mknodat(rustix::fs::CWD, &pack, rustix::fs::FileType::Fifo, rustix::fs::Mode::from_raw_mode(0o600), 0).map_err(std::io::Error::from)?;
        let hooker = Hooker::Module(module);
        let mut env = self.module_env(&hooker, Some(&r.game), &cfg, &self.hook_env_base(r));
        env.set("ASK_FILE", pack.to_string_lossy().into_owned());
        env.set("ASK_DIR", desk.0.to_string_lossy().into_owned());
        env.set("ASK_DRY_RUN", if dry_run { "1" } else { "" });
        let (say, lines) = mpsc::unbounded_channel();
        let hook = tokio::spawn({
            let (hooker, called_off) = (hooker.clone(), called_off.clone());
            async move {
                let _desk = desk;
                tokio::select! {
                    biased;
                    () = crate::called_off(&called_off) => return Err(Error::Busy("called off".into())),
                    () = tokio::time::sleep(after) => {}
                }
                let on_line = |line: &str| {
                    let _ = say.send(line.to_string());
                };
                modules::run_lines_unless(&hooker, HOOK, &env, on_line, &called_off).await
            }
        });
        let session = self.ask_session(&r.game.id).await;
        let saves = tokio::spawn(saves_of(r.game.clone(), cfg, session));
        Ok(Ok(Begun { game: r.game.id.clone(), at: Instant::now(), called_off, hooker, hook, lines, pack, saves, picture: None }))
    }

    /// The event that ends a question its hook left without one.
    #[allow(clippy::too_many_arguments)]
    async fn put(
        &self,
        r: &Resolved,
        question: &str,
        ask: &Ask,
        begun: Option<Begun>,
        picture: &mut String,
        called_off: &Arc<AtomicBool>,
        on_event: &mut (dyn FnMut(&Value) + Send),
    ) -> Result<Value> {
        let patience = begun.as_ref().map_or(SAVES_WAIT, |b| SAVES_WAIT.saturating_sub(b.at.elapsed()).max(GRACE));
        let begun = match begun {
            Some(begun) => begun,
            None => match self.begin_ask(r, called_off.clone(), ask.dry_run, Duration::ZERO).await? {
                Ok(begun) => begun,
                Err(event) => return Ok(event),
            },
        };
        let Begun { at, hooker, hook, mut lines, pack: pipe, saves, picture: coming, .. } = begun;
        let running = self.current().await.filter(|c| c.id == r.game.id);
        let asked_at = chrono::Local::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, false);
        let gathered = async { tokio::join!(self.picture_of(ask, coming, running.as_ref()), tokio::time::timeout(patience, saves)) };
        tokio::pin!(gathered);
        let saves = loop {
            tokio::select! {
                biased;
                () = crate::called_off(called_off) => {
                    let _ = hook.await;
                    return Ok(error("cancelled", "called off"));
                }
                // One that cannot answer says so before it has the question: nothing is waited for.
                Some(line) = lines.recv() => {
                    if let Some(event) = serde_json::from_str::<Value>(&line).ok().filter(ends) {
                        return Ok(event);
                    }
                    tracing::debug!("{}:{HOOK}: {line}", hooker.id());
                }
                (shown, saves) = &mut gathered => {
                    *picture = shown;
                    let found = saves.inspect_err(|_| tracing::warn!("ask: the saves were not found within {patience:?}"));
                    break found.ok().and_then(|s| s.ok()).unwrap_or_default();
                }
            }
        };
        forget_before(picture);
        let history = running.as_ref().map(|c| turns_of(&c.session_id)).unwrap_or_default();
        let mut pack = json!({"question": question, "dry_run": ask.dry_run, "picture": picture, "game": game_part(r)});
        for (key, part) in [
            ("play", play_part(r, running.as_ref())),
            ("journal", journal_part(r)),
            ("achievements", achievements_part(r)),
            ("saves", (!saves.read.is_empty()).then(|| json!(saves.read))),
            ("unread_save", saves.unread),
            ("history", (!history.is_empty()).then(|| history.iter().map(|t| json!({"question": t.question, "answer": t.answer})).collect())),
        ] {
            if let Some(part) = part {
                pack[key] = part;
            }
        }
        let keep = |answer: String, sources: Vec<Value>| {
            if let Some(c) = running.as_ref().filter(|_| !ask.dry_run && !answer.is_empty()) {
                let turn = Turn { question: question.into(), answer, sources, asked_at: asked_at.clone() };
                if let Err(e) = remember(&c.session_id, turn) {
                    tracing::warn!("ask: the history was not written: {e}");
                }
            }
        };
        let (mut sources, mut written) = (Vec::new(), String::new());
        let mut on_line = |line: &str| {
            let Some(event) = serde_json::from_str::<Value>(line).ok().filter(|e| e["event"].is_string()) else {
                tracing::debug!("{}:{HOOK}: {line}", hooker.id());
                return;
            };
            match event["event"].as_str() {
                Some("sources") => sources = event["sources"].as_array().cloned().unwrap_or_default(),
                Some("delta") => written.push_str(event["text"].as_str().unwrap_or_default()),
                Some("done") => {
                    written.clear();
                    keep(event["text"].as_str().unwrap_or_default().to_string(), std::mem::take(&mut sources));
                }
                _ => {}
            }
            on_event(&event);
        };
        {
            let handed = hand_over(serde_json::to_vec(&pack)?, &pipe, called_off);
            tokio::pin!(handed);
            let mut waiting = true;
            loop {
                tokio::select! {
                    done = &mut handed, if waiting => {
                        waiting = false;
                        if let Err(e) = done {
                            tracing::debug!("ask: the module took no question: {e}");
                        }
                    }
                    line = lines.recv() => match line {
                        Some(line) => on_line(&line),
                        None => break,
                    }
                }
            }
        }
        // Cut short by the next question, which may lean on it.
        if called_off.load(Ordering::Relaxed) && !written.trim().is_empty() {
            keep(format!("{} …", written.trim_end()), sources);
        }
        match hook.await.map_err(|e| Error::Io(e.to_string()))? {
            Ok(out) => Ok(error("failed", out.stderr.trim().lines().last().unwrap_or("the module gave no answer"))),
            Err(_) if at.elapsed() >= hooker.timeout() => Ok(error("timeout", &format!("no answer within {} s", hooker.timeout().as_secs()))),
            Err(e) => Err(e),
        }
    }

    async fn picture_of(&self, ask: &Ask, coming: Option<watch::Receiver<Option<String>>>, running: Option<&Current>) -> String {
        match (&ask.picture, coming, running) {
            (Some(path), ..) if path.is_empty() || held(Path::new(path)) => path.clone(),
            (Some(path), ..) => {
                tracing::warn!("ask: no picture at {path}");
                String::new()
            }
            (None, Some(mut coming), _) => {
                let came = tokio::time::timeout(GRACE, coming.wait_for(Option::is_some)).await;
                came.ok().and_then(|path| path.ok()?.clone()).unwrap_or_default()
            }
            (None, None, None) => String::new(),
            (None, None, Some(_)) => self.ask_picture().await.inspect_err(|e| tracing::warn!("ask: no picture: {e}")).unwrap_or_default(),
        }
    }
}

async fn find_saves(game: &Game, cfg: &Config, session: &str) -> Result<Vec<String>> {
    // The one asked at the press takes what the one asked at the game's start is finding.
    static LOOKING: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
    let _alone = LOOKING.lock().await;
    if let Some(paths) = located(&game.id, session) {
        return Ok(paths);
    }
    let ask = saves::ask(game, cfg, false).await?;
    let all: Vec<String> = saves::locate(&ask, cfg, &game.id).await?.into_iter().map(|f| f.path).collect();
    let seen = Located { game: game.id.clone(), session: session.into(), ..Default::default() };
    blocking(move || {
        let paths = saves::without_options(&ask.name, all.clone());
        // Not made yet, they are looked for again at the next question.
        if !paths.is_empty() {
            let options = all.into_iter().filter(|p| !paths.contains(p)).collect();
            private(&folder())?;
            crate::game::atomic_write(&located_file(), &serde_json::to_vec(&Located { paths: paths.clone(), options, ..seen })?)?;
        }
        Ok(paths)
    })
    .await
}

/// Runs on past the question that did not wait for it: where they are is kept for the next one.
async fn saves_of(game: Game, cfg: Config, session: String) -> Saves {
    let read = async { blocking(find_saves(&game, &cfg, &session).await.map(|paths| move || Ok(read_saves(&paths)))?).await };
    read.await.inspect_err(|e| tracing::debug!("ask: no save: {e}")).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::{readable, Ask};
    use crate::session::tests::{open, sandbox};
    use serde_json::{json, Value};

    fn script(path: &std::path::Path, body: &str) {
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, format!("#!/bin/sh\n{body}\n")).unwrap();
        std::fs::set_permissions(path, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
    }

    /// The pack the module was handed, its answer being the question.
    async fn asked(core: &crate::core::Core, question: &str, picture: Option<&str>) -> Value {
        let ask = Ask { question: question.into(), picture: picture.map(String::from), dry_run: false, number: 0 };
        let last = core.ask("sample", &ask, &mut |_| {}).await.unwrap();
        assert_eq!(last["event"], "done", "{last}");
        serde_json::from_slice(&std::fs::read(crate::paths::state_home().join("pack.json")).unwrap()).unwrap()
    }

    #[tokio::test]
    async fn a_play_session_keeps_its_questions_and_pictures_the_game_outside_the_gallery() {
        let _sb = sandbox();
        let module = std::path::PathBuf::from(std::env::var_os("UNIVERSE_MODULES_PATH").unwrap()).join("answers");
        let kept = crate::paths::state_home().join("pack.json");
        let shown = crate::paths::state_home().join("shown.png");
        let copies = format!(
            "echo $$ >> {0}.pids\ncat \"$ASK_FILE\" > {0}\ncp $(sed 's/.*\"picture\":\"\\([^\"]*\\)\".*/\\1/' {0}) {1}",
            kept.display(),
            shown.display()
        );
        script(&module.join("bin/ask"), &format!("{copies}\n[ -f \"$ASK_DIR/../../fails\" ] || echo '{{\"event\":\"done\",\"text\":\"there\"}}'"));
        std::fs::write(module.join("module.toml"), "api = 2\nid = \"answers\"\n[hooks]\nask = \"bin/ask\"\n").unwrap();
        let programs = crate::paths::state_home().join("bin");
        script(&programs.join("gpu-screen-recorder"), "while [ $# -gt 1 ]; do shift; done\necho screen > \"$1\"");
        script(
            &programs.join("universe"),
            "[ \"$1\" = nest-shot ] || exit 1\n[ \"$GAMESCOPE_WAYLAND_DISPLAY\" = stuck ] && exec sleep 60\necho \"$GAMESCOPE_WAYLAND_DISPLAY\" > \"$2\"",
        );
        let path = std::env::var("PATH").unwrap_or_default();
        std::env::set_var("PATH", format!("{}:{path}", programs.display()));
        std::env::set_var("UNIVERSE_BIN", programs.join("universe"));
        let left = ["999999999-1-0".to_string(), format!("{}-1-picture-0", std::process::id())].map(|name| super::desks().join(name));
        left.iter().for_each(|dir| std::fs::create_dir_all(dir).unwrap());
        let (core, memory) = open().await;
        assert!(!left.iter().any(|dir| dir.exists()), "what a killed question left goes at the next start, its pid used again or not");
        core.enable_module("answers", true).await.unwrap();

        let alone = asked(&core, "before?", None).await;
        assert_eq!((&alone["picture"], alone.get("history")), (&json!(""), None));
        assert!(core.ask_picture().await.is_err() && core.ask_history("sample").await.unwrap().is_empty());

        let sid = core.launch("sample", "DP-1", "").await.unwrap();
        let first = asked(&core, "where?", None).await;
        assert_eq!(first["picture"], "", "a desktop that cannot name the game's window pictures nothing");
        std::fs::write(crate::session::display_file(&sid), "GAMESCOPE_WAYLAND_DISPLAY=gamescope-7\n").unwrap();
        let picture = core.ask_picture().await.unwrap();
        let mode = std::os::unix::fs::PermissionsExt::mode(&std::fs::metadata(&picture).unwrap().permissions());
        assert_eq!((std::fs::read_to_string(&picture).unwrap().as_str(), mode & 0o777), ("gamescope-7\n", 0o600), "a game in its own gamescope");
        std::fs::write(crate::paths::runtime_dir().join("fails"), "").unwrap();
        let ask = Ask { question: "what is it?".into(), picture: Some(picture.clone()), dry_run: false, number: 0 };
        assert_eq!(core.ask("sample", &ask, &mut |_| {}).await.unwrap()["kind"], "failed");
        assert_eq!(std::fs::read_to_string(&shown).unwrap(), "gamescope-7\n");
        assert!(std::path::Path::new(&picture).exists(), "kept for another try");
        std::fs::remove_file(crate::paths::runtime_dir().join("fails")).unwrap();
        asked(&core, "what is it?", Some(&picture)).await;
        assert_eq!(std::fs::read_dir(super::desks()).unwrap().count(), 0, "nothing stays once it is answered");
        assert!(core.screenshots("sample").await.unwrap().is_empty(), "the player's shots are left alone");
        assert!(first.get("history").is_none() && first["play"]["session_started_at"].is_string());

        let second = asked(&core, "and then?", Some("")).await;
        assert_eq!(
            (&second["picture"], &second["history"]),
            (&json!(""), &json!([{"question": "where?", "answer": "there"}, {"question": "what is it?", "answer": "there"}]))
        );
        assert_eq!(core.ask_history("sample").await.unwrap().iter().map(|t| t.question.as_str()).collect::<Vec<_>>(), ["where?", "what is it?", "and then?"]);

        let display = |name: &str| std::fs::write(crate::session::display_file(&sid), format!("GAMESCOPE_WAYLAND_DISPLAY={name}\n")).unwrap();
        let started = || std::fs::read_to_string(format!("{}.pids", kept.display())).unwrap().lines().map(String::from).collect::<Vec<_>>();
        let before = started().len();
        display("at-the-press");
        let pressed = core.ask_prepare("sample").await.unwrap();
        while started().len() == before {
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
        }
        display("later");
        asked(&core, "spoken?", None).await;
        assert_eq!(std::fs::read_to_string(&shown).unwrap(), "at-the-press\n", "the picture of the press");
        assert!(started().len() == before + 1 && !std::path::Path::new(&pressed).exists(), "the module that was waiting answers, and nothing stays");

        core.ask_prepare("sample").await.unwrap();
        while started().len() == before + 1 {
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
        }
        assert!(core.ask_drop() && !core.ask_drop());
        while std::fs::read_dir(super::desks()).unwrap().count() > 0 {
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
        }
        assert!(!std::path::Path::new("/proc").join(started().last().unwrap()).exists(), "a press called off leaves nothing");

        core.ask_prepare("sample").await.unwrap();
        core.ask_drop();
        tokio::time::sleep(super::TAP * 2).await;
        assert_eq!(started().len(), before + 2, "a short press starts no module");

        display("stuck");
        let late = core.ask_prepare("sample");
        tokio::pin!(late);
        let left_out = tokio::select! {
            _ = &mut late => panic!("the picture came"),
            pack = async {
                while started().len() == before + 2 {
                    tokio::time::sleep(std::time::Duration::from_millis(5)).await;
                }
                asked(&core, "without it?", None).await
            } => pack,
        };
        assert_eq!(left_out["picture"], "", "what is late is left out");

        memory.finish(&format!("universe-game-sample-{sid}.service"), 0);
        core.session_end("sample", &sid, Some(0), None).await.unwrap();
        std::thread::sleep(std::time::Duration::from_millis(1100));
        core.launch("sample", "", "").await.unwrap();
        assert!(core.ask_history("sample").await.unwrap().is_empty(), "another session starts afresh");
        assert!(asked(&core, "again?", Some("")).await.get("history").is_none());
    }

    #[tokio::test]
    async fn the_save_is_found_as_the_game_starts_and_a_question_called_off_is_never_sent() {
        let _sb = sandbox();
        let state = crate::paths::state_home();
        let module = std::path::PathBuf::from(std::env::var_os("UNIVERSE_MODULES_PATH").unwrap()).join("answers");
        script(
            &module.join("bin/ask"),
            &format!("cat \"$ASK_FILE\" > {}\necho '{{\"event\":\"done\",\"text\":\"there\"}}'", state.join("pack.json").display()),
        );
        std::fs::write(module.join("module.toml"), "api = 2\nid = \"answers\"\n[hooks]\nask = \"bin/ask\"\n").unwrap();
        let saves = state.join("their saves");
        std::fs::create_dir_all(&saves).unwrap();
        let slot = |name: &str, text: &str| std::fs::write(saves.join(name), text).unwrap();
        slot("slot1.json", "level 1");
        let looked = state.join("looked");
        script(
            &state.join("bin/ludusavi"),
            &format!(
                "echo >> {0}\nwhile [ -f {0}.held ]; do sleep 0.01; done\necho '{{\"games\":{{\"Sample\":{{\"files\":{{\"{1}\":{{\"bytes\":7}}}}}}}}}}'",
                looked.display(),
                saves.join("slot1.json").display()
            ),
        );
        std::env::set_var("PATH", format!("{}:{}", state.join("bin").display(), std::env::var("PATH").unwrap_or_default()));
        let (core, _memory) = open().await;
        core.enable_module("answers", true).await.unwrap();
        core.set("sample", "launch.runner", "linux").await.unwrap();
        core.set("sample", "saves.name", "Sample").await.unwrap();
        core.launch("sample", "", "").await.unwrap();
        let looks = || std::fs::read_to_string(&looked).unwrap_or_default().lines().count();
        let texts = |pack: &Value| pack["saves"].as_array().into_iter().flatten().map(|s| s["text"].as_str().unwrap().to_string()).collect::<Vec<_>>();

        assert_eq!(core.ask_locate("sample").await.unwrap(), 1);
        slot("slot1.json", "level 2");
        slot("slot2.json", "level 3");
        let old = std::time::SystemTime::now() - 2 * super::LOCATED_FOR;
        core.ask_prepare("sample").await.unwrap();
        assert_eq!(texts(&asked(&core, "where?", None).await), ["level 3", "level 2"], "read at the press, a slot written since included");
        std::fs::File::open(super::located_file()).unwrap().set_modified(old).unwrap();
        asked(&core, "and now?", Some("")).await;
        assert_eq!(looks(), 1, "found once for the whole session");
        slot("slot1.json", "SAVE\0\u{1}");
        slot("slot2.json", "SAVE\0\u{2}");
        let pack = asked(&core, "how many badges?", Some("")).await;
        assert!(pack.get("saves").is_none() && pack["unread_save"]["path"].is_string(), "there, and no model could read it: {pack}");

        std::fs::remove_file(super::located_file()).unwrap();
        std::fs::remove_file(state.join("pack.json")).unwrap();
        let held = std::path::PathBuf::from(format!("{}.held", looked.display()));
        std::fs::write(&held, "").unwrap();
        let ask = |number| Ask { question: "never mind".into(), picture: Some(String::new()), dry_run: false, number };
        let (first, second) = (ask(1), ask(2));
        core.ask_prepare("sample").await.unwrap();
        let mut unheard = |_: &Value| {};
        let (answer, called_off) = tokio::join!(core.ask("sample", &first, &mut unheard), async {
            while looks() < 2 {
                tokio::time::sleep(std::time::Duration::from_millis(5)).await;
            }
            core.ask_cancel(1)
        });
        assert!(called_off && answer.unwrap()["kind"] == "cancelled", "while the save is looked for");
        assert!(!core.ask_cancel(2));
        assert_eq!(core.ask("sample", &second, &mut |_| {}).await.unwrap()["kind"], "cancelled", "before the core had it");
        assert!(!state.join("pack.json").exists(), "neither reached the module");
        let answers = std::fs::read_to_string(module.join("bin/ask")).unwrap();
        script(&module.join("bin/ask"), "echo '{\"event\":\"error\",\"kind\":\"no_provider\",\"message\":\"none\"}'");
        let ask = Ask { question: "hello?".into(), picture: Some(String::new()), dry_run: true, number: 0 };
        assert_eq!(core.ask("sample", &ask, &mut |_| {}).await.unwrap()["kind"], "no_provider", "said while the save is still looked for");
        std::fs::write(module.join("bin/ask"), answers).unwrap();
        std::fs::remove_file(&held).unwrap();
        assert_eq!(asked(&core, "really?", Some("")).await["question"], "really?");

        script(&module.join("bin/ask"), "cat \"$ASK_FILE\" >/dev/null\necho '{\"event\":\"delta\",\"text\":\"Go left, \"}'\nexec sleep 60");
        let cut = Ask { question: "which way?".into(), picture: Some(String::new()), dry_run: false, number: 3 };
        let mut cancel = |e: &Value| {
            if e["event"] == "delta" {
                core.ask_cancel(3);
            }
        };
        assert_eq!(core.ask("sample", &cut, &mut cancel).await.unwrap()["kind"], "cancelled");
        let last = core.ask_history("sample").await.unwrap().pop().unwrap();
        assert_eq!((last.question.as_str(), last.answer.as_str()), ("which way?", "Go left, …"));
    }

    #[test]
    fn a_save_reads_as_text_only_when_a_model_could_read_it() {
        let whole = |b: &[u8]| readable(b, 1024);
        assert_eq!(whole(b"{\"level\": 3}"), Some(("{\"level\": 3}".into(), false)));
        assert_eq!(whole("\u{feff}<save/>".as_bytes()), Some(("<save/>".into(), false)));
        assert_eq!(whole(b"SAVE\0\x01\x02"), None, "a NUL");
        assert_eq!(whole(&[0xff, 0xfe, 0x41, 0x00]), None, "no UTF-8");
        assert_eq!(whole("QUJD".repeat(200).as_bytes()), None, "base64");
        assert_eq!(whole(b"  \n"), None, "empty");
        assert_eq!(readable("é:1 ".repeat(10).as_bytes(), 6), Some(("é:1".into(), true)), "cut in the middle of a character");
    }
}
