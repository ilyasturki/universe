use std::collections::HashMap;
use std::time::Duration;

use futures_util::StreamExt;
use tokio::sync::watch;
use zbus::Variant;

const OSD_MS: i32 = 1500;
const NAME: &str = "org.freedesktop.Notifications";
const PATH: &str = "/org/freedesktop/Notifications";
/// An answer streaming in redraws its notification at most this often.
const REDRAW: Duration = Duration::from_millis(300);

/// One notification kept up to date; `actions` are (id, label).
#[derive(Debug, Clone, Default, PartialEq, serde::Deserialize)]
pub struct Notice {
    pub title: String,
    #[serde(default)]
    pub body: String,
    #[serde(default)]
    pub actions: Vec<(String, String)>,
}

/// Draws the last of `notices` until it is `None`, telling `on_action` the action picked, or `closed` when the player puts it away.
pub async fn follow(conn: &zbus::Connection, mut notices: watch::Receiver<Option<Notice>>, mut on_action: impl FnMut(&str)) -> Result<(), String> {
    let failed = |e: zbus::Error| format!("no notification daemon: {e}");
    let proxy = zbus::Proxy::new(conn, NAME, PATH, NAME).await.map_err(failed)?;
    let rule = zbus::MatchRule::builder().msg_type(zbus::message::Type::Signal).interface(NAME).build().map_err(failed)?;
    let mut signals = zbus::MessageStream::for_match_rule(rule, conn, None).await.map_err(failed)?;
    let can: Vec<String> = proxy.call("GetCapabilities", &()).await.map_err(failed)?;
    let can = |what: &str| can.iter().any(|c| c == what);
    let mut id = 0u32;
    let mut drawn = None;
    loop {
        let next = notices.borrow_and_update().clone();
        let Some(notice) = next else {
            if id != 0 {
                let _: Result<(), _> = proxy.call("CloseNotification", &(id,)).await;
            }
            return Ok(());
        };
        if drawn.as_ref() != Some(&notice) {
            let body = if can("body-markup") { notice.body.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;") } else { notice.body.clone() };
            let actions: Vec<&str> =
                if can("actions") { notice.actions.iter().flat_map(|(id, label)| [id.as_str(), label.as_str()]).collect() } else { Vec::new() };
            // Critical: the one urgency a desktop draws over a fullscreen game, and leaves up until it is closed.
            let hints: HashMap<&str, Variant> = HashMap::from([
                ("urgency", Variant::from(2u8)),
                ("transient", Variant::from(true)),
                ("suppress-sound", Variant::from(true)),
                ("desktop-entry", Variant::from("universe")),
            ]);
            id = proxy.call("Notify", &("Universe", id, "universe", &notice.title, &body, actions, hints, 0i32)).await.map_err(failed)?;
            drawn = Some(notice);
            tokio::time::sleep(REDRAW).await;
        }
        tokio::select! {
            changed = notices.changed() => if changed.is_err() {
                let _: Result<(), _> = proxy.call("CloseNotification", &(id,)).await;
                return Ok(());
            },
            signal = signals.next() => {
                let Some(signal) = signal else { return Err("the session bus closed".into()) };
                let Ok(signal) = signal else { continue };
                let member = signal.header().member().map(|m| m.to_string()).unwrap_or_default();
                match member.as_str() {
                    "ActionInvoked" => {
                        if let Some((_, action)) = signal.body().deserialize::<(u32, String)>().ok().filter(|(of, _)| *of == id) {
                            on_action(&action);
                        }
                    }
                    "NotificationClosed" if signal.body().deserialize::<(u32, u32)>().is_ok_and(|(of, _)| of == id) => {
                        on_action("closed");
                        return Ok(());
                    }
                    _ => {}
                }
            }
        }
    }
}

async fn daemon(conn: &zbus::Connection) -> Result<zbus::Proxy<'static>, String> {
    zbus::Proxy::new(conn, "org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications").await.map_err(|e| e.to_string())
}

async fn name(daemon: &zbus::Proxy<'_>) -> String {
    let (server, ..): (String, String, String, String) = daemon.call("GetServerInformation", &()).await.unwrap_or_default();
    server
}

/// Empty where no notification daemon answers.
pub async fn server() -> String {
    let Ok(conn) = zbus::Connection::session().await else { return String::new() };
    match daemon(&conn).await {
        Ok(daemon) => name(&daemon).await,
        Err(_) => String::new(),
    }
}

