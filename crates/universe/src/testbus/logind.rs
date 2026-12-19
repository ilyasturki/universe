use std::os::fd::{AsRawFd, OwnedFd};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use zbus::object_server::SignalEmitter;

use super::Bus;

const MANAGER: &str = "/org/freedesktop/login1";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Inhibitor {
    pub what: String,
    pub who: String,
    pub mode: String,
    pub held: bool,
}

struct Taken {
    what: String,
    who: String,
    mode: String,
    read: std::io::PipeReader,
}

impl Taken {
    /// The write end handed out is gone from every process once its pipe hangs up.
    fn held(&self) -> bool {
        let mut fd = libc::pollfd { fd: self.read.as_raw_fd(), events: 0, revents: 0 };
        // SAFETY: one pollfd on an open descriptor, without waiting.
        unsafe { libc::poll(&mut fd, 1, 0) };
        fd.revents & libc::POLLHUP == 0
    }
}

type Shared = Arc<Mutex<Vec<Taken>>>;

struct Manager {
    taken: Shared,
}

#[zbus::interface(name = "org.freedesktop.login1.Manager")]
impl Manager {
    fn inhibit(&self, what: String, who: String, _why: String, mode: String) -> zbus::fdo::Result<zbus::OwnedFd> {
        let (read, write) = std::io::pipe().map_err(|e| zbus::fdo::Error::Failed(e.to_string()))?;
        self.taken.lock().unwrap().push(Taken { what, who, mode, read });
        Ok(OwnedFd::from(write).into())
    }

    #[zbus(signal)]
    async fn prepare_for_sleep(emitter: &SignalEmitter<'_>, start: bool) -> zbus::Result<()>;
}

/// logind's Manager on the test bus: each `Inhibit` hands out a pipe's write end, whose closing the fake sees.
pub struct Logind {
    conn: zbus::Connection,
    taken: Shared,
}

impl Logind {
    pub async fn serve(bus: &Bus) -> Logind {
        let conn = bus.connect().await;
        let taken = Shared::default();
        conn.object_server().at(MANAGER, Manager { taken: taken.clone() }).await.unwrap();
        conn.request_name("org.freedesktop.login1").await.unwrap();
        Logind { conn, taken }
    }

    pub async fn prepare_for_sleep(&self, start: bool) {
        Manager::prepare_for_sleep(&SignalEmitter::new(&self.conn, MANAGER).unwrap(), start).await.unwrap();
    }

    pub fn inhibitors(&self) -> Vec<Inhibitor> {
        self.taken.lock().unwrap().iter().map(|t| Inhibitor { what: t.what.clone(), who: t.who.clone(), mode: t.mode.clone(), held: t.held() }).collect()
    }

    pub async fn until(&self, want: impl Fn(&[Inhibitor]) -> bool) -> Vec<Inhibitor> {
        let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
        loop {
            let now = self.inhibitors();
            if want(&now) {
                return now;
            }
            assert!(tokio::time::Instant::now() < deadline, "the inhibitors never got there: {now:?}");
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
    }
}
