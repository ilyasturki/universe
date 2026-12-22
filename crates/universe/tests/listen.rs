//! `universe listen` on a private PipeWire: a loopback whose sink a recorded question is played into, its source the
//! microphone. The engine and the model come from a local server, the engine a shim that keeps the audio it was given.
use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use sha2::Digest;

#[path = "../src/testbus/mod.rs"]
#[allow(dead_code)]
mod testbus;

const WAIT: Duration = Duration::from_secs(20);
const QUESTION: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/voice/question.wav");
const SHIM: &str = "#!/bin/sh\necho $$ > \"$HEARD/pid\"\necho \"$@\" > \"$HEARD/args\"\ncat > \"$HEARD/heard.wav\"\necho ' Where do I find Sudo Wooto?'\n";

/// PipeWire and WirePlumber of the test's own, with no device of the machine in them.
struct Sound {
    daemons: Vec<Child>,
    runtime: PathBuf,
}

impl Sound {
    fn start(dir: &Path) -> Option<Sound> {
        for bin in ["pipewire", "wireplumber", "pw-record", "pw-play", "pw-dump", "pw-cli"] {
            if !std::env::split_paths(&std::env::var_os("PATH").unwrap_or_default()).any(|d| d.join(bin).is_file()) {
                return testbus::server_missing(&format!("{bin} runs or drives the test's private PipeWire and is not on PATH"));
            }
        }
        let runtime = dir.join("pipewire");
        std::fs::create_dir_all(&runtime).unwrap();
        let conf = dir.join("pipewire.conf");
        std::fs::write(
            &conf,
            r#"context.properties = { core.daemon = true, core.name = universe-test, support.dbus = false }
context.spa-libs = { audio.convert.* = audioconvert/libspa-audioconvert, support.* = support/libspa-support }
context.modules = [
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-metadata }
    { name = libpipewire-module-client-node }
    { name = libpipewire-module-adapter }
    { name = libpipewire-module-spa-node-factory }
    { name = libpipewire-module-link-factory }
    { name = libpipewire-module-session-manager }
    { name = libpipewire-module-access }
    { name = libpipewire-module-loopback, args = { node.description = "Test mic", audio.position = [ MONO ],
        capture.props = { node.name = feed, media.class = Audio/Sink, node.group = test },
        playback.props = { node.name = mic, media.class = Audio/Source, node.group = test } } }
]
context.objects = [
    { factory = spa-node-factory, args = { factory.name = support.node.driver, node.name = test-driver, node.group = test, priority.driver = 8000 } }
]
"#,
        )
        .unwrap();
        let fragments = dir.join("wireplumber-config/wireplumber/wireplumber.conf.d");
        std::fs::create_dir_all(&fragments).unwrap();
        std::fs::write(
            fragments.join("99-test.conf"),
            "wireplumber.profiles = { main = { monitor.alsa = disabled, monitor.alsa-midi = disabled, monitor.bluez = disabled, monitor.bluez-midi = disabled, monitor.v4l2 = disabled, monitor.libcamera = disabled } }\n",
        )
        .unwrap();
        let mut sound = Sound { daemons: Vec::new(), runtime };
        for (bin, args) in [("pipewire", vec!["-c", conf.to_str().unwrap()]), ("wireplumber", vec![])] {
            let mut cmd = Command::new(bin);
            sound.env(&mut cmd).args(args);
            cmd.env("HOME", dir).env("XDG_CONFIG_HOME", dir.join("wireplumber-config")).env("XDG_STATE_HOME", dir.join("wireplumber-state"));
            cmd.env("DBUS_SESSION_BUS_ADDRESS", "disabled:").stdout(Stdio::null()).stderr(Stdio::null());
            sound.daemons.push(cmd.spawn().unwrap());
            std::thread::sleep(Duration::from_millis(100));
        }
        let up = Instant::now();
        while !sound.inputs().iter().any(|i| i.id == "mic" && i.current) {
            if up.elapsed() > WAIT {
                return testbus::server_missing("the test's private PipeWire never came up");
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        Some(sound)
    }

    fn env<'a>(&self, cmd: &'a mut Command) -> &'a mut Command {
        // A dev shell's LD_LIBRARY_PATH carries its own libpipewire, whose modules another build of the daemon cannot load.
        cmd.env("PIPEWIRE_RUNTIME_DIR", &self.runtime).env("PIPEWIRE_REMOTE", "universe-test").env_remove("LD_LIBRARY_PATH")
    }

    fn dump(&self) -> String {
        String::from_utf8_lossy(&self.env(&mut Command::new("pw-dump")).output().unwrap().stdout).into_owned()
    }

    fn inputs(&self) -> Vec<universe::sound::Input> {
        universe::sound::Graph::parse(&self.dump()).map(|g| g.inputs()).unwrap_or_default()
    }

    fn play(&self, wav: &str) {
        let mut play = Command::new("pw-play");
        // Not --target, which PipeWire 0.3.48 takes only as an id.
        play.arg(wav).env("PIPEWIRE_PROPS", "{ node.target = feed target.object = feed }");
        assert!(self.env(&mut play).status().unwrap().success());
    }

    fn unplug(&self) {
        let nodes: Vec<Value> = serde_json::from_str(&self.dump()).unwrap();
        let mic = nodes.iter().find(|n| n["info"]["props"]["node.name"] == "mic").expect("the microphone");
        assert!(self.env(&mut Command::new("pw-cli")).args(["destroy", &mic["id"].to_string()]).status().unwrap().success());
    }
}

