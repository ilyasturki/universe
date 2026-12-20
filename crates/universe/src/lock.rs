use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;
use std::time::Duration;

use futures_util::{Stream, StreamExt};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sha2::{Digest, Sha256};

use crate::{paths, Error, Result};

pub const DIGITS: usize = 6;
const WAIT_FROM: u32 = 5;
const FIRST_WAIT_S: u64 = 30;
const MAX_WAIT_S: u64 = 300;
const ACK_WAIT: Duration = Duration::from_secs(2);
const LOGIND: &str = "org.freedesktop.login1";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct Check {
    pub ok: bool,
    pub wait_s: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct Status {
    pub pin: bool,
    pub wait_s: u64,
}

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Tries {
    pub failures: u32,
    pub until: u64,
}

pub fn wait_after(failures: u32) -> u64 {
    match failures.checked_sub(WAIT_FROM) {
        None => 0,
        Some(past) => FIRST_WAIT_S.saturating_mul(1 << past.min(8)).min(MAX_WAIT_S),
    }
}

impl Tries {
    pub fn wait_s(&self, now: u64) -> u64 {
        self.until.saturating_sub(now)
    }

    /// A clock set back leaves `until` far ahead: the wait ends at most the cap from now.
    pub fn capped(self, now: u64) -> Tries {
        Tries { until: self.until.min(now.saturating_add(MAX_WAIT_S)), ..self }
    }

    pub fn failed(self, now: u64) -> Tries {
        let failures = self.failures.saturating_add(1);
        Tries { failures, until: now + wait_after(failures) }
    }
}

fn now() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

pub fn pin_set() -> bool {
    paths::lock_pin_file().exists()
}

pub fn status() -> Status {
    let now = now();
    Status { pin: pin_set(), wait_s: read_tries().capped(now).wait_s(now) }
}

/// No PIN set opens: a lock up when `forget` ran from a TTY lets the player in.
pub fn check(pin: &str) -> Result<Check> {
    let Some(stored) = read_pin()? else { return Ok(Check { ok: true, wait_s: 0 }) };
    let now = now();
    let read = read_tries();
    let tries = read.capped(now);
    if tries != read {
        write_tries(&tries)?;
    }
    let wait_s = tries.wait_s(now);
    if wait_s > 0 {
        return Ok(Check { ok: false, wait_s });
    }
    if matches(&stored, pin) {
        remove(&paths::lock_tries_file())?;
        return Ok(Check { ok: true, wait_s: 0 });
    }
    let tries = tries.failed(now);
    write_tries(&tries)?;
    Ok(Check { ok: false, wait_s: tries.wait_s(now) })
}

/// With a PIN set, `current` goes through `check` first; `new` None removes the PIN.
pub fn set(current: Option<&str>, new: Option<&str>) -> Result<Check> {
    if let Some(new) = new {
        if new.len() != DIGITS || !new.bytes().all(|b| b.is_ascii_digit()) {
            return Err(Error::Invalid(format!("a PIN is exactly {DIGITS} digits")));
        }
    }
    if pin_set() {
        let checked = check(current.unwrap_or_default())?;
        if !checked.ok {
            return Ok(checked);
        }
    }
    match new {
        Some(new) => {
            let salt = salt()?;
            write_private(&paths::lock_pin_file(), &format!("sha256:{}:{}\n", hex(&salt), hex(&digest(&salt, new))))?;
            remove(&paths::lock_tries_file())?;
        }
        None => forget()?,
    }
    Ok(Check { ok: true, wait_s: 0 })
}

pub fn forget() -> Result<()> {
    remove(&paths::lock_pin_file())?;
    remove(&paths::lock_tries_file())
}

struct Stored {
    salt: Vec<u8>,
    hash: Vec<u8>,
}

/// A file that does not parse stays a PIN set that nothing matches.
fn read_pin() -> Result<Option<Stored>> {
    let text = match std::fs::read_to_string(paths::lock_pin_file()) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e.into()),
    };
    let mut parts = text.trim().split(':');
    let parsed = match (parts.next(), parts.next().and_then(unhex), parts.next().and_then(unhex), parts.next()) {
        (Some("sha256"), Some(salt), Some(hash), None) => Stored { salt, hash },
        _ => Stored { salt: Vec::new(), hash: Vec::new() },
    };
    Ok(Some(parsed))
}

fn matches(stored: &Stored, pin: &str) -> bool {
    let given = digest(&stored.salt, pin);
    stored.hash.len() == given.len() && stored.hash.iter().zip(&given).fold(0u8, |acc, (a, b)| acc | (a ^ b)) == 0
}

