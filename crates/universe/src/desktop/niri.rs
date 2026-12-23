use std::collections::{HashMap, HashSet};
use std::process::Stdio;

use serde_json::Value;
use tokio::io::{AsyncBufReadExt, BufReader};

use super::{niri_cursor, run, x11, Toplevel};

pub async fn list_windows() -> Result<Vec<Toplevel>, String> {
    let mut windows = parse_windows(&run("niri", &["msg".into(), "-j".into(), "windows".into()]).await?)?;
    name_x11_owners(&mut windows).await;
    Ok(windows)
}

/// xwayland-satellite drops a full-screen request made before niri has the window. Each new X11 window of the game is put full
/// screen, once, when it says it asked, or when the game's own `setting` does, it is a tile and no window of the game is full screen.
pub async fn fill_screen(cgroup: &str, setting: bool) -> Result<(), String> {
    if niri_cursor::forbids_full_screen() {
        return Ok(());
    }
    let (mut seen, mut full, mut said) = (HashSet::new(), HashSet::new(), String::new());
    while let Err(e) = watch_windows(cgroup, setting, &mut seen, &mut full).await {
        if e != said {
            tracing::warn!("full screen, trying again: {e}");
            said = e;
        }
        tokio::time::sleep(super::WATCH_RETRY).await;
    }
    Ok(())
}

/// Until the event stream ends; a window is `seen` only once it has been dealt with.
async fn watch_windows(cgroup: &str, setting: bool, seen: &mut HashSet<String>, full: &mut HashSet<String>) -> Result<(), String> {
    let mut events = tokio::process::Command::new("niri")
        .args(["msg", "-j", "event-stream"])
        .stdout(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| format!("niri: {e}"))?;
    let mut lines = BufReader::new(events.stdout.take().ok_or("niri: no event stream")?).lines();
    while let Some(line) = lines.next_line().await.map_err(|e| format!("niri msg event-stream: {e}"))? {
        let event: Value = serde_json::from_str(&line).unwrap_or_default();
        let listed = event["WindowsChanged"]["windows"].as_array().into_iter().flatten();
        if listed.chain([&event["WindowOpenedOrChanged"]["window"]]).filter_map(|w| w["id"].as_u64()).all(|id| seen.contains(&id.to_string())) {
            continue;
        }
        let json = run("niri", &["msg".into(), "-j".into(), "windows".into()]).await?;
        let mut windows = parse_windows(&json)?;
        let x11 = name_x11_owners(&mut windows).await;
        let floating: Vec<Value> = serde_json::from_str(&json).unwrap_or_default();
        // Until the X server names its owner, an X11 window is still to be judged.
        let mut new: Vec<_> = windows.iter().zip(&floating).filter(|(w, _)| !seen.contains(&w.id) && !bridged(w)).collect();
        new.sort_by_key(|(w, _)| !x11.get(&w.id).is_some_and(|&(asks, _)| asks));
        for (w, raw) in new {
            if let Some(&(asks, dialog)) = x11.get(&w.id) {
                // niri floats a window of a fixed size, so one that asked may be floating.
                let wanted = asks || setting && !dialog && raw["is_floating"] != true && !windows.iter().any(|w| full.contains(&w.id));
                if wanted && super::pid_in_cgroup(w.pid, cgroup) {
                    // The action toggles: a window already as large as a screen is left alone.
                    let outputs: Value = serde_json::from_str(&run("niri", &["msg".into(), "-j".into(), "outputs".into()]).await?).unwrap_or_default();
                    let covers = outputs
                        .as_object()
                        .into_iter()
                        .flat_map(|o| o.values())
                        .any(|o| (o["logical"]["width"].as_i64(), o["logical"]["height"].as_i64()) == (Some(w.width), Some(w.height)));
                    if !covers {
                        run("niri", &["msg".into(), "action".into(), "fullscreen-window".into(), "--id".into(), w.id.clone()]).await?;
                    }
                    full.insert(w.id.clone());
                }
            }
            seen.insert(w.id.clone());
        }
    }
    Ok(())
}

