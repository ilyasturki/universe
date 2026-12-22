//! niri hides the resting pointer from its config alone: while a game runs outside gamescope, niri 26.04 is told to load a
//! file of Universe's own that includes the user's and adds the delay.

use std::path::{Path, PathBuf};

use super::{output, CursorUndo, CURSOR_IDLE_S};

/// niri refuses an include this deep, so nothing past it is read either.
const INCLUDE_LIMIT: usize = 10;

pub async fn hide_cursor() -> Result<CursorUndo, String> {
    let Some(socket) = std::env::var("NIRI_SOCKET").ok().filter(|s| !s.is_empty()) else { return Ok(CursorUndo::Nothing) };
    let config = config_of(&socket)?;
    let found = read_config(&config)?;
    if found.hides {
        return Ok(CursorUndo::Nothing);
    }
    let dir = crate::paths::runtime_dir();
    std::fs::create_dir_all(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let overlay = dir.join("niri-cursor.kdl");
    std::fs::write(&overlay, overlay_text(&config, found.bare_border)).map_err(|e| format!("{}: {e}", overlay.display()))?;
    let path = overlay.to_string_lossy().into_owned();
    // A file niri refuses would put its error popup on the screen: checked first.
    let loaded = async {
        niri(&socket, &["validate", "--config", &path]).await?;
        load(&socket, &path).await
    };
    if let Err(e) = loaded.await {
        let _ = std::fs::remove_file(&overlay);
        return Err(format!("niri older than 26.04 hides the pointer only inside gamescope: {e}"));
    }
    Ok(CursorUndo::Niri { socket, config: config.to_string_lossy().into_owned(), overlay: path })
}

/// niri stops reloading once the file it watches is gone, so the overlay is deleted only after the user's is back, or with its niri.
pub async fn restore_cursor(socket: &str, config: &str, overlay: &str) -> Result<(), String> {
    if Path::new(socket).exists() {
        load(socket, config).await?;
    }
    match std::fs::remove_file(overlay) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(format!("{overlay}: {e}")),
        _ => Ok(()),
    }
}

/// Whether a window rule of the user's keeps windows out of full screen.
pub fn forbids_full_screen() -> bool {
    let socket = std::env::var("NIRI_SOCKET").unwrap_or_default();
    config_of(&socket).and_then(|config| read_config(&config)).is_ok_and(|found| found.windowed_rule)
}

/// Whether this niri takes a config file at runtime.
pub fn loads_configs() -> bool {
    let asked = std::process::Command::new("niri").args(["msg", "action", "load-config-file", "--help"]).output();
    asked.is_ok_and(|out| out.status.success())
}

async fn load(socket: &str, path: &str) -> Result<(), String> {
    niri(socket, &["msg", "action", "load-config-file", "--path", path]).await
}

/// `niri msg` talks to the compositor `NIRI_SOCKET` names: the one the undo was noted on, whatever process runs it.
async fn niri(socket: &str, args: &[&str]) -> Result<(), String> {
    output(tokio::process::Command::new("niri").args(args).env("NIRI_SOCKET", socket), "niri", args[0]).await.map(drop)
}

/// The file niri reads, asked of its process: `-c`, else `NIRI_CONFIG`, else the user's, else the system's. The socket is
/// named `niri.<display>.<pid>.sock`.
fn config_of(socket: &str) -> Result<PathBuf, String> {
    let name = Path::new(socket).file_name().and_then(|n| n.to_str()).unwrap_or_default();
    let pid: u32 = name
        .strip_suffix(".sock")
        .and_then(|n| n.rsplit('.').next())
        .and_then(|p| p.parse().ok())
        .ok_or_else(|| format!("no pid in niri's socket {socket}"))?;
    let proc = PathBuf::from(format!("/proc/{pid}"));
    let read = |file: &str| -> Result<Vec<String>, String> {
        let bytes = std::fs::read(proc.join(file)).map_err(|e| format!("niri's {file}: {e}"))?;
        Ok(bytes.split(|b| *b == 0).map(|w| String::from_utf8_lossy(w).into_owned()).collect())
    };
    let args = read("cmdline")?;
    let environ = read("environ")?;
    let var = |key: &str| environ.iter().find_map(|v| v.strip_prefix(key)?.strip_prefix('=')).filter(|v| !v.is_empty()).map(PathBuf::from);
    let flag = args.iter().enumerate().skip(1).find_map(|(i, a)| match a.as_str() {
        "-c" | "--config" => args.get(i + 1).cloned(),
        a => a.strip_prefix("--config=").map(String::from),
    });
    let config = match flag.map(PathBuf::from).or_else(|| var("NIRI_CONFIG")) {
        Some(named) => std::fs::read_link(proc.join("cwd")).map(|cwd| cwd.join(&named)).unwrap_or(named),
        None => var("XDG_CONFIG_HOME")
            .or_else(|| var("HOME").map(|home| home.join(".config")))
            .map(|dir| dir.join("niri/config.kdl"))
            .filter(|p| p.exists())
            .unwrap_or_else(|| "/etc/niri/config.kdl".into()),
    };
    Ok(config)
}