impl Drop for Sound {
    fn drop(&mut self) {
        for daemon in self.daemons.iter_mut().rev() {
            let _ = daemon.kill();
            let _ = daemon.wait();
        }
    }
}

struct Server {
    catalogue: Value,
    /// The next download of the model stops halfway.
    cut: Arc<AtomicBool>,
    /// The `Range` header of each download of the model.
    ranges: Arc<Mutex<Vec<String>>>,
}

fn server() -> Server {
    let mut engine = tar::Builder::new(flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast()));
    let mut header = tar::Header::new_gnu();
    header.set_size(SHIM.len() as u64);
    header.set_mode(0o755);
    header.set_cksum();
    engine.append_data(&mut header, "whisper-bin-test/parakeet-cli", SHIM.as_bytes()).unwrap();
    let engine = engine.into_inner().unwrap().finish().unwrap();
    let model = vec![7u8; 1 << 20];

    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let entry = |name: &str, bin: &str, path: &str, bytes: &[u8], format: &str, program: &str| {
        let sha: String = sha2::Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect();
        json!({"name": name, "kind": "tool", "bin": bin, "builds": [{"version": "1", "assets": [
            {"arch": "any", "url": format!("{base}/{path}"), "sha256": sha, "size": bytes.len(), "format": format, "program": program, "resume": true}]}]})
    };
    let catalogue = json!({"schema": 1, "components": {
        "parakeet": entry("Voice engine", "parakeet-cli", "engine", &engine, "tar.gz", "parakeet-cli"),
        "parakeet-model": entry("Voice model", "", "model", &model, "binary", "model.bin"),
    }});
    let (cut, ranges) = (Arc::new(AtomicBool::new(false)), Arc::new(Mutex::new(Vec::new())));
    let (cutting, asked) = (cut.clone(), ranges.clone());
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let mut request = BufReader::new(&stream).lines().map_while(Result::ok).take_while(|l| !l.is_empty());
            let is_model = request.next().is_some_and(|l| l.contains(" /model "));
            let range = request.find_map(|l| l.to_lowercase().strip_prefix("range: ").map(str::to_owned)).unwrap_or_default();
            let body = if is_model { &model } else { &engine };
            let from: usize = range.trim_start_matches("bytes=").trim_end_matches('-').parse().unwrap_or(0);
            let status = if from > 0 { "206 Partial Content" } else { "200 OK" };
            let mut send = &body[from..];
            if is_model {
                asked.lock().unwrap().push(range);
                if cutting.swap(false, Ordering::SeqCst) {
                    send = &send[..send.len() / 2];
                }
            }
            let mut out = &stream;
            let _ = write!(out, "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len() - from);
            let _ = out.write_all(send);
        }
    });
    Server { catalogue, cut, ranges }
}