fn bridged(w: &Toplevel) -> bool {
    std::fs::read(format!("/proc/{}/cmdline", w.pid))
        .is_ok_and(|c| c.split(|b| *b == 0).next().is_some_and(|argv0| String::from_utf8_lossy(argv0).contains("xwayland-satel")))
}

/// niri gives an X11 window the pid of xwayland-satellite, the client it sees: the game's is on the X window. By niri id, each
/// window so named says whether it asks for full screen and whether it is a dialog.
async fn name_x11_owners(windows: &mut [Toplevel]) -> HashMap<String, (bool, bool)> {
    let mut named = HashMap::new();
    if !windows.iter().any(bridged) {
        return named;
    }
    let Some(display) = super::env("DISPLAY") else { return named };
    let x_windows = match x11::root_windows(display).await {
        Ok(w) => w,
        Err(e) => {
            tracing::warn!("niri's X11 windows: {e}");
            return named;
        }
    };
    for window in windows.iter_mut().filter(|w| bridged(w)) {
        if let Some((x, asks, dialog)) = x_windows.iter().find(|(x, ..)| x.pid > 0 && x.title == window.title && x.wm_class == window.wm_class) {
            window.pid = x.pid;
            named.insert(window.id.clone(), (*asks, *dialog));
        }
    }
    named
}

/// Before 25.05 a window carries no `layout`: its size is unknown, not zero.
pub fn parse_windows(json: &str) -> Result<Vec<Toplevel>, String> {
    let windows: Vec<Value> = serde_json::from_str(json).map_err(|e| format!("niri msg windows: {e}"))?;
    Ok(windows
        .iter()
        .map(|w| {
            let size = &w["layout"]["window_size"];
            Toplevel {
                id: w["id"].as_u64().unwrap_or(0).to_string(),
                pid: w["pid"].as_i64().unwrap_or(0),
                wm_class: w["app_id"].as_str().map(String::from),
                title: w["title"].as_str().map(String::from),
                focused: w["is_focused"].as_bool().unwrap_or(false),
                width: size[0].as_i64().unwrap_or(1),
                height: size[1].as_i64().unwrap_or(1),
                ..Default::default()
            }
        })
        .collect())
}

pub async fn focused_output() -> Result<(i64, i64), String> {
    parse_output(&run("niri", &["msg".into(), "-j".into(), "focused-output".into()]).await?)
}

fn parse_output(json: &str) -> Result<(i64, i64), String> {
    let output: Value = serde_json::from_str(json).map_err(|e| format!("niri msg focused-output: {e}"))?;
    let size = |key: &str| output["logical"][key].as_i64();
    size("width").zip(size("height")).ok_or_else(|| "niri has no focused output".into())
}