fn overlay_text(config: &Path, bare_border: bool) -> String {
    let path = config.to_string_lossy().replace('\\', "\\\\").replace('"', "\\\"");
    let mut text = format!("include \"{path}\"\ncursor {{ hide-after-inactive-ms {}; }}\n", CURSOR_IDLE_S * 1000);
    // niri turns a bare `layout { border {} }` on in the main file alone: included, it would turn off.
    if bare_border {
        text.push_str("layout { border { on; }; }\n");
    }
    text
}

#[derive(Debug, Default, PartialEq)]
struct Found {
    hides: bool,
    bare_border: bool,
    windowed_rule: bool,
}

fn read_config(path: &Path) -> Result<Found, String> {
    let text = std::fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let mut found = Found::default();
    scan(path, &text, 0, &mut found);
    Ok(found)
}

fn scan(path: &Path, text: &str, depth: usize, found: &mut Found) {
    let nodes = parse(&mut text.chars().peekable());
    for node in &nodes {
        let child = |name: &str| node.children.iter().find(|c| c.name == name);
        match node.name.as_str() {
            "cursor" => found.hides |= child("hide-after-inactive-ms").is_some(),
            "window-rule" => found.windowed_rule |= child("open-fullscreen").is_some_and(|c| c.args == ["false"]),
            "layout" if depth == 0 => found.bare_border |= child("border").is_some_and(|b| !b.children.iter().any(|c| c.name == "on" || c.name == "off")),
            "include" if depth < INCLUDE_LIMIT => {
                let Some(named) = node.args.first() else { continue };
                let included = match Path::new(named).strip_prefix("~") {
                    Ok(rest) => std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default().join(rest),
                    Err(_) => path.parent().unwrap_or(Path::new("/")).join(named),
                };
                if let Ok(text) = std::fs::read_to_string(&included) {
                    scan(&included, &text, depth + 1, found);
                }
            }
            _ => {}
        }
    }
}

/// As much of KDL as tells which settings a file makes: each node's name, plain arguments and children, comments left out.
struct Node {
    name: String,
    args: Vec<String>,
    children: Vec<Node>,
}

type Chars<'a> = std::iter::Peekable<std::str::Chars<'a>>;

fn parse(text: &mut Chars) -> Vec<Node> {
    let mut nodes = Vec::new();
    loop {
        skip(text, true);
        match text.peek() {
            None => return nodes,
            Some('}') => {
                text.next();
                return nodes;
            }
            Some(';') => {
                text.next();
            }
            Some(_) => {
                let dropped = slashdash(text);
                let node = parse_node(text);
                if !dropped {
                    nodes.push(node);
                }
            }
        }
    }
}

fn parse_node(text: &mut Chars) -> Node {
    let mut node = Node { name: word(text).0, args: Vec::new(), children: Vec::new() };
    loop {
        skip(text, false);
        let dropped = slashdash(text);
        match text.peek() {
            None | Some('\n' | ';' | '}') => return node,
            Some('{') => {
                text.next();
                let children = parse(text);
                if !dropped {
                    node.children = children;
                }
            }
            Some(_) => {
                let (value, property) = word(text);
                if !dropped && !property {
                    node.args.push(value);
                }
            }
        }
    }
}

/// `/-` drops the node, argument or block that follows.
fn slashdash(text: &mut Chars) -> bool {
    let mut ahead = text.clone();
    let there = ahead.next() == Some('/') && ahead.next() == Some('-');
    if there {
        *text = ahead;
        skip(text, true);
    }
    there
}