struct Profile<'a> {
    dir: &'a Path,
    sound: &'a Sound,
}

impl<'a> Profile<'a> {
    fn new(dir: &'a Path, sound: &'a Sound, catalogue: &Value) -> Profile<'a> {
        for sub in ["data/modules/journal/memory", "config", "state", "cache", "modules", "sources", "run"] {
            std::fs::create_dir_all(dir.join(sub)).unwrap();
        }
        std::fs::write(dir.join("config/config.toml"), "schema = 1\n[desktop]\nprofile = \"none\"\n").unwrap();
        std::fs::write(dir.join("catalogue.json"), catalogue.to_string()).unwrap();
        Profile { dir, sound }
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_universe"));
        for (var, sub) in [
            ("UNIVERSE_DATA_HOME", "data"),
            ("UNIVERSE_CONFIG_HOME", "config"),
            ("UNIVERSE_STATE_HOME", "state"),
            ("UNIVERSE_CACHE_HOME", "cache"),
            ("UNIVERSE_MODULES_PATH", "modules"),
            ("UNIVERSE_SOURCES_PATH", "sources"),
            ("XDG_RUNTIME_DIR", "run"),
        ] {
            cmd.env(var, self.dir.join(sub));
        }
        self.sound.env(&mut cmd);
        cmd.env("HOME", self.dir).env("HEARD", self.dir).env("UNIVERSE_CATALOGUE", self.dir.join("catalogue.json"));
        cmd.env("DBUS_SESSION_BUS_ADDRESS", "unix:path=/dev/null/bus").env_remove("DISPLAY").env_remove("WAYLAND_DISPLAY");
        cmd.args(args);
        cmd
    }

    fn run(&self, args: &[&str]) -> std::process::Output {
        let out = self.command(args).output().unwrap();
        assert!(out.status.success(), "{args:?}: {}", String::from_utf8_lossy(&out.stderr));
        out
    }

    fn game(&self, title: &str, id: &str, memory: Value) {
        let exe = self.dir.join("game.sh");
        std::fs::write(&exe, "").unwrap();
        self.run(&["add", exe.to_str().unwrap(), "--runner", "linux", "--title", title]);
        std::fs::write(self.dir.join(format!("data/modules/journal/memory/{id}.json")), memory.to_string()).unwrap();
    }

    fn listen(&self, args: &[&str]) -> Listening {
        let mut child =
            self.command(&[&["listen"], args, &["--json"]].concat()).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().unwrap();
        let stdin = child.stdin.take().unwrap();
        let stdout = child.stdout.take().unwrap();
        let (tx, lines) = mpsc::channel();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                if tx.send(serde_json::from_str(&line).unwrap_or(Value::String(line))).is_err() {
                    return;
                }
            }
        });
        Listening { child, stdin, lines, seen: Vec::new() }
    }
}

struct Listening {
    child: Child,
    stdin: ChildStdin,
    lines: mpsc::Receiver<Value>,
    seen: Vec<Value>,
}

impl Listening {
    fn until(&mut self, event: &str) {
        while let Ok(line) = self.lines.recv_timeout(WAIT) {
            let found = line["event"] == event;
            self.seen.push(line);
            if found {
                return;
            }
        }
        panic!("no `{event}` event: {:?}", self.seen);
    }