pub async fn activate_window(id: &str) -> Result<bool, String> {
    let id: u64 = id.parse().map_err(|_| format!("not a niri window id: {id}"))?;
    if !list_windows().await?.iter().any(|w| w.id == id.to_string()) {
        return Ok(false);
    }
    run("niri", &["msg".into(), "action".into(), "focus-window".into(), "--id".into(), id.to_string()]).await?;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use std::io::BufRead;
    use std::os::unix::fs::PermissionsExt;
    use std::os::unix::process::CommandExt;
    use std::process::{Command, Stdio};

    use x11rb::connection::Connection;
    use x11rb::protocol::xproto::{AtomEnum, ConnectionExt, CreateWindowAux, PropMode, WindowClass};
    use x11rb::wrapper::ConnectionExt as _;

    use super::*;

    #[test]
    fn a_window_without_a_layout_still_counts_as_one_to_focus() {
        let json = r#"[
            {"id":7,"title":"Game","app_id":"steam_app_1","pid":42,"workspace_id":1,"is_focused":true,"is_floating":false,"layout":{"window_size":[2560,1440]}},
            {"id":8,"title":null,"app_id":"portal","pid":null,"workspace_id":1,"is_focused":false,"is_floating":false}
        ]"#;
        let windows = parse_windows(json).unwrap();
        assert_eq!((windows[0].id.as_str(), windows[0].pid, windows[0].width, windows[0].height), ("7", 42, 2560, 1440));
        assert!(windows[0].focused);
        assert_eq!((windows[1].pid, windows[1].width, windows[1].height), (0, 1, 1));
        let output = r#"{"name":"DP-1","modes":[{"width":3840,"height":2160}],"logical":{"x":0,"y":0,"width":2560,"height":1440,"scale":1.5}}"#;
        assert_eq!(parse_output(output), Ok((windows[0].width, windows[0].height)), "a game that fills its output is all its shot holds");
        assert!(parse_output("null").is_err());
    }

    /// An X server, xwayland-satellite's stand-in and a niri that lists `windows` (title, app id, floating) as the bridge's.
    struct Bridged {
        env: crate::paths::TestEnv,
        children: Vec<std::process::Child>,
        /// X destroys a client's windows with its connection.
        _x: x11rb::rust_connection::RustConnection,
    }

    impl Bridged {
        /// Each X window is owned by this test's own process; `asks` sets the state a game writes before the window is mapped.
        fn start(windows: &[(&str, bool, bool)]) -> Option<Bridged> {
            let env = crate::paths::test_env();
            let mut server = match Command::new("Xvfb").args(["-displayfd", "1", "-nolisten", "tcp"]).stdout(Stdio::piped()).stderr(Stdio::null()).spawn() {
                Ok(server) => server,
                Err(e) => return crate::testbus::server_missing(&format!("Xvfb is not on PATH (the xvfb package): {e}")),
            };
            let mut number = String::new();
            std::io::BufReader::new(server.stdout.take().unwrap()).read_line(&mut number).unwrap();
            if number.trim().is_empty() {
                let _ = server.kill();
                let _ = server.wait();
                return crate::testbus::server_missing("Xvfb exited before naming its display");
            }
            let display = format!(":{}", number.trim());
            // It stands in for niri too: the socket names its pid, and its environment the config.
            let mut bridge = Command::new("sh");
            bridge.arg0("xwayland-satellite").arg("-s").env("NIRI_CONFIG", env.path().join("config.kdl")).stdin(Stdio::piped());
            let bridge = bridge.spawn().unwrap();
            while !std::fs::read(format!("/proc/{}/cmdline", bridge.id())).unwrap().starts_with(b"xwayland") {
                std::thread::yield_now();
            }

            let (x, screen) = x11rb::connect(Some(&display)).unwrap();
            let atom = |name: &str| x.intern_atom(false, name.as_bytes()).unwrap().reply().unwrap().atom;
            let mut listed = Vec::new();
            for (i, (title, floating, asks)) in windows.iter().enumerate() {
                let window = x.generate_id().unwrap();
                let root = x.setup().roots[screen].root;
                x.create_window(0, window, root, 0, 0, 64, 64, 0, WindowClass::INPUT_OUTPUT, 0, &CreateWindowAux::new()).unwrap();
                x.change_property8(PropMode::REPLACE, window, AtomEnum::WM_NAME, AtomEnum::STRING, title.as_bytes()).unwrap();
                x.change_property8(PropMode::REPLACE, window, AtomEnum::WM_CLASS, AtomEnum::STRING, format!("x\0{title}\0").as_bytes()).unwrap();
                x.change_property32(PropMode::REPLACE, window, atom("_NET_WM_PID"), AtomEnum::CARDINAL, &[std::process::id()]).unwrap();
                if *title == "Settings" {
                    x.change_property32(PropMode::REPLACE, window, atom("WM_TRANSIENT_FOR"), AtomEnum::WINDOW, &[root]).unwrap();
                }
                if *asks {
                    x.change_property32(PropMode::REPLACE, window, atom("_NET_WM_STATE"), AtomEnum::ATOM, &[atom("_NET_WM_STATE_FULLSCREEN")]).unwrap();
                }
                listed.push(serde_json::json!({"id": i + 1, "title": title, "app_id": title, "pid": bridge.id(), "is_floating": floating,
                    "layout": {"window_size": [950, 1050]}}));
            }
            x.sync().unwrap();

            // The stream opens on every window, then tells one of them changed.
            std::fs::write(env.path().join("windows"), serde_json::Value::from(listed.clone()).to_string()).unwrap();
            let events = format!(
                "{}\n{}\n",
                serde_json::json!({"WindowsChanged": {"windows": listed}}),
                serde_json::json!({"WindowOpenedOrChanged": {"window": listed[0]}})
            );
            std::fs::write(env.path().join("events"), events).unwrap();
            let dir = env.path().display();
            let niri = env.path().join("niri");
            let script = format!(
                "#!/bin/sh\ncase \"$*\" in\n*event-stream) cat {dir}/events ;;\n*outputs) echo '{{\"DP-1\":{{\"logical\":{{\"width\":1920,\"height\":1080}}}}}}' ;;\n*windows) cat {dir}/windows ;;\n*) [ -e {dir}/failed ] || {{ touch {dir}/failed; exit 1; }}\necho \"$*\" >> {dir}/told ;;\nesac\n"
            );
            std::fs::write(&niri, script).unwrap();
            std::fs::set_permissions(&niri, std::fs::Permissions::from_mode(0o755)).unwrap();
            std::env::set_var("PATH", format!("{}:{}", env.path().display(), std::env::var("PATH").unwrap()));
            std::env::set_var("DISPLAY", &display);
            std::env::set_var("NIRI_SOCKET", env.path().join(format!("niri.wayland-1.{}.sock", bridge.id())));
            Some(Bridged { env, children: vec![bridge, server], _x: x })
        }

        /// The window ids niri was told to put full screen.
        async fn fill(&self, setting: bool) -> Vec<String> {
            let _ = std::fs::remove_file(self.env.path().join("told"));
            let cgroup = std::fs::read_to_string("/proc/self/cgroup").unwrap();
            fill_screen(cgroup.trim().rsplit(':').next().unwrap(), setting).await.unwrap();
            let told = std::fs::read_to_string(self.env.path().join("told")).unwrap_or_default();
            told.lines().map(|l| l.strip_prefix("msg action fullscreen-window --id ").unwrap().to_string()).collect()
        }
    }

    impl Drop for Bridged {
        fn drop(&mut self) {
            for child in &mut self.children {
                let _ = child.kill();
                let _ = child.wait();
            }
        }
    }

    #[tokio::test]
    async fn an_x11_games_window_left_in_a_tile_is_put_full_screen_once() {
        let windows = [("Asked", false, true), ("Launcher", false, false), ("Dialog", true, false), ("Fixed", true, true)];
        let Some(niri) = Bridged::start(&windows) else { return };
        let windows = crate::desktop::list_windows(crate::desktop::Profile::Niri).await.unwrap();
        assert!(windows.iter().all(|w| w.pid == i64::from(std::process::id())), "the game's pid, not the bridge's: {windows:?}");
        assert_eq!(niri.fill(false).await, ["1", "4"], "those that asked, floating or not, once however often they change, a failed action tried again");
        assert_eq!(niri.fill(true).await, ["1", "4"], "the game has its full screen: its launcher stays a tile");

        std::fs::write(niri.env.path().join("config.kdl"), "window-rule { open-fullscreen false; }\n").unwrap();
        assert!(niri.fill(true).await.is_empty(), "the user's rule stands");
    }

    #[tokio::test]
    async fn the_games_fullscreen_setting_fills_its_own_window_and_no_dialog() {
        let Some(niri) = Bridged::start(&[("Settings", false, false), ("Game", false, false), ("Launcher", false, false)]) else { return };
        assert_eq!(niri.fill(true).await, ["2"]);
    }
}