/// Blanks and comments, line ends too between nodes; a `\` carries a node onto the next line.
fn skip(text: &mut Chars, lines: bool) {
    while let Some(&c) = text.peek() {
        let mut ahead = text.clone();
        ahead.next();
        match (c, ahead.peek()) {
            ('\n', _) if !lines => return,
            (c, _) if c.is_whitespace() => {
                text.next();
            }
            ('\\', _) => {
                text.next();
                skip(text, false);
                text.next_if_eq(&'\n');
            }
            ('/', Some('/')) => while text.next_if(|c| *c != '\n').is_some() {},
            ('/', Some('*')) => {
                text.nth(1);
                let (mut depth, mut last) = (1, ' ');
                for c in text.by_ref() {
                    match (last, c) {
                        ('/', '*') => (depth, last) = (depth + 1, ' '),
                        ('*', '/') => (depth, last) = (depth - 1, ' '),
                        _ => last = c,
                    }
                    if depth == 0 {
                        break;
                    }
                }
            }
            _ => return,
        }
    }
}

/// A name or a value, quoted, raw or bare, and whether it is a `key=value` property.
fn word(text: &mut Chars) -> (String, bool) {
    let mut out = String::new();
    let mut property = false;
    loop {
        match text.peek().copied() {
            Some('"') => {
                text.next();
                while let Some(c) = text.next().filter(|c| *c != '"') {
                    out.extend(if c == '\\' { text.next() } else { Some(c) });
                }
            }
            Some('r' | '#') if raw(text, &mut out) => {}
            Some('=') => {
                text.next();
                property = true;
            }
            Some(c) if !c.is_whitespace() && !"{};\\".contains(c) => {
                text.next();
                out.push(c);
            }
            _ => return (out, property),
        }
    }
}