fn digest(salt: &[u8], pin: &str) -> Vec<u8> {
    Sha256::new().chain_update(salt).chain_update(pin.as_bytes()).finalize().to_vec()
}

fn salt() -> Result<[u8; 16]> {
    let mut salt = [0u8; 16];
    let mut filled = 0;
    while filled < salt.len() {
        // SAFETY: getrandom writes at most the bytes left in `salt`.
        let n = unsafe { libc::getrandom(salt[filled..].as_mut_ptr().cast(), salt.len() - filled, 0) };
        if n < 0 {
            let e = std::io::Error::last_os_error();
            if e.kind() != std::io::ErrorKind::Interrupted {
                return Err(e.into());
            }
        } else {
            filled += n as usize;
        }
    }
    Ok(salt)
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(s: &str) -> Option<Vec<u8>> {
    if s.is_empty() || !s.len().is_multiple_of(2) {
        return None;
    }
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(s.get(i..i + 2)?, 16).ok()).collect()
}

fn read_tries() -> Tries {
    std::fs::read_to_string(paths::lock_tries_file()).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default()
}

fn write_tries(tries: &Tries) -> Result<()> {
    Ok(write_private(&paths::lock_tries_file(), &serde_json::to_string(tries).map_err(|e| Error::Io(e.to_string()))?)?)
}

fn remove(path: &Path) -> Result<()> {
    match std::fs::remove_file(path) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
        _ => Ok(()),
    }
}

/// Mode 0600 from its first byte, and by a rename: a reader finds the old file or the new one whole.
fn write_private(path: &Path, text: &str) -> std::io::Result<()> {
    static WRITES: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    let dir = path.parent().unwrap_or(Path::new("."));
    std::fs::create_dir_all(dir)?;
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let tmp = dir.join(format!(".{name}.{}.{}.tmp", std::process::id(), WRITES.fetch_add(1, std::sync::atomic::Ordering::Relaxed)));
    let _ = std::fs::remove_file(&tmp);
    let mut f = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&tmp)?;
    let written = f.write_all(text.as_bytes()).and_then(|()| f.sync_all()).and_then(|()| std::fs::rename(&tmp, path));
    if written.is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    written
}

async fn delay_sleep(conn: &zbus::Connection) -> zbus::Result<zbus::OwnedFd> {
    let manager = zbus::Proxy::new(conn, LOGIND, "/org/freedesktop/login1", "org.freedesktop.login1.Manager").await?;
    manager.call("Inhibit", &("sleep", "Universe", "Lock the screen before sleeping", "delay")).await
}

/// `universe lock watch`: holds a delay inhibitor on sleep; `sleeping` when logind is about to suspend, released on
/// `{"cmd": "locked"}` or 2 s on, `woke` after, with the inhibitor taken again. Ends when `lines` does or once `emit` says no one listens.
pub async fn watch<L, E>(conn: zbus::Connection, lines: L, emit: E) -> Result<()>
where
    L: Stream<Item = String> + Unpin,
    E: FnMut(serde_json::Value) -> bool,
{
    watch_acked_within(conn, lines, emit, ACK_WAIT).await
}