/// A notification standing in for the OSD: mako, dunst, swaync, fnott and xfce4-notifyd draw `value` as a bar. The bubble's id is kept on disk so the next one, from any process, replaces it instead of stacking.
pub async fn show_osd(icon: &str, label: &str, level: Option<f64>) -> Result<(), String> {
    let conn = zbus::Connection::session().await.map_err(|e| e.to_string())?;
    let proxy = daemon(&conn).await?;
    let last = crate::paths::runtime_dir().join("osd-notification");
    let server = name(&proxy).await;
    // mako 1.11 crashes on a Notify that both replaces an id and carries the synchronous hint, which alone replaces there.
    let replaces: u32 = if server == "mako" { 0 } else { std::fs::read_to_string(&last).ok().and_then(|s| s.trim().parse().ok()).unwrap_or(0) };
    let mut hints: HashMap<&str, Variant> = HashMap::from([
        ("x-canonical-private-synchronous", Variant::from("universe-osd")),
        ("transient", Variant::from(true)),
        ("urgency", Variant::from(0u8)),
    ]);
    if let Some(level) = level {
        hints.insert("value", Variant::from((level.clamp(0.0, 1.0) * 100.0).round() as i32));
    }
    let actions: Vec<&str> = Vec::new();
    let id: u32 =
        tokio::time::timeout(std::time::Duration::from_secs(5), proxy.call("Notify", &("Universe", replaces, icon, label, "", actions, hints, OSD_MS)))
            .await
            .map_err(|_| "the notification daemon did not answer".to_string())?
            .map_err(|e| format!("no notification daemon: {e}"))?;
    let _ = std::fs::write(&last, id.to_string());
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::sync::{Arc, Mutex};

    use zbus::object_server::SignalEmitter;

    use super::*;
    use crate::testbus::Bus;

    #[derive(Default, Clone)]
    struct Daemon {
        calls: Arc<Mutex<Vec<String>>>,
    }

    #[zbus::interface(name = "org.freedesktop.Notifications")]
    impl Daemon {
        fn get_capabilities(&self) -> Vec<String> {
            vec!["actions".into(), "body-markup".into()]
        }

        #[allow(clippy::too_many_arguments)]
        fn notify(
            &self,
            _app: String,
            replaces: u32,
            _icon: String,
            title: String,
            body: String,
            actions: Vec<String>,
            _hints: HashMap<String, zbus::OwnedVariant>,
            _expire: i32,
        ) -> u32 {
            self.calls.lock().unwrap().push(format!("{replaces} {title} | {body} | {}", actions.join(",")));
            7
        }

        fn close_notification(&self, id: u32) {
            self.calls.lock().unwrap().push(format!("close {id}"));
        }

        #[zbus(signal)]
        async fn action_invoked(emitter: &SignalEmitter<'_>, id: u32, action: &str) -> zbus::Result<()>;
    }

    #[tokio::test]
    async fn an_answer_redraws_one_notification_and_its_action_comes_back() {
        let Some(bus) = Bus::start() else { return };
        let server = bus.connect().await;
        let daemon = Daemon::default();
        server.object_server().at(PATH, daemon.clone()).await.unwrap();
        server.request_name(NAME).await.unwrap();
        let client = bus.connect().await;
        let calls = || daemon.calls.lock().unwrap().clone();
        let seen = async |n: usize| {
            while calls().len() < n {
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
        };

        let notice = |body: &str| Notice { title: "Where next?".into(), body: body.into(), actions: vec![("open".into(), "More".into())] };
        let (say, notices) = watch::channel(Some(notice("Thinking")));
        let (picked, mut picks) = tokio::sync::mpsc::unbounded_channel();
        let following = tokio::spawn(async move { follow(&client, notices, |a| picked.send(a.to_string()).unwrap()).await });
        seen(1).await;
        say.send(Some(notice("Past <the> crane"))).unwrap();
        seen(2).await;
        let emitter = SignalEmitter::new(&server, PATH).unwrap();
        Daemon::action_invoked(&emitter, 3, "another's").await.unwrap();
        Daemon::action_invoked(&emitter, 7, "open").await.unwrap();
        assert_eq!(picks.recv().await.as_deref(), Some("open"));
        say.send(None).unwrap();
        following.await.unwrap().unwrap();
        assert_eq!(calls(), ["0 Where next? | Thinking | open,More", "7 Where next? | Past &lt;the&gt; crane | open,More", "close 7"]);
    }
}