/// `r"…"`, `r#"…"#` and KDL 2's `#"…"#`: no escapes, ended by the quote and as many `#`.
fn raw(text: &mut Chars, out: &mut String) -> bool {
    let mut ahead = text.clone();
    ahead.next_if_eq(&'r');
    let mut hashes = 0;
    while ahead.next_if_eq(&'#').is_some() {
        hashes += 1;
    }
    if ahead.next() != Some('"') {
        return false;
    }
    while let Some(c) = ahead.next() {
        let mut end = ahead.clone();
        if c == '"' && (0..hashes).all(|_| end.next() == Some('#')) {
            ahead = end;
            break;
        }
        out.push(c);
    }
    *text = ahead;
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(text: &str) -> Found {
        let mut found = Found::default();
        scan(Path::new("/nowhere/config.kdl"), text, 0, &mut found);
        found
    }

    #[test]
    fn the_users_own_delay_is_seen_and_a_commented_one_is_not() {
        assert!(found("cursor {\n    hide-after-inactive-ms 1000\n}\n").hides);
        assert!(found("input { }; cursor { xcursor-size 24; hide-after-inactive-ms 500; }").hides);
        for text in [
            "cursor {\n    // hide-after-inactive-ms 1000\n}\n",
            "/* cursor { hide-after-inactive-ms 1; } /* nested */ still a comment */",
            "/-cursor {\n    hide-after-inactive-ms 1000\n}\n",
            "cursor { /-hide-after-inactive-ms 1000; }",
            "cursor /-{ hide-after-inactive-ms 1000; }",
            "binds { Mod+H { spawn \"sh\" \"-c\" \"echo } cursor { hide-after-inactive-ms\"; }; }",
            "window-rule { match title=r#\"cursor { \"#; }",
            "cursor { hide-when-typing; }",
        ] {
            assert!(!found(text).hides, "{text}");
        }
        assert!(found("spawn-at-startup \"a\\\"b\" \\\n  \"c\"\ncursor { hide-after-inactive-ms 1; }").hides, "past quotes and a continued line");
    }

    #[test]
    fn a_border_left_bare_in_the_main_file_is_kept_on() {
        assert!(found("layout { gaps 4; border { width 4; }; }").bare_border);
        for text in ["layout { border { off; }; }", "layout { border { on; width 4; }; }", "layout { gaps 4; }", ""] {
            assert!(!found(text).bare_border, "{text}");
        }
        let text = overlay_text(Path::new("/h/a \"b\"/config.kdl"), true);
        assert!(text.starts_with("include \"/h/a \\\"b\\\"/config.kdl\"\n") && text.contains("border { on; }"), "{text}");
        assert!(!overlay_text(Path::new("/c.kdl"), false).contains("border"));
    }

    /// A niri of its own config file, and the `niri` command: it logs what it is told, and refuses what `refuses` names.
    struct Niri {
        env: crate::paths::TestEnv,
        running: std::process::Child,
        socket: PathBuf,
    }

    impl Niri {
        fn start(config: &str, refuses: &str) -> Niri {
            let env = crate::paths::test_env();
            let dir = env.path().to_path_buf();
            std::fs::write(dir.join("config.kdl"), config).unwrap();
            let log = dir.join("niri.log");
            let shim = format!("#!/bin/sh\necho \"$NIRI_SOCKET $*\" >> '{}'\ncase \"$*\" in *'{refuses}'*) exit 2 ;; esac\n", log.display());
            std::fs::write(dir.join("niri"), shim).unwrap();
            std::fs::set_permissions(dir.join("niri"), std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
            std::env::set_var("PATH", format!("{}:{}", dir.display(), std::env::var("PATH").unwrap_or_default()));
            std::fs::write(dir.join("compositor"), "read line\n").unwrap();
            let running = std::process::Command::new("sh")
                .args(["compositor", "--config", "config.kdl"])
                .current_dir(&dir)
                .stdin(std::process::Stdio::piped())
                .spawn()
                .unwrap();
            // `spawn` returns before the kernel has laid out the new command line.
            let cmdline = format!("/proc/{}/cmdline", running.id());
            while !std::fs::read(&cmdline).unwrap().ends_with(b"config.kdl\0") {
                std::thread::yield_now();
            }
            let socket = dir.join(format!("niri.wayland-1.{}.sock", running.id()));
            std::fs::write(&socket, "").unwrap();
            std::env::set_var("NIRI_SOCKET", &socket);
            Niri { env, running, socket }
        }

        fn told(&self) -> Vec<String> {
            let text = std::fs::read_to_string(self.env.path().join("niri.log")).unwrap_or_default();
            let socket = format!("{} ", self.socket.display());
            // The keyboard's probe, which other tests run beside this one, asks the same `niri`.
            let ours = text.lines().filter(|l| !l.ends_with("keyboard-layouts"));
            ours.map(|l| l.strip_prefix(&socket).expect("told on the niri it was started on").to_string()).collect()
        }
    }

    impl Drop for Niri {
        fn drop(&mut self) {
            let _ = self.running.kill();
            let _ = self.running.wait();
        }
    }

    #[tokio::test]
    async fn niri_loads_a_file_that_includes_the_users_and_gets_theirs_back() {
        let niri = Niri::start("layout { gaps 4; }\n", "never");
        let user = niri.env.path().join("config.kdl");
        let undo = hide_cursor().await.unwrap();
        let CursorUndo::Niri { socket, config, overlay } = undo else { panic!("{undo:?}") };
        assert_eq!(Path::new(&config), user);
        let written = std::fs::read_to_string(&overlay).unwrap();
        assert!(written.contains(&format!("include \"{}\"", user.display())) && written.contains("hide-after-inactive-ms 5000"), "{written}");
        assert_eq!(niri.told(), [format!("validate --config {overlay}"), format!("msg action load-config-file --path {overlay}")]);
        // Put back from a process that has another niri's socket, or none.
        std::env::remove_var("NIRI_SOCKET");
        restore_cursor(&socket, &config, &overlay).await.unwrap();
        assert_eq!(niri.told()[2], format!("msg action load-config-file --path {config}"));
        assert!(!Path::new(&overlay).exists());
        assert_eq!(std::fs::read_to_string(user).unwrap(), "layout { gaps 4; }\n", "the user's file is never written");
    }

    #[tokio::test]
    async fn a_delay_set_in_an_included_file_is_left_alone() {
        let niri = Niri::start("include \"cursor.kdl\"\n", "never");
        std::fs::write(niri.env.path().join("cursor.kdl"), "cursor { hide-after-inactive-ms 9000; }\n").unwrap();
        assert_eq!(hide_cursor().await.unwrap(), CursorUndo::Nothing);
        assert!(niri.told().is_empty());
    }

    #[tokio::test]
    async fn a_niri_with_no_such_action_keeps_its_config_and_nothing_stays() {
        let niri = Niri::start("", "load-config-file");
        assert!(hide_cursor().await.is_err());
        assert!(!crate::paths::runtime_dir().join("niri-cursor.kdl").exists());
        assert_eq!(niri.told().len(), 2);
    }

    #[tokio::test]
    async fn a_niri_that_is_gone_leaves_only_the_file_to_remove() {
        let niri = Niri::start("", "never");
        let CursorUndo::Niri { socket, config, overlay } = hide_cursor().await.unwrap() else { panic!() };
        std::fs::remove_file(&niri.socket).unwrap();
        restore_cursor(&socket, &config, &overlay).await.unwrap();
        assert!(!Path::new(&overlay).exists());
        assert_eq!(niri.told().len(), 2, "nothing to tell");
    }
}
