use std::collections::HashMap;
use std::path::Path;
use std::time::Duration;

use serde::{Deserialize, Serialize};
use zbus::Variant;

use super::Toplevel;

const SHELL: (&str, &str, &str) = ("org.Cinnamon", "/org/Cinnamon", "org.Cinnamon");
const SCREENSHOT: (&str, &str, &str) = ("org.cinnamon.Screenshot", "/org/cinnamon/Screenshot", "org.cinnamon.Screenshot");

const LIST: &str = r#"global.get_window_actors().map(a => a.get_meta_window()).filter(w => w && !w.is_override_redirect()).map(w => {
    const r = w.get_frame_rect();
    return { id: String(w.get_id()), pid: w.get_pid(), wm_class: w.get_wm_class(), title: w.get_title(), focused: w === global.display.get_focus_window(),
        x: r.x, y: r.y, width: r.width, height: r.height, hidden: !w.showing_on_its_workspace(), minimized: w.minimized };
})"#;

async fn call<A, R>((name, path, interface): (&str, &str, &str), method: &str, args: &A) -> Result<R, String>
where
    A: Serialize + zbus::zvariant::DynamicType,
    R: for<'d> zbus::zvariant::DynamicDeserialize<'d>,
{
    let call = async {
        let conn = zbus::Connection::session().await?;
        zbus::Proxy::new(&conn, name, path, interface).await?.call::<_, _, R>(method, args).await
    };
    tokio::time::timeout(Duration::from_secs(10), call).await.map_err(|_| "Cinnamon did not answer".to_string())?.map_err(|e| format!("Cinnamon {method}: {e}"))
}

/// Muffin has neither wlr protocol: Cinnamon's own `Eval` runs the script in the shell and answers its value as JSON.
async fn eval<T: for<'d> Deserialize<'d>>(script: &str) -> Result<T, String> {
    let (ok, result): (bool, String) = call(SHELL, "Eval", &(script,)).await?;
    if !ok {
        return Err(format!("Cinnamon Eval: {result}"));
    }
    serde_json::from_str(&result).map_err(|e| format!("Cinnamon Eval: {e}"))
}

/// Muffin can miss that a window mapped already full screen covers its monitor, and leaves the panel over it: only a change of layer makes it look again.
const UNCOVERED: &str = r#"(w => { if (!w || !w.is_fullscreen() || w.is_above() || global.display.get_monitor_in_fullscreen(w.get_monitor())) return false; w.make_above(); w.unmake_above(); return true; })(global.display.get_focus_window())"#;

/// Never ends by itself: a shell slow to answer, or restarting, is asked again.
pub async fn fill_screen() -> Result<(), String> {
    let mut said = String::new();
    loop {
        match eval::<bool>(UNCOVERED).await {
            Ok(true) => tracing::info!("Cinnamon had missed that the game is full screen"),
            Ok(false) => {}
            Err(e) if e != said => {
                tracing::warn!("full screen, trying again: {e}");
                said = e;
            }
            Err(_) => {}
        }
        tokio::time::sleep(super::WATCH_RETRY).await;
    }
}

pub async fn list_windows() -> Result<Vec<Toplevel>, String> {
    eval(LIST).await
}

pub async fn activate_window(id: &str) -> Result<bool, String> {
    let id: u64 = id.parse().map_err(|_| format!("not a Cinnamon window id: {id}"))?;
    let script = format!(
        r#"(w => {{ if (!w) return false; imports.ui.main.activateWindow(w); return true; }})(global.get_window_actors().map(a => a.get_meta_window()).find(w => w && String(w.get_id()) === "{id}"))"#
    );
    eval(&script).await
}

pub async fn screenshot(path: &Path, window: bool, cursor: bool) -> Result<(), String> {
    let file = path.to_string_lossy();
    let (ok, _): (bool, String) = if window {
        // No shadow: the picture is the game's alone.
        call(SCREENSHOT, "ScreenshotWindow", &(false, cursor, &*file, false)).await?
    } else {
        call(SCREENSHOT, "Screenshot", &(cursor, &*file, false)).await?
    };
    if ok {
        Ok(())
    } else {
        Err("Cinnamon took no screenshot".into())
    }
}

/// org.Cinnamon.ShowOSD takes `level` in 0–100, as GNOME's did.
pub async fn show_osd(icon: &str, label: &str, level: Option<f64>) -> Result<(), String> {
    let mut params: HashMap<&str, Variant> = HashMap::from([("icon", Variant::from(icon)), ("label", Variant::from(label))]);
    if let Some(level) = level {
        params.insert("level", Variant::from((level.clamp(0.0, 1.0) * 100.0).round() as i32));
    }
    call(SHELL, "ShowOSD", &(params,)).await
}

