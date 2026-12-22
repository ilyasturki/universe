use serde_json::Value;

use super::{run, x11, Toplevel};

pub async fn list_windows() -> Result<Vec<Toplevel>, String> {
    let mut windows = parse_windows(&run("niri", &["msg".into(), "-j".into(), "windows".into()]).await?)?;
    name_x11_owners(&mut windows).await;
    Ok(windows)
}

/// niri gives an X11 window the pid of xwayland-satellite, the client it sees: the game's is on the X window.
async fn name_x11_owners(windows: &mut [Toplevel]) {
    let bridged = |w: &Toplevel| {
        std::fs::read(format!("/proc/{}/cmdline", w.pid))
            .is_ok_and(|c| c.split(|b| *b == 0).next().is_some_and(|argv0| String::from_utf8_lossy(argv0).contains("xwayland-satel")))
    };
    if !windows.iter().any(bridged) {
        return;
    }
    let Some(display) = super::env("DISPLAY") else { return };
    let x_windows = match x11::root_windows(display).await {
        Ok(w) => w,
        Err(e) => return tracing::warn!("niri's X11 windows: {e}"),
    };
    for window in windows.iter_mut().filter(|w| bridged(w)) {
        if let Some(x) = x_windows.iter().find(|x| x.pid > 0 && x.title == window.title && x.wm_class == window.wm_class) {
            window.pid = x.pid;
        }
    }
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
    use std::os::unix::process::CommandExt;
    use std::process::Stdio;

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

    #[tokio::test]
    async fn an_x11_games_window_carries_its_pid_not_the_bridges() {
        use std::os::unix::fs::PermissionsExt;
        use x11rb::connection::Connection;
        use x11rb::protocol::xproto::{AtomEnum, ConnectionExt, CreateWindowAux, PropMode, WindowClass};
        use x11rb::wrapper::ConnectionExt as _;

        let env = crate::paths::test_env();
        let mut server =
            match std::process::Command::new("Xvfb").args(["-displayfd", "1", "-nolisten", "tcp"]).stdout(Stdio::piped()).stderr(Stdio::null()).spawn() {
                Ok(server) => server,
                Err(e) => return crate::testbus::server_missing(&format!("Xvfb is not on PATH (the xvfb package): {e}")).unwrap_or(()),
            };
        let mut number = String::new();
        std::io::BufReader::new(server.stdout.take().unwrap()).read_line(&mut number).unwrap();
        let display = format!(":{}", number.trim());

        let (x, screen) = x11rb::connect(Some(&display)).unwrap();
        let window = x.generate_id().unwrap();
        x.create_window(0, window, x.setup().roots[screen].root, 0, 0, 64, 64, 0, WindowClass::INPUT_OUTPUT, 0, &CreateWindowAux::new()).unwrap();
        x.change_property8(PropMode::REPLACE, window, AtomEnum::WM_NAME, AtomEnum::STRING, b"Legacy").unwrap();
        x.change_property8(PropMode::REPLACE, window, AtomEnum::WM_CLASS, AtomEnum::STRING, b"legacy\0Legacy\0").unwrap();
        let wm_pid = x.intern_atom(false, b"_NET_WM_PID").unwrap().reply().unwrap().atom;
        x.change_property32(PropMode::REPLACE, window, wm_pid, AtomEnum::CARDINAL, &[4242]).unwrap();
        x.sync().unwrap();

        let mut bridge = std::process::Command::new("sh").arg0("xwayland-satellite").args(["-c", "read _"]).stdin(Stdio::piped()).spawn().unwrap();
        while !std::fs::read(format!("/proc/{}/cmdline", bridge.id())).unwrap().starts_with(b"xwayland") {
            std::thread::yield_now();
        }
        let niri = env.path().join("niri");
        let answer = format!(r#"[{{"id":1,"title":"Legacy","app_id":"Legacy","pid":{},"is_focused":true}}]"#, bridge.id());
        std::fs::write(&niri, format!("#!/bin/sh\necho '{answer}'\n")).unwrap();
        std::fs::set_permissions(&niri, std::fs::Permissions::from_mode(0o755)).unwrap();
        std::env::set_var("PATH", format!("{}:{}", env.path().display(), std::env::var("PATH").unwrap()));
        std::env::set_var("DISPLAY", &display);

        let windows = crate::desktop::list_windows(crate::desktop::Profile::Niri).await;
        for child in [&mut bridge, &mut server] {
            child.kill().unwrap();
            child.wait().unwrap();
        }
        assert_eq!(windows.unwrap()[0].pid, 4242);
    }
}