pub(crate) async fn watch_acked_within<L, E>(conn: zbus::Connection, mut lines: L, mut emit: E, ack: Duration) -> Result<()>
where
    L: Stream<Item = String> + Unpin,
    E: FnMut(serde_json::Value) -> bool,
{
    let failed = |e: zbus::Error| Error::Unavailable(format!("logind: {e}"));
    let rule = zbus::MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender(LOGIND)
        .interface("org.freedesktop.login1.Manager")
        .member("PrepareForSleep")
        .build()
        .map_err(failed)?;
    let mut signals = zbus::MessageStream::for_match_rule(rule, &conn, None).await.map_err(failed)?;
    let mut held = Some(delay_sleep(&conn).await.map_err(failed)?);
    let mut due: Option<tokio::time::Instant> = None;
    loop {
        let release = async {
            match due {
                Some(at) => tokio::time::sleep_until(at).await,
                None => std::future::pending().await,
            }
        };
        tokio::select! {
            line = lines.next() => match line {
                None => break,
                Some(line) => {
                    let locked = serde_json::from_str::<serde_json::Value>(line.trim()).is_ok_and(|v| v["cmd"] == "locked");
                    if locked && due.take().is_some() {
                        held = None;
                    }
                }
            },
            signal = signals.next() => {
                let Some(signal) = signal else { return Err(Error::Unavailable("logind: the system bus closed".into())) };
                let Ok(start) = signal.map_err(failed)?.body().deserialize::<bool>() else { continue };
                if start {
                    due = Some(tokio::time::Instant::now() + ack);
                    if !emit(json!({"event": "sleeping"})) {
                        break;
                    }
                } else {
                    due = None;
                    if !emit(json!({"event": "woke"})) {
                        break;
                    }
                    if held.is_none() {
                        held = Some(delay_sleep(&conn).await.map_err(failed)?);
                    }
                }
            }
            () = release => {
                due = None;
                held = None;
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testbus::logind::Logind;
    use crate::testbus::Bus;
    use std::os::unix::fs::PermissionsExt;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;
    use std::task::Poll;
    use tokio::sync::mpsc;

    #[test]
    fn wrong_pins_wait_from_the_fifth_doubling_up_to_five_minutes() {
        let waits: Vec<u64> = (0..=10).map(wait_after).collect();
        assert_eq!(waits, [0, 0, 0, 0, 0, 30, 60, 120, 240, 300, 300]);
        assert_eq!(wait_after(u32::MAX), 300);
        let mut tries = Tries::default();
        for _ in 0..4 {
            tries = tries.failed(1000);
            assert_eq!(tries.wait_s(1000), 0);
        }
        tries = tries.failed(1000);
        assert_eq!((tries.wait_s(1000), tries.wait_s(1029), tries.wait_s(1030)), (30, 1, 0));
        tries = tries.failed(2000);
        assert_eq!(tries.wait_s(2000), 60, "a failure after the wait ran out still counts");
        let set_back = Tries { failures: 9, until: 2_000_000 }.capped(1000);
        assert_eq!((set_back.failures, set_back.wait_s(1000), set_back.wait_s(1300)), (9, 300, 0), "a clock set back waits the cap at most");
        assert_eq!(tries.capped(2000), tries);
    }

    #[test]
    fn a_pin_is_six_digits_kept_salted_in_a_private_file() {
        let _env = paths::test_env();
        for bad in ["12345", "1234567", "12a456", "１２３４５６", ""] {
            assert!(matches!(set(None, Some(bad)), Err(Error::Invalid(_))), "{bad:?}");
        }
        assert!(!pin_set() && !paths::lock_pin_file().exists());
        assert_eq!(status(), Status { pin: false, wait_s: 0 });

        assert_eq!(set(None, Some("482916")).unwrap(), Check { ok: true, wait_s: 0 });
        assert!(pin_set());
        let file = paths::lock_pin_file();
        assert_eq!(std::fs::metadata(&file).unwrap().permissions().mode() & 0o777, 0o600);
        let line = std::fs::read_to_string(&file).unwrap();
        assert!(!line.contains("482916"), "{line}");
        let fields: Vec<&str> = line.trim_end().split(':').collect();
        let [kind, salt, hash] = fields[..] else { panic!("{line}") };
        assert_eq!((kind, salt.len()), ("sha256", 32));
        assert_eq!(hash, hex(&Sha256::new().chain_update(unhex(salt).unwrap()).chain_update(b"482916").finalize()), "sha256(salt || pin), hex");

        assert_eq!(check("482916").unwrap(), Check { ok: true, wait_s: 0 });
        assert_eq!(check("482917").unwrap(), Check { ok: false, wait_s: 0 });
        assert!(matches!(set(Some("000000"), Some("12345")), Err(Error::Invalid(_))));
        assert_eq!(set(Some("000000"), Some("135790")).unwrap(), Check { ok: false, wait_s: 0 }, "changed only with the current PIN");
        assert_eq!(set(Some("482916"), Some("135790")).unwrap(), Check { ok: true, wait_s: 0 });
        assert_ne!(std::fs::read_to_string(&file).unwrap(), line);
        assert!(check("135790").unwrap().ok && !check("482916").unwrap().ok);
        assert_eq!(set(Some("135790"), None).unwrap(), Check { ok: true, wait_s: 0 });
        assert!(!pin_set());
        assert!(check("000000").unwrap().ok, "no PIN set lets anyone in");
    }

    #[test]
    fn five_wrong_pins_hold_off_even_the_right_one() {
        let _env = paths::test_env();
        set(None, Some("482916")).unwrap();
        for _ in 0..4 {
            assert_eq!(check("000000").unwrap(), Check { ok: false, wait_s: 0 });
        }
        assert_eq!(check("000000").unwrap(), Check { ok: false, wait_s: 30 });
        let refused = check("482916").unwrap();
        assert!(!refused.ok && refused.wait_s > 0, "{refused:?}");
        assert!(!set(Some("482916"), None).unwrap().ok && pin_set(), "a change waits the same");
        assert!(status().wait_s > 0);

        let tries: Tries = serde_json::from_str(&std::fs::read_to_string(paths::lock_tries_file()).unwrap()).unwrap();
        assert_eq!(tries.failures, 5, "a try refused while waiting is not counted");
        write_tries(&Tries { until: now() + 10_000, ..tries }).unwrap();
        let refused = check("482916").unwrap();
        assert!(!refused.ok && refused.wait_s <= MAX_WAIT_S, "{refused:?}");
        let kept: Tries = serde_json::from_str(&std::fs::read_to_string(paths::lock_tries_file()).unwrap()).unwrap();
        assert!(kept.until <= now() + MAX_WAIT_S, "a clock set back is not a longer wait: {kept:?}");

        write_tries(&Tries { until: now() - 1, ..tries }).unwrap();
        assert_eq!(check("482916").unwrap(), Check { ok: true, wait_s: 0 });
        assert!(!paths::lock_tries_file().exists(), "the right PIN starts the count again");
        assert_eq!(check("000000").unwrap(), Check { ok: false, wait_s: 0 });
    }

    struct Watch {
        commands: mpsc::UnboundedSender<String>,
        events: mpsc::UnboundedReceiver<serde_json::Value>,
        read: Arc<AtomicUsize>,
    }

    impl Watch {
        async fn start(bus: &Bus, ack: Duration) -> Watch {
            let (commands, mut lines) = mpsc::unbounded_channel::<String>();
            let (tx, events) = mpsc::unbounded_channel();
            let conn = bus.connect().await;
            let read = Arc::new(AtomicUsize::new(0));
            let counted = read.clone();
            let lines = Box::pin(futures_util::stream::poll_fn(move |cx| {
                let line = lines.poll_recv(cx);
                if let Poll::Ready(Some(_)) = line {
                    counted.fetch_add(1, Ordering::SeqCst);
                }
                line
            }));
            tokio::spawn(watch_acked_within(conn, lines, move |v| tx.send(v).is_ok(), ack));
            Watch { commands, events, read }
        }

        async fn until_read(&self, n: usize) {
            tokio::time::timeout(Duration::from_secs(5), async {
                while self.read.load(Ordering::SeqCst) < n {
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
            })
            .await
            .expect("the watch read no command within 5 s");
        }

        async fn next(&mut self) -> serde_json::Value {
            tokio::time::timeout(Duration::from_secs(5), self.events.recv()).await.expect("no event within 5 s").expect("the watch ended")
        }
    }

    #[tokio::test]
    async fn sleep_waits_for_the_lock_screen_and_the_watch_holds_it_again_on_wake() {
        if crate::testbus::races_processes("a sleep held by an fd another task closes") {
            return;
        }
        let Some(bus) = Bus::start() else { return };
        let logind = Logind::serve(&bus).await;
        let mut watch = Watch::start(&bus, Duration::from_secs(30)).await;
        let first = logind.until(|i| i.len() == 1).await;
        assert_eq!((first[0].what.as_str(), first[0].mode.as_str(), first[0].who.as_str(), first[0].held), ("sleep", "delay", "Universe", true));

        watch.commands.send(r#"{"cmd": "locked"}"#.into()).unwrap();
        watch.until_read(1).await;
        logind.prepare_for_sleep(true).await;
        assert_eq!(watch.next().await, json!({"event": "sleeping"}));
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert!(logind.inhibitors()[0].held, "the sleep waits for the lock screen");
        watch.commands.send(r#"{"cmd": "locked"}"#.into()).unwrap();
        logind.until(|i| !i[0].held).await;

        logind.prepare_for_sleep(false).await;
        assert_eq!(watch.next().await, json!({"event": "woke"}));
        let again = logind.until(|i| i.len() == 2).await;
        assert_eq!((again[1].what.as_str(), again[1].mode.as_str(), again[1].held), ("sleep", "delay", true));
        drop(watch.commands);
        logind.until(|i| !i[1].held).await;
    }

    #[tokio::test]
    async fn sleep_goes_on_by_itself_when_no_lock_screen_answers() {
        if crate::testbus::races_processes("a sleep held by an fd another task closes on a deadline") {
            return;
        }
        let Some(bus) = Bus::start() else { return };
        let logind = Logind::serve(&bus).await;
        let mut watch = Watch::start(&bus, Duration::from_millis(100)).await;
        logind.until(|i| i.len() == 1 && i[0].held).await;
        logind.prepare_for_sleep(true).await;
        assert_eq!(watch.next().await, json!({"event": "sleeping"}));
        logind.until(|i| !i[0].held).await;
        assert_eq!(logind.inhibitors().len(), 1, "taken again only on wake");
    }
}