#[cfg(test)]
mod tests {
    use std::sync::{Arc, Mutex};

    use crate::desktop::{activate_window, list_windows, screenshot, show_osd, Profile};
    use crate::testbus::Bus;

    type Asked = Arc<Mutex<Vec<String>>>;

    struct Shell(Asked);

    #[zbus::interface(name = "org.Cinnamon")]
    impl Shell {
        /// The shell's answer is `(success, JSON.stringify(value))`.
        fn eval(&self, script: String) -> (bool, String) {
            let mut asked = self.0.lock().unwrap();
            asked.push(script.clone());
            match script {
                // Restarting at the first ask.
                s if s == super::UNCOVERED => (asked.iter().filter(|a| **a == s).count() > 1, "false".into()),
                s if s.contains("activateWindow") => (true, s.contains(r#"=== "7""#).to_string()),
                _ => (true, r#"[{"id":"7","pid":42,"wm_class":null,"title":"Game","focused":true,"x":0,"y":0,"width":1920,"height":1080,"hidden":false,"minimized":false}]"#.into()),
            }
        }

        #[zbus(name = "ShowOSD")]
        fn show_osd(&self, params: std::collections::HashMap<String, zbus::OwnedVariant>) {
            self.0.lock().unwrap().push(format!("osd level {}", i32::try_from(&params["level"]).unwrap()));
        }
    }

    struct Screenshot(Asked);

    #[zbus::interface(name = "org.cinnamon.Screenshot")]
    impl Screenshot {
        fn screenshot(&self, cursor: bool, file: String, _clipboard: bool) -> (bool, String) {
            std::fs::write(&file, "screen").unwrap();
            self.0.lock().unwrap().push(format!("screen cursor {cursor}"));
            (true, file)
        }

        fn screenshot_window(&self, shadow: bool, cursor: bool, file: String, _clipboard: bool) -> (bool, String) {
            std::fs::write(&file, "window").unwrap();
            self.0.lock().unwrap().push(format!("window shadow {shadow} cursor {cursor}"));
            (true, file)
        }
    }

    #[tokio::test]
    async fn cinnamon_on_wayland_is_asked_over_its_own_bus_names() {
        let env = crate::paths::test_env();
        let Some(bus) = Bus::start() else { return };
        std::env::set_var("DBUS_SESSION_BUS_ADDRESS", &bus.address);
        std::env::set_var("XDG_SESSION_TYPE", "wayland");
        std::env::set_var("WAYLAND_DISPLAY", "wayland-0");
        let asked = Asked::default();
        let _shell = zbus::connection::Builder::address(bus.address.as_str())
            .name("org.Cinnamon")
            .name("org.cinnamon.Screenshot")
            .serve_at("/org/Cinnamon", Shell(asked.clone()))
            .serve_at("/org/cinnamon/Screenshot", Screenshot(asked.clone()))
            .build()
            .await
            .unwrap();

        let windows = list_windows(Profile::Cinnamon).await.unwrap();
        assert_eq!((windows.len(), windows[0].id.as_str(), windows[0].pid, windows[0].focused, windows[0].width), (1, "7", 42, true, 1920));
        assert!(activate_window(Profile::Cinnamon, "7").await.unwrap());
        assert!(!activate_window(Profile::Cinnamon, "8").await.unwrap());
        assert!(activate_window(Profile::Cinnamon, "7\"); evil(\"").await.is_err(), "nothing but a number reaches the shell");
        let shot = env.path().join("shot.png");
        for window in [false, true] {
            screenshot(Profile::Cinnamon, &shot, "DP-1", window, false, || {}).await.unwrap();
            assert_eq!(std::fs::read_to_string(&shot).unwrap(), if window { "window" } else { "screen" });
        }
        show_osd(Profile::Cinnamon, "audio-volume-high-symbolic", "Speakers", Some(0.7)).await.unwrap();
        assert_eq!(asked.lock().unwrap()[3..], ["screen cursor false", "window shadow false cursor false", "osd level 70"]);

        let watcher = tokio::spawn(crate::desktop::fill_screen(Profile::Cinnamon, "", true));
        let looked = || asked.lock().unwrap().iter().filter(|a| *a == super::UNCOVERED).count();
        let by = std::time::Instant::now() + std::time::Duration::from_millis(1700);
        while looked() < 2 && std::time::Instant::now() < by {
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        assert_eq!((looked(), watcher.is_finished()), (2, false), "it asks again after a failure");
        watcher.abort();
    }
}