    /// The button let go.
    fn release(&mut self) {
        writeln!(self.stdin).unwrap();
    }

    /// The exit code, the events but the levels, and the loudest level.
    fn end(mut self) -> (Option<i32>, Vec<Value>, f64) {
        while let Ok(line) = self.lines.recv_timeout(WAIT) {
            self.seen.push(line);
        }
        let mut said = String::new();
        self.child.stderr.take().unwrap().read_to_string(&mut said).unwrap();
        let code = self.child.wait().unwrap().code();
        let loudest = self.seen.iter().filter_map(|e| e["level"].as_f64()).fold(0.0, f64::max);
        let events: Vec<Value> = self.seen.iter().filter(|e| e["event"] != "level").cloned().collect();
        assert!(events.iter().filter(|e| e["event"] == "done" || e["event"] == "error").count() == 1, "one end: {events:?} {said}");
        (code, events, loudest)
    }
}

impl Drop for Listening {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn kinds(events: &[Value]) -> Vec<&str> {
    let mut kinds: Vec<&str> = events.iter().map(|e| e["event"].as_str().unwrap_or_default()).collect();
    kinds.dedup();
    kinds
}

fn error(listening: Listening) -> String {
    let (code, events, _) = listening.end();
    let last = events.last().unwrap();
    let kind = last["kind"].as_str().unwrap_or_default().to_owned();
    assert_eq!(code, Some(if kind == "cancelled" { 130 } else { 1 }), "{events:?}");
    kind
}

#[test]
fn a_first_question_fetches_the_ear_then_reads_the_recording_with_the_game_names_right() {
    let dir = tempfile::tempdir().unwrap();
    let Some(sound) = Sound::start(dir.path()) else { return };
    let server = server();
    let me = Profile::new(dir.path(), &sound, &server.catalogue);
    me.game("TEST Quest", "test-quest", json!({"entities": {"characters": ["Sudowoodo"]}}));

    server.cut.store(true, Ordering::SeqCst);
    assert_eq!(error(me.listen(&["test-quest"])), "no_model", "a download cut short leaves no model");

    let mut listening = me.listen(&["test-quest"]);
    listening.until("listening");
    assert_eq!(*server.ranges.lock().unwrap(), ["", "bytes=524288-"], "the model continues where it was cut");
    assert_eq!(listening.seen.last().unwrap()["input"], "Test mic");
    sound.play(QUESTION);
    listening.release();
    let (code, events, loudest) = listening.end();
    assert_eq!(code, Some(0), "{events:?}");
    assert_eq!(kinds(&events), ["fetch", "listening", "transcribing", "done"]);
    assert_eq!(events.last().unwrap()["text"], "Where do I find Sudowoodo?");
    assert!(loudest > 0.5, "the meter moves with the voice: {loudest}");

    let heard = std::fs::read(dir.path().join("heard.wav")).unwrap();
    let samples: Vec<i16> = heard[44..].as_chunks::<2>().0.iter().map(|b| i16::from_le_bytes(*b)).collect();
    let question = (std::fs::metadata(QUESTION).unwrap().len() as usize - 44) / 2;
    assert_eq!(&heard[..4], b"RIFF");
    assert!(samples.len() >= question && samples.iter().any(|s| s.unsigned_abs() > 8000), "{} samples", samples.len());
    let args = std::fs::read_to_string(dir.path().join("args")).unwrap();
    let model = dir.path().join("data/components/parakeet-model/1/model.bin");
    assert!(args.contains(&format!("-t 4 -ng -np -m {} -", model.display())), "{args}");

    me.run(&["component", "uninstall", "parakeet-model"]);
    assert!(!model.exists());
}

#[test]
fn silence_a_call_off_and_a_microphone_gone_or_missing_each_end_saying_which() {
    if testbus::races_processes("signals a listening process and pulls its microphone") {
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let Some(sound) = Sound::start(dir.path()) else { return };
    let server = server();
    let me = Profile::new(dir.path(), &sound, &server.catalogue);
    me.run(&["component", "install", "parakeet"]);
    me.run(&["component", "install", "parakeet-model"]);
    let inputs: Value = serde_json::from_slice(&me.run(&["listen", "--inputs", "--json"]).stdout).unwrap();
    assert_eq!(inputs, json!([{"id": "mic", "label": "Test mic", "current": true}]));

    let mut listening = me.listen(&[]);
    listening.until("listening");
    std::thread::sleep(Duration::from_millis(300));
    listening.release();
    assert_eq!(error(listening), "silence");

    let mut listening = me.listen(&[]);
    listening.until("listening");
    // SAFETY: kill(2) on the child just spawned.
    unsafe { libc::kill(listening.child.id() as libc::pid_t, libc::SIGTERM) };
    assert_eq!(error(listening), "cancelled");
    let engine: libc::pid_t = std::fs::read_to_string(dir.path().join("pid")).unwrap().trim().parse().unwrap();
    let gone = Instant::now();
    // SAFETY: signal 0 only asks whether the process is there.
    while unsafe { libc::kill(engine, 0) } == 0 {
        assert!(gone.elapsed() < WAIT, "the engine outlived the call");
        std::thread::sleep(Duration::from_millis(20));
    }

    assert_eq!(error(me.listen(&["--input", "headset"])), "no_microphone", "the one chosen is not there");
    me.run(&["config", "set", "voice.input", "headset"]);
    assert_eq!(error(me.listen(&[])), "no_microphone", "voice.input names it too");
    me.run(&["config", "set", "voice.input", "mic"]);

    let mut listening = me.listen(&[]);
    listening.until("listening");
    sound.unplug();
    assert_eq!(error(listening), "microphone_lost");
    assert_eq!(error(me.listen(&[])), "no_microphone");
}

/// The components `universe listen` fetched, in `UNIVERSE_TEST_VOICE_DATA` or this machine's own data folder.
fn fetched() -> Option<PathBuf> {
    let data = std::env::var_os("UNIVERSE_TEST_VOICE_DATA")
        .map(PathBuf::from)
        .or_else(|| Some(PathBuf::from(std::env::var_os("HOME")?).join(".local/share/universe")))?;
    let components = data.join("components");
    (components.join("parakeet").is_dir() && components.join("parakeet-model").is_dir()).then_some(components)
}

#[test]
fn the_real_engine_reads_the_recorded_question() {
    let Some(components) = fetched() else {
        eprintln!("skipped: the voice model is not downloaded (universe listen fetches it)");
        return;
    };
    let dir = tempfile::tempdir().unwrap();
    let Some(sound) = Sound::start(dir.path()) else { return };
    let me = Profile::new(dir.path(), &sound, &json!({"schema": 1, "components": {}}));
    std::fs::create_dir_all(dir.path().join("data/components")).unwrap();
    for id in ["parakeet", "parakeet-model"] {
        std::os::unix::fs::symlink(components.join(id), dir.path().join("data/components").join(id)).unwrap();
    }
    std::fs::create_dir_all(dir.path().join("data/bin")).unwrap();
    let build = std::fs::read_dir(components.join("parakeet")).unwrap().flatten().find(|e| e.path().is_dir()).expect("an engine build");
    std::os::unix::fs::symlink(build.path().join("parakeet-cli"), dir.path().join("data/bin/parakeet-cli")).unwrap();
    me.game("TEST Sekiro", "test-sekiro", json!({"entities": {"places": ["Mortal Blade"]}}));

    let mut listening = me.listen(&["test-sekiro"]);
    listening.until("listening");
    sound.play(QUESTION);
    listening.release();
    let (code, events, _) = listening.end();
    assert_eq!(code, Some(0), "{events:?}");
    assert_eq!(events.last().unwrap()["text"], "What does the Mortal Blade do?");
}
