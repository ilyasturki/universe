//! The built binary on an empty, isolated profile.
use std::process::Command;

fn universe(dir: &tempfile::TempDir, args: &[&str], env: &[(&str, &str)]) -> std::process::Output {
    let out = command(dir, args, env).output().unwrap();
    let said = text(&out.stderr);
    assert!(!said.contains("user systemd:"), "a unit started with no stand-in for systemd: {said}");
    out
}

fn command(dir: &tempfile::TempDir, args: &[&str], env: &[(&str, &str)]) -> Command {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_universe"));
    for (var, sub) in [
        ("UNIVERSE_DATA_HOME", "data"),
        ("UNIVERSE_CONFIG_HOME", "config"),
        ("UNIVERSE_STATE_HOME", "state"),
        ("UNIVERSE_CACHE_HOME", "cache"),
        ("UNIVERSE_MODULES_PATH", "modules"),
        ("UNIVERSE_SOURCES_PATH", "sources"),
        ("UNIVERSE_DRM_DIR", "sys/class/drm"),
    ] {
        std::fs::create_dir_all(dir.path().join(sub)).unwrap();
        cmd.env(var, dir.path().join(sub));
    }
    // buildRustPackage exports RUST_LOG="", which hides the warnings these tests read.
    cmd.env_remove("NO_COLOR").env_remove("CLICOLOR_FORCE").env_remove("RUST_LOG").env("HOME", dir.path());
    // The emulators' own configs (discover's folder scan) live under these, not the Universe homes.
    cmd.env("XDG_CONFIG_HOME", dir.path().join(".config")).env("XDG_DATA_HOME", dir.path().join(".local/share"));
    // The developer's session bus is their own systemd: a test that needs one brings its stand-in.
    cmd.env(NO_BUS.0, NO_BUS.1);
    cmd.envs(env.iter().copied()).args(args);
    cmd
}

fn no_desktop() -> tempfile::TempDir {
    let dir = tempfile::tempdir().unwrap();
    std::fs::create_dir_all(dir.path().join("config")).unwrap();
    // A saves backup is a unit of its own, after every session: off where a test is about the session alone.
    std::fs::write(dir.path().join("config/config.toml"), "schema = 1\n[desktop]\nprofile = \"none\"\n[saves]\nauto_backup = false\n").unwrap();
    dir
}

const NO_BUS: (&str, &str) = ("DBUS_SESSION_BUS_ADDRESS", "unix:path=/dev/null/bus");

/// The core's `testbus::races_processes`, for this crate: on a packager's build the test skips, named, for tools/race-check to replay under load.
fn races_processes(why: &str) -> bool {
    let packager = std::env::var_os("UNIVERSE_TEST_PACKAGER").is_some();
    if packager {
        eprintln!("skipped: {why}, left out of a packager's build: {}", std::thread::current().name().unwrap_or("?"));
    }
    packager
}

fn text(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

#[test]
fn colour_reaches_a_terminal_only() {
    let dir = tempfile::tempdir().unwrap();
    let piped = universe(&dir, &["doctor"], &[]);
    let text = String::from_utf8_lossy(&piped.stdout);
    assert!(!text.is_empty() && !text.contains('\x1b'), "escapes on a pipe: {text:?}");
    let forced = String::from_utf8_lossy(&universe(&dir, &["doctor"], &[("CLICOLOR_FORCE", "1")]).stdout).into_owned();
    assert!(forced.contains('\x1b'), "CLICOLOR_FORCE colours a pipe: {forced:?}");
    let off = String::from_utf8_lossy(&universe(&dir, &["doctor"], &[("CLICOLOR_FORCE", "1"), ("NO_COLOR", "1")]).stdout).into_owned();
    assert!(!off.contains('\x1b'), "NO_COLOR wins: {off:?}");
}

#[test]
fn version_shows_the_rev_baked_in_else_the_one_handed_over_at_run_time() {
    let dir = tempfile::tempdir().unwrap();
    let version = |rev: Option<&str>| {
        let mut cmd = command(&dir, &["--version"], &[]);
        match rev {
            Some(rev) => cmd.env("UNIVERSE_GIT_REV", rev),
            None => cmd.env_remove("UNIVERSE_GIT_REV"),
        };
        text(&cmd.output().unwrap().stdout).trim().to_string()
    };
    let bare = version(None);
    let handed = version(Some("abc1234"));
    if bare == format!("universe {}", universe::VERSION) {
        assert_eq!(handed, format!("universe {} (abc1234)", universe::VERSION));
    } else {
        assert!(bare.starts_with(&format!("universe {} (", universe::VERSION)), "{bare}");
        assert_eq!(handed, bare, "a rev baked in wins over the run time's");
    }
    assert_eq!(version(Some("")), bare);
}

#[test]
fn doctor_needs_journalctl_not_the_systemd_clients() {
    let dir = tempfile::tempdir().unwrap();
    let out = universe(&dir, &["doctor", "--json"], &[]);
    let checks: Vec<serde_json::Value> = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", String::from_utf8_lossy(&out.stdout)));
    let names: Vec<&str> = checks.iter().filter_map(|c| c["check"].as_str()).collect();
    assert!(names.contains(&"journalctl") && names.contains(&"umu-run"), "{names:?}");
    assert!(!names.contains(&"systemd-run") && !names.contains(&"systemctl"), "{names:?}");
    let failed = checks.iter().any(|c| c["ok"] == false);
    assert_eq!(out.status.code(), Some(if failed { 1 } else { 0 }), "--json exits as the text form does: {checks:?}");
}

/// `[paths]` and `[sources]` kept off the host's own folders and stores.
fn doctor_config(dir: &tempfile::TempDir, extra: &str) -> String {
    let at = |p: &str| dir.path().join(p).to_string_lossy().into_owned();
    format!(
        "schema = 2\n{extra}\n[paths]\ngames_root = \"{}\"\nrecordings_root = \"{}\"\n[desktop]\nprofile = \"none\"\n[sources]\nenabled = []\n",
        at("Games"),
        at("Videos/universe")
    )
}

fn doctor_checks(dir: &tempfile::TempDir) -> (Option<i32>, Vec<serde_json::Value>) {
    let out = universe(dir, &["doctor", "--json"], &[]);
    (out.status.code(), serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stdout))))
}

fn check<'a>(checks: &'a [serde_json::Value], id: &str) -> Option<&'a serde_json::Value> {
    checks.iter().find(|c| c["check"] == id)
}

#[test]
fn doctor_runs_on_the_defaults_past_a_config_that_does_not_read() {
    let dir = tempfile::tempdir().unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::create_dir_all(config.parent().unwrap()).unwrap();
    std::fs::write(&config, "schema = 2\n[launch\n").unwrap();
    let closing = dir.path().join("state/closing-sessions/s1.quest.json");
    std::fs::create_dir_all(closing.parent().unwrap()).unwrap();
    let record = r#"{"row":{"session":"s1","game":"quest","started_at":"2026-11-20T20:00:00+01:00"}}"#;
    std::fs::write(&closing, record).unwrap();

    let (code, checks) = doctor_checks(&dir);
    assert_eq!(code, Some(1));
    let failed = check(&checks, "config").expect("a config check");
    assert_eq!(failed["ok"], false);
    assert!(failed["detail"].as_str().unwrap().contains(&*config.to_string_lossy()), "{failed}");
    assert!(check(&checks, "journalctl").is_some() && check(&checks, "umu-run").is_some(), "the other checks still run: {checks:?}");
    assert_eq!(std::fs::read_to_string(&closing).unwrap(), record, "nothing is reconciled on settings it could not read");

    let out = universe(&dir, &["doctor"], &[]);
    assert_eq!(out.status.code(), Some(1));
    assert!(text(&out.stdout).contains(&*config.to_string_lossy()), "{}", text(&out.stdout));
}

#[test]
fn doctor_checks_the_folders_universe_writes_into() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::create_dir_all(config.parent().unwrap()).unwrap();
    std::fs::write(&config, doctor_config(&dir, "")).unwrap();
    let (_, checks) = doctor_checks(&dir);
    assert_eq!(check(&checks, "games_root").map(|c| &c["ok"]), Some(&serde_json::json!(true)), "a games folder not made yet: {checks:?}");
    assert!(check(&checks, "recordings_root").is_none_or(|c| c["ok"] == true), "capture off, the recordings folder waits: {checks:?}");

    let drive = dir.path().join("mnt");
    std::fs::create_dir_all(&drive).unwrap();
    std::fs::set_permissions(&drive, std::fs::Permissions::from_mode(0o555)).unwrap();
    let unplugged = drive.join("games").to_string_lossy().into_owned();
    let read_only = drive.to_string_lossy().into_owned();
    let paths = format!("[paths]\ngames_root = \"{unplugged}\"\nrecordings_root = \"{read_only}\"\n");
    std::fs::write(&config, format!("schema = 2\n[modules]\nenabled = [\"capture\"]\n{paths}[desktop]\nprofile = \"none\"\n[sources]\nenabled = []\n"))
        .unwrap();
    let (code, checks) = doctor_checks(&dir);
    std::fs::set_permissions(&drive, std::fs::Permissions::from_mode(0o755)).unwrap();
    assert_eq!(code, Some(1));
    let games = check(&checks, "games_root").unwrap();
    assert!(games["ok"] == false && games["detail"].as_str().unwrap().contains(&unplugged), "a games folder on a drive not there: {games}");
    let recordings = check(&checks, "recordings_root").expect("capture on");
    assert!(recordings["ok"] == false && recordings["detail"].as_str().unwrap().contains(&read_only), "{recordings}");
}

#[tokio::test(flavor = "multi_thread")]
async fn doctor_reports_a_game_file_that_does_not_read_and_a_session_left_unfiled() {
    use std::os::unix::fs::PermissionsExt;
    let Some(bus) = testbus::Bus::start() else { return };
    let systemd = Starts::serve(&bus).await;
    let dir = tempfile::tempdir().unwrap();
    std::fs::create_dir_all(dir.path().join("config")).unwrap();
    std::fs::write(dir.path().join("config/config.toml"), doctor_config(&dir, "")).unwrap();
    let (_, checks) = doctor_checks(&dir);
    assert_eq!(check(&checks, "game-files").map(|c| &c["ok"]), Some(&serde_json::json!(true)));
    assert_eq!(check(&checks, "unfiled-sessions").map(|c| &c["ok"]), Some(&serde_json::json!(true)));

    let broken = dir.path().join("data/games/broken/game.toml");
    std::fs::create_dir_all(broken.parent().unwrap()).unwrap();
    std::fs::write(&broken, "schema = 1\ntitle = [\n").unwrap();
    let quest = dir.path().join("data/games/quest");
    std::fs::create_dir_all(&quest).unwrap();
    std::fs::write(quest.join("game.toml"), "schema = 1\nid = \"quest\"\ntitle = \"Quest\"\n").unwrap();
    std::fs::write(quest.join("sessions.jsonl"), "").unwrap();
    std::fs::set_permissions(quest.join("sessions.jsonl"), std::fs::Permissions::from_mode(0o444)).unwrap();
    let closing = dir.path().join("state/closing-sessions/s1.quest.json");
    std::fs::create_dir_all(closing.parent().unwrap()).unwrap();
    std::fs::write(&closing, r#"{"row":{"session":"s1","game":"quest","started_at":"2026-11-20T20:00:00+01:00"}}"#).unwrap();

    let out = universe(&dir, &["doctor", "--json"], &[("DBUS_SESSION_BUS_ADDRESS", &bus.address)]);
    let checks: Vec<serde_json::Value> = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stdout)));
    assert_eq!(out.status.code(), Some(1));
    assert_eq!(systemd.units(), ["universe-saves-backup-s1.service"], "the saves of a session its history refuses are backed up all the same");
    let games = check(&checks, "game-files").unwrap();
    assert!(games["ok"] == false && games["detail"].as_str().unwrap().contains(&*broken.to_string_lossy()), "{games}");
    let unfiled = check(&checks, "unfiled-sessions").unwrap();
    assert!(unfiled["ok"] == false && unfiled["detail"].as_str().unwrap().contains("quest"), "a history that refuses the row: {unfiled}");
}

#[test]
fn discover_on_a_bare_home_finds_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let out = universe(&dir, &["discover", "--json"], &[]);
    let report: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", String::from_utf8_lossy(&out.stdout)));
    let launchers = report["launchers"].as_array().unwrap();
    let ids: Vec<&str> = launchers.iter().filter_map(|l| l["id"].as_str()).collect();
    assert_eq!(ids, ["lutris", "steam", "heroic-gog", "heroic-epic", "heroic-amazon", "itch", "roms"]);
    assert!(launchers.iter().all(|l| l["found"] == false && l["games"] == 0), "{launchers:?}");
    assert_eq!((&report["gog_dirs"], &report["install_dirs"]), (&serde_json::json!([]), &serde_json::json!([])));
    let text = String::from_utf8_lossy(&universe(&dir, &["discover"], &[]).stdout).into_owned();
    assert!(text.contains("not installed"), "{text:?}");
}

#[test]
fn a_ps5_dump_in_each_ps5_emulators_game_folder_is_discovered_and_rescanned_and_one_elsewhere_added_by_hand() {
    let dir = tempfile::tempdir().unwrap();
    let dump = |at: &str, id: &str| {
        let d = dir.path().join(at);
        std::fs::create_dir_all(d.join("sce_sys")).unwrap();
        std::fs::write(d.join("eboot.bin"), b"").unwrap();
        std::fs::write(d.join("sce_sys/param.json"), format!(r#"{{"titleId": "{id}", "localizedParameters": {{"en-US": {{"titleName": "Title {id}"}}}}}}"#))
            .unwrap();
        d
    };
    dump("ps5/Kyty games/PPSA01234", "PPSA01234");
    dump("SharpEmu games/PPSA09999", "PPSA09999");
    let elsewhere = dump("elsewhere/PPSA05678", "PPSA05678");
    let kyty = dir.path().join("apps/Kyty");
    std::fs::create_dir_all(&kyty).unwrap();
    std::fs::write(kyty.join("kyty_emulator"), b"#!/bin/sh\n").unwrap();
    std::fs::create_dir_all(dir.path().join(".config/Kyty")).unwrap();
    std::fs::write(dir.path().join(".config/Kyty/Kyty.ini"), format!("[Launcher]\ngame_dirs={}\n", dir.path().join("ps5").display())).unwrap();
    let sharpemu = dir.path().join("apps/SharpEmu");
    std::fs::create_dir_all(&sharpemu).unwrap();
    std::fs::write(sharpemu.join("SharpEmu"), b"#!/bin/sh\n").unwrap();
    std::fs::write(sharpemu.join("gui-settings.json"), format!(r#"{{"GameFolders": ["{}"]}}"#, dir.path().join("SharpEmu games").display())).unwrap();
    std::fs::create_dir_all(dir.path().join("config")).unwrap();
    std::fs::write(
        dir.path().join("config/config.toml"),
        format!(
            "schema = 1\n[desktop]\nprofile = \"none\"\n[runners.kytyps5]\nexe = \"{}\"\n[runners.sharpemu]\nexe = \"{}\"\n",
            kyty.join("kyty_emulator").display(),
            sharpemu.join("SharpEmu").display()
        ),
    )
    .unwrap();
    let json = |args: &[&str]| -> serde_json::Value {
        let offline = "http://127.0.0.1:9";
        let out = universe(&dir, args, &[("HTTP_PROXY", offline), ("HTTPS_PROXY", offline), ("ALL_PROXY", offline)]);
        serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{args:?}: {e}: {}", text(&out.stderr)))
    };
    let report = json(&["discover", "--json"]);
    let roms = report["launchers"].as_array().unwrap().iter().find(|l| l["id"] == "roms").unwrap().clone();
    assert_eq!((roms["found"].as_bool(), roms["games"].as_u64()), (Some(true), Some(2)), "{roms}");
    let rescan = json(&["rescan", "--json"]);
    let imported: Vec<(&str, &str)> =
        rescan["result"]["imported"].as_array().unwrap().iter().map(|f| (f["id"].as_str().unwrap(), f["runner"].as_str().unwrap())).collect();
    assert_eq!(imported, [("title-ppsa01234", "kytyps5"), ("title-ppsa09999", "sharpemu")]);
    let added = json(&["add", &elsewhere.join("eboot.bin").to_string_lossy(), "--runner", "kytyps5", "--json"]);
    let effective = &added["result"]["effective"];
    assert_eq!((effective["runner"].as_str(), effective["platform"].as_str()), (Some("kytyps5"), Some("Sony PlayStation 5")));
    assert_eq!(effective["working_dir"].as_str(), Some(kyty.canonicalize().unwrap().to_str().unwrap()), "it starts beside the player's own Kyty");
}

#[test]
fn an_older_config_gives_up_its_all_games_xbox_layout_and_a_game_keeps_its_own() {
    let dir = tempfile::tempdir().unwrap();
    let controls = dir.path().join("modules/controls");
    std::fs::create_dir_all(&controls).unwrap();
    std::fs::copy(concat!(env!("CARGO_MANIFEST_DIR"), "/../../modules/controls/module.toml"), controls.join("module.toml")).unwrap();
    std::fs::create_dir_all(dir.path().join("config")).unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::write(&config, "schema = 1\n[modules]\nenabled = [\"controls\"]\n[modules.controls]\nlayout = \"xbox\"\n").unwrap();
    let game = dir.path().join("data/games/strikers");
    std::fs::create_dir_all(&game).unwrap();
    std::fs::write(
        game.join("game.toml"),
        "schema = 1\nid = \"strikers\"\ntitle = \"Super Mario Strikers\"\nplatform = \"Nintendo GameCube\"\n[launch]\nrunner = \"dolphin\"\nexe = \"/roms/strikers.rvz\"\n[modules.controls]\nlayout = \"xbox\"\n",
    )
    .unwrap();
    let layout = |args: &[&str]| -> serde_json::Value {
        let out = universe(&dir, &[&["--json", "module", "settings", "controls"], args].concat(), &[]);
        serde_json::from_slice::<serde_json::Value>(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)))["layout"].clone()
    };
    assert_eq!(layout(&[]), "pad", "each controller's own for every game");
    assert_eq!(layout(&["strikers"]), "xbox", "the game's own choice stays");
    assert!(std::fs::read_to_string(&config).unwrap().starts_with("schema = 2\n"));
}

#[test]
fn the_overlay_unit_runs_universe_ui_over_the_display_splash_records_and_ends_with_no_game() {
    let dir = no_desktop();
    let bin = dir.path().join("bin");
    std::fs::create_dir_all(&bin).unwrap();
    let ui = bin.join("universe-ui");
    std::fs::write(&ui, format!("#!/bin/sh\necho \"$@\" > {}\n", dir.path().join("ui-args").display())).unwrap();
    std::fs::set_permissions(&ui, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
    let path = format!("{}:{}", bin.display(), std::env::var("PATH").unwrap_or_default());
    let out = universe(&dir, &["overlay", "/run/user/1000/universe/display-x"], &[("PATH", &path), NO_BUS]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(std::fs::read_to_string(dir.path().join("ui-args")).unwrap(), "--overlay /run/user/1000/universe/display-x\n");
}

// A node that would not open is passed over, then left alone until something asks: Find controllers is that ask.
#[test]
fn a_rescan_tries_again_the_nodes_the_watcher_passed_over() {
    use std::io::{BufRead, Write};
    let dir = tempfile::tempdir().unwrap();
    let input = dir.path().join("input");
    std::fs::create_dir_all(&input).unwrap();
    std::fs::write(input.join("event5"), "not a device").unwrap();
    std::fs::write(input.join("mouse0"), "").unwrap();
    std::fs::create_dir_all(dir.path().join("run")).unwrap();
    let run = dir.path().join("run");
    let input_dir = input.to_string_lossy().into_owned();
    let mut child =
        command(&dir, &["controller", "watch", "--json"], &[("UNIVERSE_INPUT_DIR", &input_dir), ("XDG_RUNTIME_DIR", &run.to_string_lossy()), NO_BUS])
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::null())
            .spawn()
            .unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let (tx, lines) = std::sync::mpsc::channel::<serde_json::Value>();
    let stdout = child.stdout.take().unwrap();
    std::thread::spawn(move || {
        for line in std::io::BufReader::new(stdout).lines().map_while(Result::ok) {
            let _ = tx.send(serde_json::from_str(&line).unwrap_or_default());
        }
    });
    let until = |event: &str| loop {
        let line = lines.recv_timeout(std::time::Duration::from_secs(5)).unwrap_or_else(|_| panic!("no {event}"));
        if line["event"] == event {
            return line;
        }
    };
    until("ready");
    for (command, skipped) in [(serde_json::json!({"cmd": "rescan"}), ["event5"]), (serde_json::json!({"cmd": "rescan", "id": "event5"}), ["event5"])] {
        writeln!(stdin, "{command}").unwrap();
        let rescanned = until("rescanned");
        assert_eq!((rescanned["devices"].as_u64(), rescanned["skipped"].clone()), (Some(0), serde_json::json!(skipped)), "{command}");
    }
    let _ = child.kill();
    let _ = child.wait();
}

#[test]
fn a_write_the_config_cannot_hold_or_to_a_read_only_config_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::create_dir_all(config.parent().unwrap()).unwrap();
    std::fs::write(&config, "schema = 1\n").unwrap();
    for (step, taken) in [("0", false), ("101", false), ("precise", false), ("10", true)] {
        let out = universe(&dir, &["config", "set", "controller.volume_step", step], &[]);
        assert_eq!(out.status.success(), taken, "volume step {step}: {}", text(&out.stderr));
    }
    let settings: serde_json::Value = serde_json::from_slice(&universe(&dir, &["config", "get", "--json"], &[]).stdout).unwrap();
    assert_eq!(settings["controller"]["volume_step"], 10, "a percent from 1 to 100");
    let held = std::fs::read(&config).unwrap();
    for (key, value) in [("desktop.keep_awake", "maybe"), ("controller.hold_ms", "fast")] {
        let out = universe(&dir, &["config", "set", key, value], &[]);
        assert_eq!(out.status.code(), Some(1), "{key}: {}", text(&out.stderr));
        assert!(text(&out.stderr).contains(key), "{}", text(&out.stderr));
        assert_eq!(std::fs::read(&config).unwrap(), held, "{key} left the file byte for byte");
    }
    for (key, closest) in [("lanch.hdr", Some("launch.hdr")), ("desktop.profil", Some("desktop.profile")), ("keys.sgdb.more", None), ("zzz", None)] {
        let out = universe(&dir, &["config", "set", key, "true"], &[]);
        let err = text(&out.stderr);
        assert_eq!(out.status.code(), Some(1), "{key}: {err}");
        assert!(err.contains(&format!("unknown key {key}")) && closest.is_none_or(|c| err.contains(&format!("did you mean {c}?"))), "{err}");
        assert_eq!(std::fs::read(&config).unwrap(), held, "{key} left the file byte for byte");
    }
    let open = [
        ("proton.mine", "/opt/proton"),
        ("runners.dolphin.exe", "/bin/true"),
        ("launch.env.MANGOHUD", "1"),
        ("modules.capture.gsr_extra_args", "-cr full"),
        ("sources.gog.scan_dirs", "/games"),
        ("controller.layout.8bitdo-pro-3", "xbox"),
        ("paths.games_root", "/games"),
        ("saves.auto_backup", "false"),
        ("system.tdp", "15"),
    ];
    for (key, value) in open {
        let out = universe(&dir, &["config", "set", "--", key, value], &[]);
        assert!(out.status.success(), "{key}: {}", text(&out.stderr));
    }
    std::fs::write(&config, "schema = 2\n[lanch]\nhdr = true\n").unwrap();
    assert!(universe(&dir, &["config", "set", "lanch.hdr"], &[]).status.success(), "a stray key the file holds can still be deleted");
    assert!(!std::fs::read_to_string(&config).unwrap().contains("hdr"));
    assert!(universe(&dir, &["ls"], &[]).status.success(), "the next command still opens");
    std::fs::set_permissions(&config, std::os::unix::fs::PermissionsExt::from_mode(0o444)).unwrap();
    let out = universe(&dir, &["config", "set", "launch.hdr", "true"], &[]);
    let err = String::from_utf8_lossy(&out.stderr).into_owned();
    assert!(!out.status.success() && err.contains("read-only") && err.contains("make it writable"), "a file of the user's own: {err:?}");
    let settings: serde_json::Value = serde_json::from_slice(&universe(&dir, &["config", "get", "--json"], &[]).stdout).unwrap();
    assert_eq!((&settings["config_writable"], &settings["config_owner"]), (&serde_json::json!(false), &serde_json::json!("")));
    let text = String::from_utf8_lossy(&universe(&dir, &["doctor"], &[]).stdout).into_owned();
    assert!(text.contains("read-only"), "{text:?}");
}

#[test]
fn a_write_to_a_config_it_cannot_read_fails_and_leaves_it_in_place() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::create_dir_all(config.join("kept")).unwrap();
    assert_eq!(universe(&dir, &["config", "set", "launch.hdr", "true"], &[]).status.code(), Some(1));
    assert!(config.join("kept").is_dir(), "a directory stays what it was");
    std::fs::remove_dir_all(&config).unwrap();

    std::fs::write(&config, "schema = 2\n# mine\n").unwrap();
    std::fs::set_permissions(&config, std::fs::Permissions::from_mode(0o000)).unwrap();
    assert_eq!(universe(&dir, &["config", "set", "launch.hdr", "true"], &[]).status.code(), Some(1));
    std::fs::set_permissions(&config, std::fs::Permissions::from_mode(0o644)).unwrap();
    assert_eq!(std::fs::read_to_string(&config).unwrap(), "schema = 2\n# mine\n");
}

#[test]
fn a_write_keeps_a_linked_config_linked_and_a_store_link_says_who_owns_it() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::create_dir_all(config.parent().unwrap()).unwrap();
    let dotfiles = dir.path().join("dotfiles");
    std::fs::create_dir_all(&dotfiles).unwrap();
    std::fs::write(dotfiles.join("universe.toml"), "schema = 2\n# mine\n").unwrap();
    std::os::unix::fs::symlink(dotfiles.join("universe.toml"), &config).unwrap();
    let out = universe(&dir, &["config", "set", "launch.hdr", "true"], &[]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(std::fs::read_link(&config).unwrap(), dotfiles.join("universe.toml"));
    let written = std::fs::read_to_string(dotfiles.join("universe.toml")).unwrap();
    assert!(written.contains("# mine") && written.contains("hdr = true"), "{written:?}");
    assert_eq!(std::fs::read_dir(&dotfiles).unwrap().count(), 1, "no temporary file left");

    std::fs::remove_file(dotfiles.join("universe.toml")).unwrap();
    let out = universe(&dir, &["config", "set", "launch.hdr", "true"], &[]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(std::fs::read_link(&config).unwrap(), dotfiles.join("universe.toml"), "a dangling link stays one");
    assert!(std::fs::read_to_string(dotfiles.join("universe.toml")).unwrap().contains("hdr = true"), "its target is made");

    let store = dir.path().join("store");
    std::fs::create_dir_all(&store).unwrap();
    let generated = store.join("universe-config.toml");
    std::fs::write(&generated, "schema = 2\n").unwrap();
    std::fs::set_permissions(&generated, std::fs::Permissions::from_mode(0o444)).unwrap();
    std::fs::remove_file(&config).unwrap();
    std::os::unix::fs::symlink(&generated, &config).unwrap();
    let store_dir = store.to_str().unwrap();
    let out = universe(&dir, &["config", "set", "launch.hdr", "true"], &[("NIX_STORE_DIR", store_dir)]);
    let err = text(&out.stderr);
    assert!(!out.status.success() && err.contains("read-only") && err.contains("home-manager"), "{err:?}");
    assert_eq!(std::fs::read_to_string(&generated).unwrap(), "schema = 2\n");
    assert_eq!(std::fs::read_link(&config).unwrap(), generated);
}

#[test]
fn a_config_no_rename_can_replace_is_written_in_place_and_kept_whole_when_that_fails() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let folder = dir.path().join("config");
    let config = folder.join("config.toml");
    std::fs::create_dir_all(&folder).unwrap();
    std::fs::write(&config, "schema = 2\n# mine\n").unwrap();
    std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o555)).unwrap();
    let out = universe(&dir, &["config", "set", "launch.hdr", "true"], &[]);
    std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o755)).unwrap();
    assert!(out.status.success(), "a writable file in a folder the core may not write: {}", text(&out.stderr));
    let written = std::fs::read_to_string(&config).unwrap();
    assert!(written.contains("# mine") && written.contains("hdr = true"), "{written:?}");

    if !Command::new("unshare").args(["-Urm", "true"]).status().is_ok_and(|s| s.success()) {
        eprintln!("skipped the bind mounts: no user namespaces here");
        return;
    }
    let mine = dir.path().join("mine.toml");
    std::fs::write(&mine, "schema = 2\n# mine\n").unwrap();
    let full = dir.path().join("full");
    std::fs::create_dir_all(&full).unwrap();
    let held = format!("schema = 2\n#{}\n", "x".repeat(4000));
    std::fs::write(dir.path().join("held.toml"), &held).unwrap();
    // A one-page tmpfs: the file fits, the same file with a long value does not.
    let script = r#"set -e
mount --bind "$MINE" "$CONFIG"
"$UNIVERSE" config set launch.hdr true
umount "$CONFIG"
mount -t tmpfs -o size=4k tmpfs "$FULL"
cp "$HELD" "$FULL/config.toml"
mount --bind "$FULL/config.toml" "$CONFIG"
if "$UNIVERSE" config set paths.games_root "/$(printf 'g%.0s' $(seq 400))"; then echo "a write past the disk's end went through" >&2; exit 1; fi
cp "$FULL/config.toml" "$FULL/../after.toml""#;
    let probe = command(&dir, &[], &[]);
    let mut cmd = Command::new("unshare");
    cmd.args(["-Urm", "sh", "-c", script]);
    for (var, value) in probe.get_envs() {
        match value {
            Some(value) => cmd.env(var, value),
            None => cmd.env_remove(var),
        };
    }
    let path = |p: &std::path::Path| p.to_string_lossy().into_owned();
    cmd.env("UNIVERSE", env!("CARGO_BIN_EXE_universe")).env("MINE", path(&mine)).env("CONFIG", path(&config)).env("FULL", path(&full));
    let out = cmd.env("HELD", path(&dir.path().join("held.toml"))).output().unwrap();
    assert!(out.status.success(), "{}", text(&out.stderr));
    let written = std::fs::read_to_string(&mine).unwrap();
    assert!(written.contains("# mine") && written.contains("hdr = true"), "a bind-mounted config is written: {written:?}");
    assert_eq!(std::fs::read_to_string(dir.path().join("after.toml")).unwrap(), held, "a write that fails halfway leaves the file as it was");
    let left: Vec<_> = std::fs::read_dir(&folder).unwrap().flatten().map(|e| e.file_name()).collect();
    assert_eq!(left, ["config.toml"], "no temporary file left");
}

fn left_open(dir: &tempfile::TempDir, game: &str, session: &str) -> (std::path::PathBuf, std::path::PathBuf) {
    left_open_after(dir, game, session, "")
}

/// `first` runs in the undo before it notes itself in the returned `undone`.
fn left_open_after(dir: &tempfile::TempDir, game: &str, session: &str, first: &str) -> (std::path::PathBuf, std::path::PathBuf) {
    let marker = dir.path().join("state/current-session.json");
    let undone = dir.path().join("undone");
    std::fs::create_dir_all(marker.parent().unwrap()).unwrap();
    let current = serde_json::json!({
        "session_id": session,
        "id": game,
        "title": game,
        "unit": format!("universe-game-{game}-{session}.service"),
        "screen": "",
        "started_at": "2026-11-06T00:00:00+00:00",
        "undo": [{"step": "post_command", "command": format!("{first}echo undone >> {}", undone.display()), "cwd": "/", "env": {}}],
    });
    std::fs::write(&marker, current.to_string()).unwrap();
    (marker, undone)
}

#[test]
fn a_session_that_cannot_be_filed_waits_aside_and_one_that_cannot_wait_says_what_to_free() {
    let dir = no_desktop();
    let exe = dir.path().join("quest.sh");
    std::fs::write(&exe, "").unwrap();
    let added = universe(&dir, &["add", exe.to_str().unwrap(), "--runner", "linux", "--title", "Quest", "--json"], &[]);
    assert!(added.status.success(), "{}", text(&added.stderr));
    let rows = dir.path().join("data/games/quest/sessions.jsonl");
    std::fs::create_dir_all(&rows).unwrap();
    let (marker, undone) = left_open(&dir, "quest", "20261106-000000");

    let aside = dir.path().join("state/closing-sessions");
    std::fs::write(&aside, "").unwrap();
    let out = universe(&dir, &["storage"], &[NO_BUS]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(marker.exists() && !undone.exists(), "kept nowhere else, the row and its undo stay on the marker");
    let out = universe(&dir, &["play", "quest", "--no-wait"], &[NO_BUS]);
    let err = text(&out.stderr);
    assert!(!out.status.success() && err.contains("closing-sessions"), "{err}");
    assert!(marker.exists(), "a launch does not write over it");

    std::fs::remove_file(&aside).unwrap();
    for _ in 0..2 {
        let out = universe(&dir, &["storage"], &[NO_BUS]);
        assert!(out.status.success(), "{}", text(&out.stderr));
    }
    assert!(!marker.exists(), "the row kept aside, the marker is free");
    assert_eq!(std::fs::read_to_string(&undone).unwrap().lines().count(), 1, "undone once");
    let out = command(&dir, &["play", "quest", "--no-wait"], &[]).output().unwrap();
    let err = text(&out.stderr);
    assert!(err.contains("user systemd:") && !err.contains("sessions.jsonl"), "the launch gets as far as its unit: {err}");

    std::fs::remove_dir(&rows).unwrap();
    let opens: Vec<_> = (0..8).map(|_| command(&dir, &["ls"], &[NO_BUS]).stdout(std::process::Stdio::null()).spawn().unwrap()).collect();
    for mut open in opens {
        assert!(open.wait().unwrap().success());
    }
    let filed = std::fs::read_to_string(&rows).unwrap();
    assert_eq!(filed.lines().count(), 1, "{filed}");
    let row: serde_json::Value = serde_json::from_str(filed.trim()).unwrap();
    assert_eq!(row["session"], "20261106-000000");
    assert_eq!(std::fs::read_to_string(&undone).unwrap().lines().count(), 1);
}

fn add_game(dir: &tempfile::TempDir, title: &str) {
    let exe = dir.path().join(format!("{title}.sh"));
    std::fs::write(&exe, "").unwrap();
    let added = universe(dir, &["add", exe.to_str().unwrap(), "--runner", "linux", "--title", title, "--json"], &[]);
    assert!(added.status.success(), "{}", text(&added.stderr));
}

fn lines(path: &std::path::Path) -> usize {
    std::fs::read_to_string(path).map_or(0, |t| t.lines().count())
}

fn shim(dir: &std::path::Path, name: &str, body: &str) -> String {
    std::fs::create_dir_all(dir).unwrap();
    std::fs::write(dir.join(name), format!("#!/bin/sh\n{body}")).unwrap();
    std::fs::set_permissions(dir.join(name), std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
    format!("{}:{}", dir.display(), std::env::var("PATH").unwrap_or_default())
}

#[test]
fn a_close_held_in_the_journal_while_another_files_the_session_files_it_once() {
    let dir = no_desktop();
    add_game(&dir, "Quest");
    add_game(&dir, "Other");
    let rows = dir.path().join("data/games/quest/sessions.jsonl");
    std::fs::create_dir_all(&rows).unwrap();
    let other = dir.path().join("data/games/other/sessions.jsonl");
    std::fs::write(&other, "{\"session\":\"20261101-000000\",\"game\":\"other\"}\n").unwrap();
    let (marker, undone) = left_open(&dir, "quest", "20261106-000000");
    let quick = shim(&dir.path().join("quick"), "journalctl", "");
    let (entered, release) = (dir.path().join("entered"), dir.path().join("release"));
    let path =
        shim(&dir.path().join("held"), "journalctl", &format!("touch {}\nwhile [ ! -e {} ]; do sleep 0.02; done\n", entered.display(), release.display()));
    let mut held =
        command(&dir, &["storage"], &[NO_BUS, ("PATH", &path)]).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let started = std::time::Instant::now();
    while !entered.exists() {
        if started.elapsed().as_secs() >= 10 || held.try_wait().unwrap().is_some() {
            let _ = held.kill();
            panic!("the first open never read the journal");
        }
        std::thread::sleep(std::time::Duration::from_millis(20));
    }

    let out = universe(&dir, &["storage"], &[NO_BUS, ("PATH", &quick)]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(!marker.exists() && lines(&undone) == 1, "the second open closed it, its history still broken");
    std::fs::remove_dir(&rows).unwrap();
    let out = universe(&dir, &["storage"], &[NO_BUS, ("PATH", &quick)]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(lines(&rows), 1, "the third open filed it");
    std::fs::write(&release, "").unwrap();
    assert!(held.wait().unwrap().success());
    let out = universe(&dir, &["storage"], &[NO_BUS, ("PATH", &quick)]);
    assert!(out.status.success(), "{}", text(&out.stderr));

    let filed = std::fs::read_to_string(&rows).unwrap();
    assert_eq!(filed.lines().count(), 1, "{filed}");
    let row: serde_json::Value = serde_json::from_str(filed.trim()).unwrap();
    assert_eq!((row["session"].as_str(), row["unit"].as_str()), (Some("20261106-000000"), Some("universe-game-quest-20261106-000000.service")));
    assert_eq!(lines(&undone), 1);
    assert_eq!(std::fs::read_to_string(&other).unwrap(), "{\"session\":\"20261101-000000\",\"game\":\"other\"}\n");
}

#[test]
fn a_close_killed_mid_way_finishes_on_the_next_open_and_repeats_nothing() {
    use std::os::unix::process::ExitStatusExt;
    let dir = no_desktop();
    add_game(&dir, "Quest");
    let rows = dir.path().join("data/games/quest/sessions.jsonl");
    std::fs::create_dir_all(&rows).unwrap();
    let ended = dir.path().join("ended");
    let crash_once = |name: &str| format!("[ -e {0} ] || {{ touch {0}; kill -9 $PPID; exit 1; }}\n", dir.path().join(name).display());
    shim(&dir.path().join("modules/end/bin"), "end", &format!("{}echo \"$GAME_ID\" >> {}\n", crash_once("hook-crashed"), ended.display()));
    std::fs::write(dir.path().join("modules/end/module.toml"), "api = 2\nid = \"end\"\n[hooks]\nsession-end = \"bin/end\"\n").unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::write(&config, std::fs::read_to_string(&config).unwrap() + "[modules]\nenabled = [\"end\"]\n").unwrap();
    let (marker, undone) = left_open_after(&dir, "quest", "20261106-000000", &crash_once("undo-crashed"));

    let storage = || universe(&dir, &["storage"], &[NO_BUS]);
    assert_eq!(storage().status.signal(), Some(9), "killed in the undo");
    assert!(!marker.exists() && lines(&undone) == 0);
    assert_eq!(storage().status.signal(), Some(9), "the next open undid it, then was killed in the session-end hook");
    assert_eq!((lines(&undone), lines(&ended)), (1, 0));
    for _ in 0..2 {
        let out = storage();
        assert!(out.status.success(), "{}", text(&out.stderr));
        assert_eq!((lines(&undone), lines(&ended)), (1, 1), "each ran once");
    }
    std::fs::remove_dir(&rows).unwrap();
    let out = storage();
    assert!(out.status.success(), "{}", text(&out.stderr));
    let filed = std::fs::read_to_string(&rows).unwrap();
    assert_eq!(filed.lines().count(), 1, "{filed}");
    assert_eq!(serde_json::from_str::<serde_json::Value>(filed.trim()).unwrap()["session"], "20261106-000000");
    assert_eq!((lines(&undone), lines(&ended)), (1, 1));
}

#[test]
fn a_session_of_a_game_with_no_folder_is_dropped_without_failing_the_open() {
    let dir = no_desktop();
    let (marker, undone) = left_open(&dir, "gone", "20261106-000000");
    let aside = dir.path().join("state/closing-sessions");
    std::fs::create_dir_all(&aside).unwrap();
    let waiting = aside.join("20261105-000000.gone.json");
    std::fs::write(&waiting, serde_json::json!({"row": {"session": "20261105-000000", "game": "gone"}}).to_string()).unwrap();
    let out = universe(&dir, &["storage"], &[NO_BUS]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(!marker.exists() && !waiting.exists(), "no folder to file a row in: nothing is owed");
    assert!(!dir.path().join("data/games/gone").exists(), "and none is made for it");
    assert!(undone.exists(), "what the launch began is undone all the same");
}

const PAUSE_C: &str = r#"
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int matches(const char *path) {
    const char *suffix = getenv("PAUSE_SUFFIX");
    if (!suffix || !path) return 0;
    size_t n = strlen(path), m = strlen(suffix);
    return n >= m && strcmp(path + n - m, suffix) == 0;
}

static int pause_once(void) {
    char entered[4096], release[4096], refuse[4096];
    snprintf(entered, sizeof entered, "%s/entered", getenv("PAUSE_DIR"));
    snprintf(release, sizeof release, "%s/release", getenv("PAUSE_DIR"));
    snprintf(refuse, sizeof refuse, "%s/refuse", getenv("PAUSE_DIR"));
    if (access(entered, F_OK) == 0) return 0;
    FILE *f = fopen(entered, "w");
    if (f) fclose(f);
    while (access(release, F_OK) != 0 && access(getenv("PAUSE_DIR"), F_OK) == 0) usleep(20000);
    return access(refuse, F_OK) == 0;
}

int rename(const char *from, const char *to) {
    int (*real)(const char *, const char *) = dlsym(RTLD_NEXT, "rename");
    if (matches(from) && pause_once()) {
        errno = EACCES;
        return -1;
    }
    return real(from, to);
}

int linkat(int fromdir, const char *from, int todir, const char *to, int flags) {
    int (*real)(int, const char *, int, const char *, int) = dlsym(RTLD_NEXT, "linkat");
    if (matches(to)) pause_once();
    return real(fromdir, from, todir, to, flags);
}

int open64(const char *path, int flags, ...) {
    int (*real)(const char *, int, ...) = dlsym(RTLD_NEXT, "open64");
    va_list ap;
    va_start(ap, flags);
    int mode = (flags & O_CREAT) ? va_arg(ap, int) : 0;
    va_end(ap);
    int fd = real(path, flags, mode);
    if (fd >= 0 && (flags & O_CREAT) && matches(path)) pause_once();
    return fd;
}

int tcsetpgrp(int fd, pid_t group) {
    int (*real)(int, pid_t) = dlsym(RTLD_NEXT, "tcsetpgrp");
    if (getenv("PAUSE_HANDOVER") && group != getpgrp()) usleep(300000);
    return real(fd, group);
}
"#;

/// An `LD_PRELOAD` library: the first call of a process writing a path that ends in `PAUSE_SUFFIX` (a rename from it, a link or a
/// create to it) touches `PAUSE_DIR/entered` and waits for `PAUSE_DIR/release`, or for `PAUSE_DIR` to go; that rename then fails if
/// `PAUSE_DIR/refuse` is there. With `PAUSE_HANDOVER` set, a terminal handed to another group arrives 300 ms late. `None`, the reason
/// printed, without a C compiler.
fn pause_shim(dir: &std::path::Path) -> Option<std::path::PathBuf> {
    let (src, lib) = (dir.join("pause.c"), dir.join("pause.so"));
    std::fs::write(&src, PAUSE_C).unwrap();
    match Command::new("cc").args(["-shared", "-fPIC", "-o"]).arg(&lib).arg(&src).arg("-ldl").status() {
        Ok(s) if s.success() => Some(lib),
        other => {
            eprintln!("skipped: no C compiler to build the pause shim ({other:?})");
            None
        }
    }
}

fn wait_for(file: &std::path::Path, child: &mut std::process::Child) {
    let started = std::time::Instant::now();
    while !file.exists() {
        if started.elapsed().as_secs() >= 10 || child.try_wait().unwrap().is_some() {
            let _ = child.kill();
            let status = child.wait().unwrap();
            panic!("{} never came; the process {status}, its stderr:\n{}", file.display(), stderr_so_far(child));
        }
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
}

/// What a piped stderr holds now, without waiting on the children that may still hold it open.
fn stderr_so_far(child: &mut std::process::Child) -> String {
    use std::os::fd::AsRawFd;
    let Some(mut err) = child.stderr.take() else { return "(not piped)".into() };
    // SAFETY: the descriptor is the pipe's, open for as long as `err` lives.
    unsafe { libc::fcntl(err.as_raw_fd(), libc::F_SETFL, libc::fcntl(err.as_raw_fd(), libc::F_GETFL) | libc::O_NONBLOCK) };
    let mut got = Vec::new();
    let _ = std::io::Read::read_to_end(&mut err, &mut got);
    String::from_utf8_lossy(&got).into_owned()
}

/// The process is waiting for an flock another holds.
fn waits_on_a_lock(pid: u32) -> bool {
    std::fs::read_to_string("/proc/locks").unwrap().lines().any(|l| {
        let f: Vec<&str> = l.split_whitespace().collect();
        f.get(1) == Some(&"->") && f.get(5) == Some(&pid.to_string().as_str())
    })
}

fn rows_of(path: &std::path::Path) -> Vec<serde_json::Value> {
    std::fs::read_to_string(path).unwrap_or_default().lines().map(|l| serde_json::from_str(l).unwrap()).collect()
}

#[test]
fn a_recording_filed_while_a_close_files_its_row_leaves_both_rows() {
    if races_processes("a pause shim holds one process between another's steps") {
        return;
    }
    let dir = no_desktop();
    let Some(lib) = pause_shim(dir.path()) else { return };
    add_game(&dir, "Quest");
    let rows = dir.path().join("data/games/quest/sessions.jsonl");
    std::fs::write(&rows, "{\"session\":\"20261105-000000\",\"game\":\"quest\"}\n").unwrap();
    let clip = dir.path().join("clip.mkv");
    std::fs::write(&clip, "x").unwrap();
    let (pause, videos) = (dir.path().join("pause"), dir.path().join("Videos"));
    std::fs::create_dir_all(&pause).unwrap();
    let env = [NO_BUS, ("XDG_VIDEOS_DIR", videos.to_str().unwrap())];
    let held = [("LD_PRELOAD", lib.to_str().unwrap()), ("PAUSE_SUFFIX", "sessions.tmp"), ("PAUSE_DIR", pause.to_str().unwrap())];
    let mut filing = command(&dir, &["recording-file", "20261105-000000", clip.to_str().unwrap()], &[&env[..], &held].concat())
        .stdout(std::process::Stdio::null())
        .spawn()
        .unwrap();
    wait_for(&pause.join("entered"), &mut filing);

    left_open(&dir, "quest", "20261106-000000");
    let mut closing = command(&dir, &["storage"], &env).stdout(std::process::Stdio::null()).spawn().unwrap();
    let started = std::time::Instant::now();
    while closing.try_wait().unwrap().is_none() && !waits_on_a_lock(closing.id()) {
        assert!(started.elapsed().as_secs() < 10, "the close neither filed its row nor waited for the history");
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    std::fs::write(pause.join("release"), "").unwrap();
    assert!(filing.wait().unwrap().success());
    assert!(closing.wait().unwrap().success());

    let filed = rows_of(&rows);
    assert_eq!(filed.iter().map(|r| r["session"].as_str().unwrap()).collect::<Vec<_>>(), ["20261105-000000", "20261106-000000"]);
    assert!(filed[0]["recording"].as_str().unwrap().ends_with("quest/20261105-000000.mkv"), "{}", filed[0]);
    assert_eq!((filed[1]["unit"].as_str(), filed[1]["source"].as_str()), (Some("universe-game-quest-20261106-000000.service"), Some("universe")));
}

#[test]
fn a_history_cut_inside_a_character_lists_its_rows_and_takes_the_waiting_one_once() {
    let dir = no_desktop();
    add_game(&dir, "Quest");
    let rows = dir.path().join("data/games/quest/sessions.jsonl");
    let torn = "{\"session\":\"20261105-000000\",\"game\":\"quest\",\"command\":\"/jeux/é";
    let mut history = b"{\"session\":\"20261104-000000\",\"game\":\"quest\"}\n".to_vec();
    history.extend_from_slice(&torn.as_bytes()[..torn.len() - 1]);
    std::fs::write(&rows, &history).unwrap();
    let (_, undone) = left_open(&dir, "quest", "20261106-000000");

    for _ in 0..2 {
        let out = universe(&dir, &["storage"], &[NO_BUS]);
        assert!(out.status.success(), "{}", text(&out.stderr));
    }
    let out = universe(&dir, &["sessions", "quest", "--json"], &[NO_BUS]);
    assert!(out.status.success() && text(&out.stderr).contains(&rows.display().to_string()), "{}", text(&out.stderr));
    let listed: Vec<serde_json::Value> = serde_json::from_slice(&out.stdout).unwrap();
    let mut ids: Vec<_> = listed.iter().map(|r| r["session"].as_str().unwrap().to_owned()).collect();
    ids.sort();
    assert_eq!(ids, ["20261104-000000", "20261106-000000"]);
    let filed = String::from_utf8_lossy(&std::fs::read(&rows).unwrap()).into_owned();
    let last: serde_json::Value = serde_json::from_str(filed.lines().last().unwrap()).unwrap();
    assert_eq!((last["session"].as_str(), last["unit"].as_str()), (Some("20261106-000000"), Some("universe-game-quest-20261106-000000.service")));
    assert_eq!(filed.matches("20261106-000000\"").count(), 1, "{filed}");
    assert_eq!(lines(&undone), 1);
}

#[test]
fn a_recording_filed_while_the_close_records_refuse_writes_keeps_its_link_or_its_clip() {
    use std::os::unix::fs::PermissionsExt;
    let dir = no_desktop();
    add_game(&dir, "Quest");
    let rows = dir.path().join("data/games/quest/sessions.jsonl");
    std::fs::write(&rows, "{\"session\":\"20261105-000000\",\"game\":\"quest\"}\n").unwrap();
    let aside = dir.path().join("state/closing-sessions");
    std::fs::create_dir_all(&aside).unwrap();
    let mut closes = vec![];
    for session in ["20261105-000000", "20261106-000000"] {
        let record = serde_json::json!({"row": {"session": session, "game": "quest"}});
        std::fs::write(aside.join(format!("{session}.quest.json")), record.to_string()).unwrap();
        let held = std::fs::File::create(aside.join(format!("{session}.quest.lock"))).unwrap();
        held.lock().unwrap();
        closes.push(held);
    }
    let (pending, videos) = (dir.path().join("pending"), dir.path().join("Videos"));
    std::fs::create_dir_all(&pending).unwrap();
    let file = |session: &str| {
        let clip = pending.join(format!("{session}.mkv"));
        std::fs::write(&clip, "x").ok();
        let out = universe(&dir, &["recording-file", session, clip.to_str().unwrap()], &[NO_BUS, ("XDG_VIDEOS_DIR", videos.to_str().unwrap())]);
        (out, clip)
    };

    std::fs::set_permissions(&aside, std::fs::Permissions::from_mode(0o500)).unwrap();
    let (filed, _) = file("20261105-000000");
    let (waiting, clip) = file("20261106-000000");
    std::fs::set_permissions(&aside, std::fs::Permissions::from_mode(0o700)).unwrap();
    assert!(filed.status.success(), "{}", text(&filed.stderr));
    let linked = rows_of(&rows)[0]["recording"].as_str().map(std::path::PathBuf::from).unwrap();
    assert!(linked.ends_with("quest/20261105-000000.mkv") && linked.is_file(), "{linked:?}");
    assert!(!waiting.status.success());
    assert!(clip.is_file(), "left for the retry");
    assert!(!videos.join("universe/quest/20261106-000000.mkv").exists(), "and not also in place");

    let (retried, clip) = file("20261106-000000");
    assert!(retried.status.success(), "{}", text(&retried.stderr));
    assert!(!clip.exists());
    drop(closes);
    let out = universe(&dir, &["storage"], &[NO_BUS]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let filed = rows_of(&rows);
    assert_eq!(filed.iter().map(|r| r["session"].as_str().unwrap()).collect::<Vec<_>>(), ["20261105-000000", "20261106-000000"]);
    let linked = filed[1]["recording"].as_str().map(std::path::PathBuf::from).unwrap();
    assert!(linked.ends_with("quest/20261106-000000.mkv") && linked.is_file(), "{linked:?}");
}

/// Quest's recordings under `<dir>/Videos/universe`, and a `session-end` hook that files `.pending/<session>.mkv` there as capture's does,
/// under `ulimit -f` when `<dir>/limit` holds a block count; each run appends its status to the returned file.
fn recording_hook(dir: &tempfile::TempDir) -> (std::path::PathBuf, std::path::PathBuf) {
    add_game(dir, "Quest");
    let (root, filed, limit) = (dir.path().join("Videos/universe"), dir.path().join("filed"), dir.path().join("limit"));
    std::fs::create_dir_all(root.join(".pending")).unwrap();
    let body = format!(
        "trap '' XFSZ\n[ -e {limit} ] && ulimit -f \"$(cat {limit})\"\n\"$UNIVERSE_BIN\" recording-file \"$SESSION_ID\" {pending}/\"$SESSION_ID\".mkv\necho $? >> {filed}\n",
        limit = limit.display(),
        pending = root.join(".pending").display(),
        filed = filed.display(),
    );
    shim(&dir.path().join("modules/rec/bin"), "end", &body);
    std::fs::write(dir.path().join("modules/rec/module.toml"), "api = 2\nid = \"rec\"\n[hooks]\nsession-end = \"bin/end\"\n").unwrap();
    let config = dir.path().join("config/config.toml");
    let added = format!("[modules]\nenabled = [\"rec\"]\n[paths]\nrecordings_root = \"{}\"\n", root.display());
    std::fs::write(&config, std::fs::read_to_string(&config).unwrap() + &added).unwrap();
    (root, filed)
}

/// A close of Quest's `session` waiting aside, its row not yet filed, `undo` its one step.
fn closing(dir: &tempfile::TempDir, session: &str, undo: &str) -> std::path::PathBuf {
    let aside = dir.path().join("state/closing-sessions");
    std::fs::create_dir_all(&aside).unwrap();
    let row = serde_json::json!({"session": session, "game": "quest", "unit": format!("universe-game-quest-{session}.service")});
    let step = serde_json::json!({"step": "post_command", "command": undo, "cwd": "/", "env": {}});
    let record = aside.join(format!("{session}.quest.json"));
    std::fs::write(&record, serde_json::json!({"row": row, "undo": [step]}).to_string()).unwrap();
    record
}

#[test]
fn a_recording_its_folder_refuses_or_cuts_short_stays_whole_in_pending_and_unlinked() {
    if races_processes("a pause shim holds one process between another's steps") {
        return;
    }
    use std::os::unix::fs::PermissionsExt;
    let dir = no_desktop();
    let (root, filed) = recording_hook(&dir);
    let (pending, folder) = (root.join(".pending"), root.join("quest"));
    std::fs::create_dir_all(&folder).unwrap();
    let clip = vec![7u8; 300_000];
    let close = |session: &str, refusing: &std::path::Path| {
        std::fs::write(pending.join(format!("{session}.mkv")), &clip).unwrap();
        closing(&dir, session, ":");
        std::fs::set_permissions(refusing, std::fs::Permissions::from_mode(0o500)).unwrap();
        let out = universe(&dir, &["storage"], &[NO_BUS]);
        std::fs::set_permissions(refusing, std::fs::Permissions::from_mode(0o700)).unwrap();
        assert!(out.status.success(), "{}", text(&out.stderr));
    };
    close("20261105-000000", &folder);
    std::fs::write(dir.path().join("limit"), "64").unwrap();
    close("20261106-000000", &pending);
    std::fs::remove_file(dir.path().join("limit")).unwrap();

    let statuses = std::fs::read_to_string(&filed).unwrap();
    assert!(statuses.lines().count() == 2 && statuses.lines().all(|s| s != "0"), "a refused move and a short copy both fail: {statuses}");
    let rows = dir.path().join("data/games/quest/sessions.jsonl");
    let listed = rows_of(&rows);
    assert_eq!(listed.iter().map(|r| r["session"].as_str().unwrap()).collect::<Vec<_>>(), ["20261105-000000", "20261106-000000"]);
    assert!(listed.iter().all(|r| r["recording"].is_null()), "no row names a clip that is not whole: {listed:?}");
    assert_eq!(std::fs::read_dir(&folder).unwrap().count(), 0, "no partial file stays");

    for (session, moved) in [("20261105-000000", true), ("20261106-000000", false)] {
        let left = pending.join(format!("{session}.mkv"));
        assert_eq!(std::fs::read(&left).unwrap(), clip, "whole where the retry finds it");
        let mode = if moved { 0o700 } else { 0o500 };
        std::fs::set_permissions(&pending, std::fs::Permissions::from_mode(mode)).unwrap();
        let out = universe(&dir, &["recording-file", session, left.to_str().unwrap()], &[NO_BUS]);
        std::fs::set_permissions(&pending, std::fs::Permissions::from_mode(0o700)).unwrap();
        assert!(out.status.success(), "{}", text(&out.stderr));
        assert_eq!(left.exists(), !moved, "a copy linked leaves a source it cannot remove");
    }
    assert_eq!(std::fs::read_dir(&folder).unwrap().count(), 2, "no .part left beside them");
    for row in rows_of(&rows) {
        let linked = std::path::PathBuf::from(row["recording"].as_str().unwrap());
        assert_eq!(std::fs::read(&linked).unwrap(), clip, "{linked:?}");
    }

    let (left, history) = (pending.join("20261106-000000.mkv"), rows.parent().unwrap());
    let (before, linked) = (std::fs::read(&rows).unwrap(), folder.join("20261106-000000.mkv"));
    for (mode, refused) in [(0o500, true), (0o700, true), (0o700, false)] {
        std::fs::set_permissions(&pending, std::fs::Permissions::from_mode(mode)).unwrap();
        std::fs::set_permissions(history, std::fs::Permissions::from_mode(if refused { 0o500 } else { 0o700 })).unwrap();
        let out = universe(&dir, &["recording-file", "20261106-000000", left.to_str().unwrap()], &[NO_BUS]);
        std::fs::set_permissions(history, std::fs::Permissions::from_mode(0o700)).unwrap();
        std::fs::set_permissions(&pending, std::fs::Permissions::from_mode(0o700)).unwrap();
        assert_eq!(out.status.success(), !refused, "{}", text(&out.stderr));
        assert_eq!(std::fs::read(&linked).unwrap(), clip, "the linked clip stays whole");
        assert_eq!(left.exists(), refused, "the source stays only for a retry");
        assert_eq!(std::fs::read_dir(&folder).unwrap().count(), 2, "nothing staged stays beside them");
        if refused {
            assert_eq!(std::fs::read(&rows).unwrap(), before, "a refused history is left as it was");
        }
    }
    let listed = rows_of(&rows);
    assert_eq!(listed.len(), 2);
    assert_eq!(listed[1]["unit"], "universe-game-quest-20261106-000000.service");
    assert_eq!(std::path::Path::new(listed[1]["recording"].as_str().unwrap()), linked);

    let (session, unit) = ("20261107-000000", "universe-game-quest-20261107-000000.service");
    let mut history = std::fs::OpenOptions::new().append(true).open(&rows).unwrap();
    std::io::Write::write_all(&mut history, format!("{{\"session\":\"{session}\",\"game\":\"quest\",\"unit\":\"{unit}\"}}\n").as_bytes()).unwrap();
    let (left, obstruction) = (pending.join(format!("{session}.mkv")), folder.join(format!("{session}.mkv")));
    std::fs::write(&left, &clip).unwrap();
    std::fs::create_dir(&obstruction).unwrap();
    let before = std::fs::read_to_string(&rows).unwrap();
    let out = universe(&dir, &["recording-file", session, left.to_str().unwrap()], &[NO_BUS]);
    assert!(!out.status.success(), "a folder in the clip's place: {}", text(&out.stderr));
    assert_eq!(std::fs::read_to_string(&rows).unwrap(), before, "the folder is never linked");
    assert_eq!(std::fs::read(&left).unwrap(), clip, "whole where the retry finds it");
    assert_eq!(std::fs::read_dir(&folder).unwrap().count(), 3, "nothing staged beside the folder");
    std::fs::remove_dir(&obstruction).unwrap();
    let out = universe(&dir, &["recording-file", session, left.to_str().unwrap()], &[NO_BUS]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let row = rows_of(&rows).into_iter().find(|r| r["session"] == session).unwrap();
    assert_eq!(row["unit"], unit);
    assert_eq!(std::fs::read(row["recording"].as_str().unwrap()).unwrap(), clip, "a whole clip linked once the folder went");

    let Some(lib) = pause_shim(dir.path()) else { return };
    let (timeline, pause, newer) = (dir.path().join("timeline.json"), dir.path().join("pause"), vec![9u8; 1000]);
    std::fs::write(&timeline, r#"{"started_at": "2026-11-06T00:00:05+01:00", "pauses": [["2026-11-06T00:01:00+01:00", "2026-11-06T00:02:00+01:00"]]}"#)
        .unwrap();
    std::fs::create_dir_all(&pause).unwrap();
    for gate in ["release", "refuse"] {
        std::fs::write(pause.join(gate), "").unwrap();
    }
    let left = pending.join("20261106-000000.mkv");
    std::fs::write(&left, &newer).unwrap();
    let before = std::fs::read_to_string(&rows).unwrap();
    let held = [NO_BUS, ("LD_PRELOAD", lib.to_str().unwrap()), ("PAUSE_SUFFIX", ".next"), ("PAUSE_DIR", pause.to_str().unwrap())];
    let out = universe(&dir, &["recording-file", "--timeline", timeline.to_str().unwrap(), "20261106-000000", left.to_str().unwrap()], &held);
    assert!(!out.status.success(), "the new clip never took the old one's place: {}", text(&out.stderr));
    assert!(pause.join("entered").exists(), "the refusal came from the final rename: {}", text(&out.stderr));
    assert_eq!((std::fs::read(&linked).unwrap(), std::fs::read(&left).unwrap()), (clip.clone(), newer), "both clips where they were");
    assert_eq!(std::fs::read_dir(&folder).unwrap().count(), 3, "nothing staged stays beside them");
    assert_eq!(std::fs::read_to_string(&rows).unwrap(), before, "the row tells of the clip still there");
}

#[test]
fn a_recording_filed_after_the_record_refused_its_filed_note_lands_on_the_row() {
    use std::os::unix::fs::PermissionsExt;
    let dir = no_desktop();
    let (root, filed) = recording_hook(&dir);
    let session = "20261106-000000";
    std::fs::write(root.join(format!(".pending/{session}.mkv")), "x").unwrap();
    let aside = dir.path().join("state/closing-sessions");
    let record = closing(&dir, session, &format!("chmod 700 {}", aside.display()));
    std::fs::write(record.with_extension("lock"), "").unwrap();
    std::fs::set_permissions(&aside, std::fs::Permissions::from_mode(0o500)).unwrap();

    let out = universe(&dir, &["storage"], &[NO_BUS]);
    std::fs::set_permissions(&aside, std::fs::Permissions::from_mode(0o700)).unwrap();
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(std::fs::read_to_string(&filed).unwrap(), "0\n");
    assert!(!record.exists(), "the folder took writes again, so the close ended");
    let rows = rows_of(&dir.path().join("data/games/quest/sessions.jsonl"));
    assert_eq!(rows.len(), 1);
    let linked = rows[0]["recording"].as_str().map(std::path::PathBuf::from);
    assert!(linked.as_ref().is_some_and(|p| p.ends_with(format!("quest/{session}.mkv")) && p.is_file()), "{}", rows[0]);
}

fn set_commands(dir: &tempfile::TempDir, pre: &str, post: &str) {
    let out = universe(dir, &["set", "quest", &format!("pre_command={pre}"), &format!("post_command={post}")], &[]);
    assert!(out.status.success(), "{}", text(&out.stderr));
}

fn gate(dir: &std::path::Path) -> String {
    format!("touch {0}/entered; while [ ! -e {0}/release ] && [ -d {0} ]; do sleep 0.02; done", dir.display())
}

#[test]
fn a_launch_marker_appears_whole_and_an_open_leaves_a_starting_session_alone() {
    if races_processes("a pause shim holds one process between another's steps") {
        return;
    }
    let dir = no_desktop();
    let Some(lib) = pause_shim(dir.path()) else { return };
    add_game(&dir, "Quest");
    let (written, starting) = (dir.path().join("written"), dir.path().join("starting"));
    for d in [&written, &starting] {
        std::fs::create_dir_all(d).unwrap();
    }
    let undone = dir.path().join("undone");
    set_commands(&dir, &gate(&starting), &format!("echo undone >> {}", undone.display()));
    let held = [NO_BUS, ("LD_PRELOAD", lib.to_str().unwrap()), ("PAUSE_SUFFIX", "current-session.json"), ("PAUSE_DIR", written.to_str().unwrap())];
    let mut play =
        command(&dir, &["play", "quest", "--no-wait"], &held).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn().unwrap();
    let marker = dir.path().join("state/current-session.json");
    let open = || {
        let out = universe(&dir, &["storage"], &[NO_BUS]);
        assert!(out.status.success(), "{}", text(&out.stderr));
    };

    wait_for(&written.join("entered"), &mut play);
    open();
    std::fs::write(written.join("release"), "").unwrap();
    wait_for(&starting.join("entered"), &mut play);
    let read = || serde_json::from_str::<serde_json::Value>(&std::fs::read_to_string(&marker).unwrap()).unwrap();
    assert_eq!(read()["id"], "quest", "the open in the marker's write dropped nothing");
    open();
    assert_eq!(read()["id"], "quest", "a session still starting is not closed");
    assert_eq!(lines(&undone), 0);
    let mut again =
        command(&dir, &["play", "quest", "--no-wait"], &[NO_BUS]).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::piped()).spawn().unwrap();
    let asked = std::time::Instant::now();
    while again.try_wait().unwrap().is_none() {
        if asked.elapsed().as_secs() >= 10 {
            let _ = again.kill();
            panic!("a second launch waited on the one starting");
        }
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    let refused = again.wait_with_output().unwrap();
    assert!(!refused.status.success() && text(&refused.stderr).contains("is starting"), "{}", text(&refused.stderr));

    std::fs::write(starting.join("release"), "").unwrap();
    assert!(!play.wait().unwrap().success(), "no systemd: the start fails");
    assert!(!marker.exists());
    assert_eq!(lines(&undone), 1, "undone once");
    assert_eq!(lines(&dir.path().join("data/games/quest/sessions.jsonl")), 0, "a game that never started has no row");
    assert!(files_under(&dir.path().join("state/closing-sessions")).iter().all(|f| f.extension().is_none_or(|e| e != "json")));
}

#[test]
fn ctrl_c_in_a_pre_launch_hook_calls_the_launch_off_and_undoes_the_hook() {
    call_off_in_a_pre_launch_hook(false);
}

#[test]
fn a_pre_launch_hook_prompts_on_play_s_terminal_and_a_ctrl_c_typed_there_calls_it_off() {
    call_off_in_a_pre_launch_hook(true);
}

fn call_off_in_a_pre_launch_hook(on_a_terminal: bool) {
    if races_processes("a Ctrl-C ends a hook mid-launch") {
        return;
    }
    use std::os::fd::FromRawFd;
    use std::os::unix::process::CommandExt;
    let dir = no_desktop();
    add_game(&dir, "Quest");
    let hook = dir.path().join("hook");
    std::fs::create_dir_all(&hook).unwrap();
    let bin = dir.path().join("modules/pre/bin");
    let ask = if on_a_terminal { format!("read answer < /dev/tty; echo \"$answer\" > {}/got\n", hook.display()) } else { String::new() };
    // No command for sh to wait on once entered is there: a Ctrl-C landing as one exits normally is ignored, and the call-off waits out the timeout.
    shim(&bin, "pre", &format!("{ask}sleep 30 &\necho $$ $! > {0}/pids\n: > {0}/entered\nexec sleep 30\n", hook.display()));
    shim(&bin, "end", &format!("echo ended >> {}/ended\n", hook.display()));
    std::fs::write(dir.path().join("modules/pre/module.toml"), "api = 2\nid = \"pre\"\n[hooks]\npre-launch = \"bin/pre\"\nsession-end = \"bin/end\"\n")
        .unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::write(&config, std::fs::read_to_string(&config).unwrap() + "[modules]\nenabled = [\"pre\"]\n").unwrap();
    let lib = if on_a_terminal { pause_shim(dir.path()) } else { None };
    let late = lib.as_ref().map(|l| [("LD_PRELOAD", l.to_str().unwrap()), ("PAUSE_HANDOVER", "1")]);
    let mut cmd = command(&dir, &["play", "quest", "--no-wait"], &[&[NO_BUS][..], late.as_ref().map_or(&[][..], |l| &l[..])].concat());
    cmd.stdout(std::process::Stdio::null()).stderr(std::process::Stdio::piped());
    let mut keys = None;
    if on_a_terminal {
        let (mut primary, mut terminal) = (0, 0);
        // SAFETY: openpty fills both descriptors; no name, settings or size is asked for.
        assert_eq!(unsafe { libc::openpty(&mut primary, &mut terminal, std::ptr::null_mut(), std::ptr::null(), std::ptr::null()) }, 0);
        // SAFETY: the terminal goes to the child as its stdin, the primary types on it.
        let (stdin, mut typed) = unsafe { (std::fs::File::from_raw_fd(terminal), std::fs::File::from_raw_fd(primary)) };
        std::io::Write::write_all(&mut typed, b"yes\n").unwrap();
        keys = Some(typed);
        // SAFETY: between fork and exec, setsid and ioctl alone: the pty becomes the child's controlling terminal, it its foreground.
        unsafe {
            cmd.stdin(stdin).pre_exec(|| {
                if libc::setsid() < 0 || libc::ioctl(0, libc::TIOCSCTTY, 0) < 0 {
                    return Err(std::io::Error::last_os_error());
                }
                Ok(())
            });
        }
    }
    let mut play = cmd.spawn().unwrap();
    wait_for(&hook.join("entered"), &mut play);
    match keys.as_mut() {
        Some(typed) => std::io::Write::write_all(typed, b"\x03").unwrap(),
        // SAFETY: the child is ours and still running.
        None => assert_eq!(unsafe { libc::kill(play.id() as i32, libc::SIGINT) }, 0),
    };
    let out = play.wait_with_output().unwrap();
    assert!(!out.status.success() && text(&out.stderr).contains("called off"), "{}", text(&out.stderr));
    if on_a_terminal {
        assert_eq!(std::fs::read_to_string(hook.join("got")).unwrap().trim(), "yes", "the hook read its answer, not stopped in the background");
    }
    let pids: Vec<i32> = std::fs::read_to_string(hook.join("pids")).unwrap().split_whitespace().map(|p| p.parse().unwrap()).collect();
    let by = std::time::Instant::now() + std::time::Duration::from_secs(10);
    // A zombie counts as gone: a container's PID 1 (CI's `tail -f /dev/null`) never reaps the orphaned child.
    let running = |pid: i32| {
        std::fs::read_to_string(format!("/proc/{pid}/stat")).is_ok_and(|stat| stat.rsplit_once(") ").is_some_and(|(_, state)| !state.starts_with('Z')))
    };
    while pids.iter().any(|p| running(*p)) {
        assert!(std::time::Instant::now() < by, "the hook and its child outlived the launch");
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    assert_eq!(lines(&hook.join("ended")), 1, "the hook's session-end undid it");
    assert!(!dir.path().join("state/current-session.json").exists());
    assert_eq!(lines(&dir.path().join("data/games/quest/sessions.jsonl")), 0, "no row");
    assert!(files_under(&dir.path().join("state/closing-sessions")).iter().all(|f| f.extension().is_none_or(|e| e != "json")));
}

#[test]
fn a_pre_launch_hook_that_cannot_start_gives_play_s_terminal_back() {
    if races_processes("play hands its terminal to a hook and takes it back") {
        return;
    }
    use std::os::fd::FromRawFd;
    use std::os::unix::process::CommandExt;
    let dir = no_desktop();
    add_game(&dir, "Quest");
    shim(&dir.path().join("modules/pre/bin"), "pre", "");
    std::fs::write(dir.path().join("modules/pre/bin/pre"), "#!/nonexistent/interpreter\n").unwrap();
    std::fs::write(dir.path().join("modules/pre/module.toml"), "api = 2\nid = \"pre\"\n[hooks]\npre-launch = \"bin/pre\"\n").unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::write(&config, std::fs::read_to_string(&config).unwrap() + "[modules]\nenabled = [\"pre\"]\n").unwrap();
    let play = command(&dir, &["play", "quest", "--no-wait"], &[NO_BUS]);
    let got = dir.path().join("got");
    let mut script = Command::new("sh");
    script
        .arg("-c")
        .arg(format!("\"$0\" play quest --no-wait 2> /dev/null; read next < /dev/tty; echo \"$next\" > {}", got.display()))
        .arg(play.get_program())
        .envs(play.get_envs().filter_map(|(k, v)| v.map(|v| (k, v))))
        .stdout(std::process::Stdio::null());
    let (mut primary, mut terminal) = (0, 0);
    // SAFETY: openpty fills both descriptors; no name, settings or size is asked for.
    assert_eq!(unsafe { libc::openpty(&mut primary, &mut terminal, std::ptr::null_mut(), std::ptr::null(), std::ptr::null()) }, 0);
    // SAFETY: the terminal goes to the script as its stdin, the primary types on it.
    let (stdin, mut typed) = unsafe { (std::fs::File::from_raw_fd(terminal), std::fs::File::from_raw_fd(primary)) };
    std::io::Write::write_all(&mut typed, b"after\n").unwrap();
    // SAFETY: between fork and exec, setsid and ioctl alone: the pty becomes the script's controlling terminal, it its foreground.
    unsafe {
        script.stdin(stdin).pre_exec(|| {
            if libc::setsid() < 0 || libc::ioctl(0, libc::TIOCSCTTY, 0) < 0 {
                return Err(std::io::Error::last_os_error());
            }
            Ok(())
        });
    }
    let mut running = script.spawn().unwrap();
    let by = std::time::Instant::now() + std::time::Duration::from_secs(5);
    while running.try_wait().unwrap().is_none() {
        if std::time::Instant::now() > by {
            let _ = running.kill();
            panic!("the script was left in the background of its terminal");
        }
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    assert_eq!(std::fs::read_to_string(&got).unwrap().trim(), "after", "the next command read its terminal");
}

#[test]
fn a_launch_killed_before_its_game_started_is_undone_on_the_next_open() {
    use std::os::unix::process::ExitStatusExt;
    let dir = no_desktop();
    add_game(&dir, "Quest");
    let undone = dir.path().join("undone");
    let crash_once = |name: &str| format!("[ -e {0} ] || {{ touch {0}; kill -9 $PPID; exit 1; }}; ", dir.path().join(name).display());
    let play = || universe(&dir, &["play", "quest", "--no-wait"], &[NO_BUS]);
    let open = || {
        let out = universe(&dir, &["storage"], &[NO_BUS]);
        assert!(out.status.success(), "{}", text(&out.stderr));
    };

    let prepared = dir.path().join("prepared");
    shim(&dir.path().join("modules/pre/bin"), "pre", &format!("echo >> {}; {}\n", prepared.display(), crash_once("hook-crashed")));
    std::fs::write(dir.path().join("modules/pre/module.toml"), "api = 2\nid = \"pre\"\n[hooks]\npre-launch = \"bin/pre\"\n").unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::write(&config, std::fs::read_to_string(&config).unwrap() + "[modules]\nenabled = [\"pre\"]\n").unwrap();

    set_commands(&dir, &crash_once("pre-crashed"), &format!("echo undone >> {}", undone.display()));
    assert_eq!(play().status.signal(), Some(9), "killed in its pre-launch hook");
    assert!(dir.path().join("state/current-session.json").exists(), "the game was held from its hook on");
    assert_eq!(play().status.signal(), Some(9), "the retry ran its hook again, then was killed in pre_command");
    assert_eq!((lines(&prepared), lines(&undone)), (2, 0));
    open();
    assert_eq!(lines(&undone), 1, "the next open undid what the launch began");

    set_commands(&dir, ":", &format!("{}echo undone >> {}", crash_once("undo-crashed"), undone.display()));
    assert_eq!(play().status.signal(), Some(9), "the start failed, then the undo was killed");
    assert_eq!(lines(&undone), 1);
    for _ in 0..2 {
        open();
        assert_eq!(lines(&undone), 2, "the next open undid it, once");
    }
    assert!(!dir.path().join("state/current-session.json").exists());
    assert_eq!(lines(&dir.path().join("data/games/quest/sessions.jsonl")), 0, "neither launch left a row");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_store_uninstall_under_way_refuses_a_launch_in_another_process_and_spares_another_game() {
    let Some(bus) = testbus::Bus::start() else { return };
    let systemd = Starts::serve(&bus).await;
    let dir = no_desktop();
    let (gate_dir, launched) = (dir.path().join("gate"), dir.path().join("launched"));
    std::fs::create_dir_all(&gate_dir).unwrap();
    std::fs::write(dir.path().join("config/config.toml"), "schema = 1\n[desktop]\nprofile = \"none\"\n[sources]\nenabled = [\"held\"]\n").unwrap();
    let source = dir.path().join("sources/held");
    shim(&source, "run", &format!("case \"$1\" in uninstall) {} ;; esac\necho '{{\"event\":\"done\"}}'\n", gate(&gate_dir)));
    std::fs::write(source.join("source.toml"), "api = 2\nid = \"held\"\nname = \"Held\"\nexe = \"run\"\ncapabilities = [\"uninstall\"]\n").unwrap();
    for (id, sid) in [("quest", "q1"), ("other", "o1")] {
        let folder = dir.path().join("games").join(id);
        std::fs::create_dir_all(&folder).unwrap();
        std::fs::write(folder.join("run.sh"), "").unwrap();
        std::fs::create_dir_all(dir.path().join("data/games").join(id)).unwrap();
        std::fs::write(
            dir.path().join("data/games").join(id).join("game.toml"),
            format!(
                "schema = 1\nid = \"{id}\"\ntitle = \"{id}\"\n[source]\nkind = \"held\"\nid = \"{sid}\"\ndir = \"{0}\"\n[launch]\nrunner = \"linux\"\nexe = \"{0}/run.sh\"\npre_command = \"echo {id} >> {1}\"\n",
                folder.display(),
                launched.display()
            ),
        )
        .unwrap();
    }

    let mut uninstall = command(&dir, &["uninstall", "quest", "-y"], &[NO_BUS]).stdout(std::process::Stdio::null()).spawn().unwrap();
    wait_for(&gate_dir.join("entered"), &mut uninstall);
    let play = universe(&dir, &["play", "quest", "--no-wait"], &[NO_BUS]);
    assert!(!play.status.success() && text(&play.stderr).contains("busy:"), "{}", text(&play.stderr));
    assert!(!dir.path().join("state/current-session.json").exists());
    let other = universe(&dir, &["play", "other", "--no-wait"], &[("DBUS_SESSION_BUS_ADDRESS", &bus.address)]);
    assert!(!text(&other.stderr).contains("busy:"), "{}", text(&other.stderr));
    assert!(systemd.units().iter().any(|unit| unit.starts_with("universe-game-other-")), "{:?}", systemd.units());
    assert_eq!(std::fs::read_to_string(&launched).unwrap_or_default(), "other\n", "only the other game's launch began");
    std::fs::write(gate_dir.join("release"), "").unwrap();
    assert!(uninstall.wait().unwrap().success());
}

#[test]
fn a_close_whose_record_cannot_be_noted_runs_every_step_and_ends_once_writable() {
    use std::os::unix::fs::PermissionsExt;
    let dir = no_desktop();
    add_game(&dir, "Quest");
    let ended = dir.path().join("ended");
    shim(&dir.path().join("modules/end/bin"), "end", &format!("echo \"$GAME_ID\" >> {}\n", ended.display()));
    std::fs::write(dir.path().join("modules/end/module.toml"), "api = 2\nid = \"end\"\n[hooks]\nsession-end = \"bin/end\"\n").unwrap();
    let config = dir.path().join("config/config.toml");
    std::fs::write(&config, std::fs::read_to_string(&config).unwrap() + "[modules]\nenabled = [\"end\"]\n").unwrap();
    let undone = dir.path().join("undone");
    let step = |n: &str| serde_json::json!({"step": "post_command", "command": format!("echo {n} >> {}", undone.display()), "cwd": "/", "env": {}});
    let aside = dir.path().join("state/closing-sessions");
    std::fs::create_dir_all(&aside).unwrap();
    let record = aside.join("20261106-000000.quest.json");
    let row = serde_json::json!({"session": "20261106-000000", "game": "quest", "unit": "universe-game-quest-20261106-000000.service"});
    std::fs::write(&record, serde_json::json!({"row": row, "undo": [step("first"), step("second")]}).to_string()).unwrap();
    std::fs::write(record.with_extension("lock"), "").unwrap();
    std::fs::set_permissions(&aside, std::fs::Permissions::from_mode(0o500)).unwrap();
    let rows = dir.path().join("data/games/quest/sessions.jsonl");

    let out = universe(&dir, &["storage"], &[NO_BUS]);
    std::fs::set_permissions(&aside, std::fs::Permissions::from_mode(0o700)).unwrap();
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(text(&out.stderr).contains(&aside.display().to_string()), "{}", text(&out.stderr));
    assert_eq!(std::fs::read_to_string(&undone).unwrap(), "second\nfirst\n", "every step ran, the last first");
    assert_eq!((lines(&ended), lines(&rows)), (1, 1));
    assert!(record.exists(), "kept for the next open");

    let out = universe(&dir, &["storage"], &[NO_BUS]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(!record.exists());
    assert_eq!(lines(&rows), 1, "filed once");
    assert_eq!((lines(&undone), lines(&ended)), (4, 2), "the steps it could not note ran again");
}

#[test]
fn journal_add_files_an_entry_the_journal_lists_and_calls_only_a_refusal_invalid() {
    let dir = tempfile::tempdir().unwrap();
    let exe = dir.path().join("quest.sh");
    std::fs::write(&exe, "").unwrap();
    let added = universe(&dir, &["add", exe.to_str().unwrap(), "--runner", "linux", "--title", "Quest", "--json"], &[]);
    let game: serde_json::Value = serde_json::from_slice(&added.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&added.stderr)));
    let id = game["result"]["id"].as_str().unwrap();
    let sid = "20261004-120000";
    let game_dir = dir.path().join("data/games").join(id);
    let (shot, frame) = (game_dir.join("screenshots/20261004-121500.png"), game_dir.join("journal/attachments/20261004-120000-1.png"));
    let copied = game_dir.join("journal/attachments/20261004-123000.png");
    for file in [&shot, &frame, &copied] {
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        std::fs::write(file, "png").unwrap();
    }
    let entry = serde_json::json!({
        "session": sid, "game": id, "written_at": "2026-10-04T13:00:00+02:00", "lang": "en", "title": "First steps",
        "provider": "test", "paragraphs": ["Left the cave."], "next_up": "",
        "images": ["attachments/20261004-121500.png", "attachments/20261004-120000-1.png", "attachments/20261004-123000.png"],
    });
    let out = universe(&dir, &["journal-add", sid, &entry.to_string()], &[]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let listed: serde_json::Value = serde_json::from_slice(&universe(&dir, &["journal", id, "--json"], &[]).stdout).unwrap();
    let listed = listed.as_array().unwrap();
    assert_eq!(listed.len(), 1, "{listed:?}");
    assert_eq!(
        (&listed[0]["session"], &listed[0]["game"], &listed[0]["state"], &listed[0]["paragraphs"]),
        (&serde_json::json!(sid), &serde_json::json!(id), &serde_json::json!("written"), &entry["paragraphs"])
    );
    assert_eq!(listed[0]["images"], serde_json::json!([shot, frame, copied]), "an import's attachments/<shot> is the shot screenshots/ holds");

    // modules/journal gives up on "invalid:"; on "not found:" it writes the file itself at once, on anything else after retries.
    let escape = "../x";
    for (case, session, entry, refused) in [
        ("not JSON", sid, "{".to_string(), true),
        ("another session's", sid, serde_json::json!({"session": "20261004-130000", "game": id, "title": "t"}).to_string(), true),
        ("no title, no paragraphs", sid, serde_json::json!({"session": sid, "game": id}).to_string(), true),
        ("an image out of the journal", sid, serde_json::json!({"session": sid, "game": id, "title": "t", "images": ["../x.png"]}).to_string(), true),
        ("a session that is a path", escape, serde_json::json!({"session": escape, "game": id, "title": "t"}).to_string(), true),
        ("a path given only as the argument", escape, serde_json::json!({"game": id, "title": "t"}).to_string(), true),
        ("a game the library lost", sid, serde_json::json!({"session": sid, "game": "gone", "title": "t"}).to_string(), false),
    ] {
        let out = universe(&dir, &["journal-add", session, &entry], &[]);
        let err = text(&out.stderr);
        assert_eq!(out.status.code(), Some(1), "{case}: {err}");
        assert_eq!(err.contains("invalid:"), refused, "{case}: {err}");
    }
    let escaped: Vec<_> = files_under(dir.path()).into_iter().filter(|p| p.file_name().is_some_and(|n| n == "x.json")).collect();
    assert!(escaped.is_empty(), "{escaped:?}");

    let out = universe(&dir, &["journal", id, "--remove", sid, "--yes"], &[]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let listed: serde_json::Value = serde_json::from_slice(&universe(&dir, &["journal", id, "--json"], &[]).stdout).unwrap();
    assert_eq!(listed, serde_json::json!([]));
    assert!(shot.is_file() && !frame.exists() && !copied.exists(), "the entry's frames and copies go with it, the player's shot stays");

    let out = universe(&dir, &["journal", id, "--retry"], &[]);
    assert!(out.status.success(), "nothing waiting: {}", text(&out.stderr));
    let deferred = serde_json::json!({"session": sid, "game": id, "until": "2026-10-04T13:00:00+02:00", "reason": "rate limited"});
    std::fs::write(game_dir.join(format!("journal/{sid}.deferred.json")), deferred.to_string()).unwrap();
    assert_eq!(universe(&dir, &["journal", id, "--retry"], &[]).status.code(), Some(1), "a session the library lost cannot be written");
    let out = universe(&dir, &["--json", "journal", id, "--retry"], &[]);
    let retried: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stdout)));
    assert_eq!((out.status.code(), &retried["ok"], &retried["result"]["due"]), (Some(1), &serde_json::json!(false), &serde_json::json!(1)), "{retried}");
}

#[test]
fn a_ludusavi_lookup_dies_with_the_cli_killed_mid_way() {
    if races_processes("the CLI is killed mid-way") {
        return;
    }
    let dir = no_desktop();
    let bin = dir.path().join("bin");
    std::fs::create_dir_all(&bin).unwrap();
    let pid_file = dir.path().join("ludusavi.pid");
    let stub = bin.join("ludusavi");
    std::fs::write(&stub, format!("#!/bin/sh\necho $$ > {0}.part && mv {0}.part {0}\nexec sleep 60\n", pid_file.display())).unwrap();
    std::fs::set_permissions(&stub, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
    let exe = dir.path().join("quest.sh");
    std::fs::write(&exe, "").unwrap();
    let added = universe(&dir, &["add", exe.to_str().unwrap(), "--runner", "linux", "--title", "Quest", "--json"], &[]);
    let game: serde_json::Value = serde_json::from_slice(&added.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&added.stderr)));
    let path = format!("{}:{}", bin.display(), std::env::var("PATH").unwrap_or_default());
    let mut cli = command(&dir, &["saves", "backup", game["result"]["id"].as_str().unwrap()], &[("PATH", &path)])
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .unwrap();
    let started = std::time::Instant::now();
    let pid = loop {
        if let Ok(pid) = std::fs::read_to_string(&pid_file) {
            break pid.trim().parse::<i32>().unwrap();
        }
        if started.elapsed().as_secs() >= 10 || cli.try_wait().unwrap().is_some() {
            let _ = cli.kill();
            let _ = cli.wait();
            panic!("the CLI never ran ludusavi");
        }
        std::thread::sleep(std::time::Duration::from_millis(20));
    };
    cli.kill().unwrap();
    cli.wait().unwrap();
    // Reaped, or a zombie its new parent has yet to reap: either way it runs no more.
    let alive = || std::fs::read_to_string(format!("/proc/{pid}/stat")).is_ok_and(|s| s.rsplit_once(") ").is_some_and(|(_, rest)| !rest.starts_with('Z')));
    let killed = std::time::Instant::now();
    while alive() && killed.elapsed().as_secs() < 10 {
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    let outlived = alive();
    if outlived {
        // SAFETY: a plain signal to a pid this test started.
        unsafe { libc::kill(pid, libc::SIGKILL) };
    }
    assert!(!outlived, "ludusavi {pid} outlived the CLI");
}

const FIXTURE_SAVES: &str = "drive_c/users/steamuser/AppData/Roaming/Fixture";

/// Fixture Game in a Proton prefix, keeping `keep` backups, with the real ludusavi behind a script on PATH.
struct SavedGame {
    dir: tempfile::TempDir,
    path: String,
    live: std::path::PathBuf,
}

impl SavedGame {
    /// `before` is shell, run ahead of every backup that writes; `$path` is where ludusavi will write it. A `crash` file kills the CLI once such a backup is written.
    /// None where ludusavi is not on PATH, which fails only where UNIVERSE_TEST_LUDUSAVI asks for it (the dev shell, the Nix check).
    fn new(keep: u32, before: impl Fn(&std::path::Path) -> String) -> Option<SavedGame> {
        let Some(real) = std::env::split_paths(&std::env::var_os("PATH").unwrap()).map(|d| d.join("ludusavi")).find(|p| p.is_file()) else {
            assert!(std::env::var_os("UNIVERSE_TEST_LUDUSAVI").is_none(), "ludusavi is not on PATH, and UNIVERSE_TEST_LUDUSAVI requires it");
            eprintln!("skipped: ludusavi is not on PATH");
            return None;
        };
        let dir = no_desktop();
        std::fs::write(dir.path().join("config/config.toml"), format!("schema = 1\n[desktop]\nprofile = \"none\"\n[saves]\nkeep = {keep}\n")).unwrap();
        let bin = dir.path().join("bin");
        std::fs::create_dir_all(&bin).unwrap();
        let script = format!(
            "#!/bin/sh\npath=; prev=; writes=\nfor a in \"$@\"; do [ \"$prev\" = --path ] && path=$a; prev=$a; done\ncase \" $* \" in *\" --preview \"*) ;; *\" backup \"*)\nwrites=1\n{}\n;; esac\n{} \"$@\"\nstatus=$?\n[ -n \"$writes\" ] && [ -e {} ] && kill -9 $PPID\nexit $status\n",
            before(dir.path()),
            real.display(),
            dir.path().join("crash").display()
        );
        std::fs::write(bin.join("ludusavi"), script).unwrap();
        std::fs::set_permissions(bin.join("ludusavi"), std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
        let tools = dir.path().join("data/ludusavi");
        std::fs::create_dir_all(&tools).unwrap();
        let entry = |title: &str, folder: &str| format!("{title}:\n  files:\n    \"<winAppData>/{folder}\":\n      when:\n        - os: windows\n");
        std::fs::write(tools.join("manifest.yaml"), entry("Fixture Game", "Fixture") + &entry("Other Game", "Other")).unwrap();
        let now = chrono::Utc::now().to_rfc3339();
        std::fs::write(tools.join("cache.yaml"), format!("manifests:\n  \"https://raw.githubusercontent.com/mtkennerly/ludusavi-manifest/master/data/manifest.yaml\":\n    checked: \"{now}\"\n    updated: \"{now}\"\n")).unwrap();
        let exe = dir.path().join("Game.exe");
        std::fs::write(&exe, b"MZ").unwrap();
        let added = universe(&dir, &["add", exe.to_str().unwrap(), "--runner", "proton", "--title", "Fixture Game", "--json"], &[]);
        assert!(added.status.success(), "{}", text(&added.stderr));
        let live = dir.path().join("data/prefixes/fixture-game").join(FIXTURE_SAVES);
        std::fs::create_dir_all(&live).unwrap();
        let path = format!("{}:{}", bin.display(), std::env::var("PATH").unwrap_or_default());
        Some(SavedGame { dir, path, live })
    }

    fn saves(&self, args: &[&str]) -> std::process::Output {
        universe(&self.dir, &[&["saves"], args].concat(), &[("PATH", &self.path)])
    }

    fn spawn_backup(&self) -> std::process::Child {
        self.spawn(&["backup", "fixture-game"])
    }

    fn spawn(&self, args: &[&str]) -> std::process::Child {
        command(&self.dir, &[&["saves"], args].concat(), &[("PATH", &self.path)])
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::piped())
            .spawn()
            .unwrap()
    }

    fn put(&self, slot: &str, bytes: &str) {
        std::fs::write(self.live.join(slot), bytes).unwrap();
    }

    fn read(&self, slot: &str) -> String {
        std::fs::read_to_string(self.live.join(slot)).unwrap()
    }

    /// What each backup holds of `slot`, read from the backup itself.
    fn held(&self, slot: &str) -> Vec<String> {
        let list = self.saves(&["list", "fixture-game", "--json"]);
        let data: serde_json::Value = serde_json::from_slice(&list.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&list.stderr)));
        let file = |b: &serde_json::Value| std::path::Path::new(b["path"].as_str().unwrap()).join("drive-0/universe/prefix").join(FIXTURE_SAVES).join(slot);
        data["backups"].as_array().unwrap().iter().map(|b| std::fs::read_to_string(file(b)).unwrap_or_default()).collect()
    }

    fn mapping(&self) -> std::path::PathBuf {
        self.dir.path().join("data/saves/fixture-game/Fixture Game/mapping.yaml")
    }

    /// Other Game beside the fixture, with a save.
    fn add_other_game(&self) {
        let exe = self.dir.path().join("Other.exe");
        std::fs::write(&exe, b"MZ").unwrap();
        let added = universe(&self.dir, &["add", exe.to_str().unwrap(), "--runner", "proton", "--title", "Other Game", "--json"], &[]);
        assert!(added.status.success(), "{}", text(&added.stderr));
        let live = self.dir.path().join("data/prefixes/other-game/drive_c/users/steamuser/AppData/Roaming/Other");
        std::fs::create_dir_all(&live).unwrap();
        std::fs::write(live.join("slot1.sav"), "other").unwrap();
    }

    /// The process `args` start, stopped by a fifo in the mapping's place where it first reads it. Writing `mapping` to the fifo lets it go; anyone else finds the file `mapping` back in its place.
    fn stopped_at_the_mapping(&self, args: &[&str], mapping: &str) -> (std::process::Child, std::fs::File) {
        use std::os::unix::fs::OpenOptionsExt;
        let file = self.mapping();
        let beside = file.with_file_name("beside.yaml");
        std::fs::write(&beside, mapping).unwrap();
        // A fifo in the mapping's place stops the first process between reading the mapping and acting on it.
        std::fs::remove_file(&file).unwrap();
        rustix::fs::mknodat(rustix::fs::CWD, &file, rustix::fs::FileType::Fifo, rustix::fs::Mode::from_raw_mode(0o600), 0).unwrap();
        let process = self.spawn(args);
        let started = std::time::Instant::now();
        let fifo = loop {
            match std::fs::OpenOptions::new().write(true).custom_flags(libc::O_NONBLOCK).open(&file) {
                Ok(fifo) => break fifo,
                Err(_) if started.elapsed().as_secs() < 10 => std::thread::sleep(std::time::Duration::from_millis(5)),
                Err(e) => panic!("{args:?} never read the mapping: {e}"),
            }
        };
        std::fs::rename(&beside, &file).unwrap();
        (process, fifo)
    }

    fn backup_folder(&self) -> std::path::PathBuf {
        let list = self.saves(&["list", "fixture-game", "--json"]);
        let data: serde_json::Value = serde_json::from_slice(&list.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&list.stderr)));
        data["backups"][0]["path"].as_str().unwrap().into()
    }
}

/// ludusavi cannot write slot2.sav while `obstruct` exists, whichever folder of the second it picks.
fn slot2_obstructed(dir: &std::path::Path) -> String {
    format!(
        "if [ -e {flag} ]; then\nrel=drive-0/universe/prefix/{FIXTURE_SAVES}/slot2.sav\nrm -rf \"$path/Fixture Game/$rel\"\nmkdir -p \"$path/Fixture Game/$rel/taken\"\nnow=$(date +%s)\nfor s in 0 1 2 3 4 5; do mkdir -p \"$path/Fixture Game/backup-$(date -u -d @$((now + s)) +%Y%m%dT%H%M%SZ)/$rel/taken\"; done\nfi",
        flag = dir.join("obstruct").display()
    )
}

fn clear_obstruction(game: &SavedGame) {
    fn remove_slot2_folders(dir: &std::path::Path) {
        for entry in std::fs::read_dir(dir).into_iter().flatten().flatten().filter(|e| e.path().is_dir()) {
            if entry.file_name() == "slot2.sav" {
                std::fs::remove_dir_all(entry.path()).unwrap();
            } else {
                remove_slot2_folders(&entry.path());
            }
        }
    }
    std::fs::remove_file(game.dir.path().join("obstruct")).unwrap();
    remove_slot2_folders(&game.dir.path().join("data/saves"));
}

#[test]
fn a_restore_whose_backup_failed_part_way_refuses_and_its_retry_keeps_every_save() {
    let Some(game) = SavedGame::new(2, slot2_obstructed) else { return };
    game.put("slot1.sav", "one");
    game.put("slot2.sav", "two");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    game.put("slot1.sav", "newer one");
    game.put("slot2.sav", "newer two");

    std::fs::write(game.dir.path().join("obstruct"), "").unwrap();
    let refused = game.saves(&["restore", "fixture-game", "--yes"]);
    assert!(!refused.status.success(), "{}", text(&refused.stdout));
    assert_eq!((game.read("slot1.sav").as_str(), game.read("slot2.sav").as_str()), ("newer one", "newer two"));

    clear_obstruction(&game);
    let retry = game.saves(&["restore", "fixture-game", "--yes"]);
    assert!(retry.status.success(), "{}", text(&retry.stderr));
    assert_eq!((game.read("slot1.sav").as_str(), game.read("slot2.sav").as_str()), ("one", "two"));
    assert!(
        game.held("slot1.sav").contains(&"newer one".to_string()) && game.held("slot2.sav").contains(&"newer two".to_string()),
        "{:?}",
        game.held("slot2.sav")
    );
}

#[test]
fn a_backup_that_failed_part_way_at_a_limit_of_one_loses_nothing_and_its_retry_is_whole() {
    let Some(game) = SavedGame::new(1, slot2_obstructed) else { return };
    game.put("slot1.sav", "one");
    game.put("slot2.sav", "two");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    game.put("slot1.sav", "newer one");
    game.put("slot2.sav", "newer two");

    std::fs::write(game.dir.path().join("obstruct"), "").unwrap();
    assert!(!game.saves(&["backup", "fixture-game"]).status.success());
    clear_obstruction(&game);
    assert!(game.held("slot2.sav").contains(&"two".to_string()) || game.held("slot2.sav").contains(&"newer two".to_string()), "{:?}", game.held("slot2.sav"));

    let retry = game.saves(&["backup", "fixture-game"]);
    assert!(retry.status.success(), "{}", text(&retry.stderr));
    assert_eq!((game.held("slot1.sav"), game.held("slot2.sav")), (vec!["newer one".to_string()], vec!["newer two".to_string()]));
}

#[test]
fn a_backup_in_another_process_survives_the_repair_of_a_stale_mapping() {
    use std::io::Write;
    // Each backup sees saves of its own: a game still writing them.
    let Some(game) = SavedGame::new(5, |dir| {
        let (count, save) = (dir.join("runs"), dir.join("data/prefixes/fixture-game").join(FIXTURE_SAVES).join("slot1.sav"));
        format!("n=$(($(cat {0} 2>/dev/null || echo 0) + 1))\necho $n > {0}\nprintf save-%s $n > {1}", count.display(), save.display())
    }) else {
        return;
    };
    game.put("slot1.sav", "");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());

    let mapping = game.mapping();
    let phantom =
        "  - name: backup-20000101T000000Z\n    when: \"2000-01-01T00:00:00Z\"\n    os: linux\n    files: {}\n    registry:\n      hash: ~\n    children: []\n";
    let stale = std::fs::read_to_string(&mapping).unwrap().trim_end().to_string() + "\n" + phantom;
    let (first, mut reading) = game.stopped_at_the_mapping(&["backup", "fixture-game"], &stale);

    let mut second = game.spawn_backup();
    let window = std::time::Instant::now();
    while second.try_wait().unwrap().is_none() && window.elapsed().as_millis() < 500 {
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    assert!(second.try_wait().unwrap().is_none(), "the second backup ran beside the first's reading of the mapping");
    reading.write_all(stale.as_bytes()).unwrap();
    drop(reading);
    for process in [first.wait_with_output(), second.wait_with_output()] {
        let done = process.unwrap();
        assert!(done.status.success(), "{}", text(&done.stderr));
    }

    let runs: u32 = std::fs::read_to_string(game.dir.path().join("runs")).unwrap().trim().parse().unwrap();
    let held = game.held("slot1.sav");
    for run in 1..=runs {
        assert!(held.contains(&format!("save-{run}")), "backup {run} of {runs} is gone: {held:?}");
    }
    assert!(!std::fs::read_to_string(&mapping).unwrap().contains("backup-20000101T000000Z"), "the record with no folder is forgotten");
}

#[test]
fn a_restore_and_an_export_in_another_process_wait_out_a_running_backup() {
    // Only the first backup to get here stops: one that overtakes it runs through.
    let Some(game) = SavedGame::new(5, |dir| {
        format!("if mkdir {0} 2>/dev/null; then while [ -e {1} ]; do sleep 0.02; done; fi", dir.join("started").display(), dir.join("hold").display())
    }) else {
        return;
    };
    game.put("slot1.sav", "selected");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    let list: serde_json::Value = serde_json::from_slice(&game.saves(&["list", "fixture-game", "--json"]).stdout).unwrap();
    let selected = list["backups"][0]["id"].as_str().unwrap().to_string();
    game.put("slot1.sav", "progress");

    let (started, hold, zips) = (game.dir.path().join("started"), game.dir.path().join("hold"), game.dir.path().join("zips"));
    std::fs::remove_dir(&started).unwrap();
    std::fs::write(&hold, "").unwrap();
    let backup = game.spawn_backup();
    let waiting = std::time::Instant::now();
    while !started.exists() {
        assert!(waiting.elapsed().as_secs() < 10, "the backup never reached ludusavi");
        std::thread::sleep(std::time::Duration::from_millis(5));
    }
    let mut restore = game.spawn(&["restore", "fixture-game", &selected, "--yes"]);
    let mut export = game.spawn(&["export", "fixture-game", zips.to_str().unwrap()]);
    std::thread::sleep(std::time::Duration::from_millis(300));
    assert!(restore.try_wait().unwrap().is_none(), "the restore ran beside a backup");
    assert!(export.try_wait().unwrap().is_none(), "the export ran beside a backup");
    assert_eq!(game.read("slot1.sav"), "progress");

    std::fs::remove_file(&hold).unwrap();
    for process in [backup.wait_with_output(), restore.wait_with_output(), export.wait_with_output()] {
        let done = process.unwrap();
        assert!(done.status.success(), "{}", text(&done.stderr));
    }
    assert_eq!(game.read("slot1.sav"), "selected");
    let held = game.held("slot1.sav");
    assert!(held.contains(&"selected".to_string()) && held.contains(&"progress".to_string()), "{held:?}");
    assert!(!game.dir.path().join("data/saves/.staging").exists());
}

#[test]
fn a_backup_under_way_keeps_its_saves_from_a_prefix_move_and_a_cloud_download_and_waits_for_neither() {
    let Some(game) = SavedGame::new(5, |dir| {
        format!("if mkdir {0} 2>/dev/null; then while [ -e {1} ]; do sleep 0.02; done; fi", dir.join("started").display(), dir.join("hold").display())
    }) else {
        return;
    };
    let dir = game.dir.path();
    let (started, hold, synced, gate_dir) = (dir.join("started"), dir.join("hold"), dir.join("synced"), dir.join("gate"));
    let prefix = dir.join("wine/fixture");
    std::fs::create_dir_all(prefix.parent().unwrap()).unwrap();
    std::fs::rename(dir.join("data/prefixes/fixture-game"), &prefix).unwrap();
    let toml = dir.join("data/games/fixture-game/game.toml");
    let claimed = std::fs::read_to_string(&toml).unwrap().replace("kind = \"manual\"\nid = \"\"", "kind = \"cloud\"\nid = \"c1\"");
    std::fs::write(&toml, claimed.replace(&dir.join("data/prefixes/fixture-game").display().to_string(), &prefix.display().to_string())).unwrap();
    let config = dir.join("config/config.toml");
    std::fs::write(&config, std::fs::read_to_string(&config).unwrap() + "[sources]\nenabled = [\"cloud\"]\n").unwrap();
    let live = prefix.join(FIXTURE_SAVES).join("slot1.sav");
    std::fs::write(&live, "local").unwrap();
    // A download as GOG's: the saves backed up first, through Universe, then replaced.
    let download = format!(
        "\"$UNIVERSE_BIN\" saves backup \"$GAME_ID\" >/dev/null || exit 1; [ -d {gate} ] && {wait}; echo cloud > '{live}'; echo $3 >> {synced}",
        gate = gate_dir.display(),
        wait = gate(&gate_dir),
        live = live.display(),
        synced = synced.display()
    );
    let source = dir.join("sources/cloud");
    shim(&source, "run", &format!("case \"$1 $3\" in \"cloud-saves download\") {download} ;; esac\necho '{{\"event\":\"cloud\",\"state\":\"synced\"}}'\necho '{{\"event\":\"done\"}}'\n"));
    std::fs::write(source.join("source.toml"), "api = 2\nid = \"cloud\"\nname = \"Cloud\"\nexe = \"run\"\ncapabilities = [\"cloud-saves\"]\n").unwrap();
    let cli = |args: &[&str]| universe(&game.dir, args, &[("PATH", &game.path)]);

    std::fs::write(&hold, "").unwrap();
    let backup = game.spawn_backup();
    let waiting = std::time::Instant::now();
    while !started.exists() {
        assert!(waiting.elapsed().as_secs() < 10, "the backup never reached ludusavi");
        std::thread::sleep(std::time::Duration::from_millis(5));
    }
    for args in [&["data", "fixture-game", "move-prefix", "--yes"][..], &["saves", "cloud", "fixture-game", "--download", "--yes"]] {
        let refused = cli(args);
        assert!(!refused.status.success() && text(&refused.stderr).contains("busy:"), "{args:?}: {}", text(&refused.stderr));
    }
    assert!(live.is_file() && !synced.exists(), "neither moved nor replaced the saves being backed up");
    std::fs::remove_file(&hold).unwrap();
    let done = backup.wait_with_output().unwrap();
    assert!(done.status.success(), "{}", text(&done.stderr));
    let kept = || -> Vec<String> {
        let backups = files_under(&dir.join("data/saves/fixture-game"));
        backups.iter().filter(|f| f.file_name().is_some_and(|n| n == "slot1.sav")).map(|f| std::fs::read_to_string(f).unwrap()).collect()
    };
    assert_eq!(kept(), ["local"], "the backup holds the saves it began on");

    std::fs::create_dir_all(&gate_dir).unwrap();
    let mut syncing = command(&game.dir, &["saves", "cloud", "fixture-game", "--download", "--yes"], &[("PATH", &game.path)])
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    wait_for(&gate_dir.join("entered"), &mut syncing);
    let refused = cli(&["saves", "backup", "fixture-game"]);
    assert!(!refused.status.success() && text(&refused.stderr).contains("busy:"), "a backup beside a download: {}", text(&refused.stderr));
    let mut after_session = command(&game.dir, &["saves", "backup", "fixture-game", "--auto"], &[("PATH", &game.path)])
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    let started = std::time::Instant::now();
    while after_session.try_wait().unwrap().is_none() && !waits_on_a_lock(after_session.id()) {
        assert!(started.elapsed().as_secs() < 10, "the session's backup neither ended nor waited for the download");
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    std::fs::write(gate_dir.join("release"), "").unwrap();
    let synced_out = syncing.wait_with_output().unwrap();
    assert!(synced_out.status.success(), "the download's own backup shares its hold: {}", text(&synced_out.stderr));
    assert_eq!(std::fs::read_to_string(&live).unwrap(), "cloud\n");
    let after_out = after_session.wait_with_output().unwrap();
    assert!(after_out.status.success(), "a session's backup waits the download out: {}", text(&after_out.stderr));
    let mut both = kept();
    both.sort();
    assert_eq!(both, ["cloud\n", "local"], "what it replaced stays in a backup, and the session's backup took what came down");
    let moved = cli(&["data", "fixture-game", "move-prefix", "--yes"]);
    assert!(moved.status.success(), "{}", text(&moved.stderr));
}

#[test]
fn a_crash_between_staging_and_commit_costs_nothing_and_its_leftovers_go_with_the_retry() {
    let Some(game) = SavedGame::new(2, |_| String::new()) else { return };
    let (crash, staging) = (game.dir.path().join("crash"), game.dir.path().join("data/saves/.staging"));

    game.put("slot1.sav", "first");
    std::fs::write(&crash, "").unwrap();
    assert!(!game.saves(&["backup", "fixture-game"]).status.success());
    assert!(files_under(&staging).iter().any(|f| f.ends_with("slot1.sav")), "the crash came before ludusavi staged");
    assert!(game.held("slot1.sav").is_empty());
    // Left by another game's backup, the folder is the only name it goes by.
    std::fs::rename(staging.join("Fixture Game"), staging.join("Other Game")).unwrap();
    std::fs::remove_file(&crash).unwrap();
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    assert_eq!(game.held("slot1.sav"), ["first"]);
    assert!(!game.dir.path().join("data/saves/fixture-game/Other Game").exists(), "a stale folder joined this game's backups");

    game.put("slot1.sav", "progress");
    std::fs::write(&crash, "").unwrap();
    assert!(!game.saves(&["restore", "fixture-game", "--yes"]).status.success());
    assert!(files_under(&staging).iter().any(|f| f.ends_with("slot1.sav")), "the crash came before ludusavi staged");
    assert_eq!((game.read("slot1.sav").as_str(), game.held("slot1.sav")), ("progress", vec!["first".to_string()]));
    std::fs::remove_file(&crash).unwrap();

    // What a crash leaves between the rename into the backups and the mapping's write.
    let orphan = game.mapping().with_file_name("backup-20000101T000000Z");
    std::fs::create_dir_all(orphan.join("drive-0")).unwrap();
    assert_eq!(game.held("slot1.sav"), ["first"]);

    let retry = game.saves(&["restore", "fixture-game", "--yes"]);
    assert!(retry.status.success(), "{}", text(&retry.stderr));
    assert_eq!(game.read("slot1.sav"), "first");
    let mut held = game.held("slot1.sav");
    held.sort();
    assert_eq!(held, ["first", "progress"]);
    assert!(!staging.exists() && !orphan.exists());
}

/// `process`'s output once it ends, `None` when it outlives `limit` and is killed.
fn output_within(mut process: std::process::Child, limit: std::time::Duration) -> Option<std::process::Output> {
    let started = std::time::Instant::now();
    while process.try_wait().unwrap().is_none() {
        if started.elapsed() > limit {
            process.kill().unwrap();
            process.wait().unwrap();
            return None;
        }
        std::thread::sleep(std::time::Duration::from_millis(5));
    }
    Some(process.wait_with_output().unwrap())
}

/// Long enough for `process` to have ended on a loaded machine, were nothing holding it.
fn waits(process: &mut std::process::Child) -> bool {
    let started = std::time::Instant::now();
    while started.elapsed() < speed_limit(500, 3000) {
        if process.try_wait().unwrap().is_some() {
            return false;
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    true
}

fn only_zip(folder: &std::path::Path) -> zip::ZipArchive<std::fs::File> {
    let found: Vec<_> = std::fs::read_dir(folder).unwrap().flatten().map(|e| e.path()).collect();
    assert_eq!(found.len(), 1, "{found:?}");
    assert!(found[0].file_name().unwrap().to_string_lossy().starts_with("fixture-game-saves-"), "{found:?}");
    zip::ZipArchive::new(std::fs::File::open(&found[0]).unwrap()).unwrap()
}

fn read_zipped(zip: &mut zip::ZipArchive<std::fs::File>, name: &str) -> String {
    let mut bytes = String::new();
    std::io::Read::read_to_string(&mut zip.by_name(name).unwrap_or_else(|e| panic!("{name}: {e}")), &mut bytes).unwrap();
    bytes
}

#[test]
fn another_games_saves_answer_beside_a_long_export_within_its_budget() {
    use std::io::Write;
    let Some(game) = SavedGame::new(5, |_| String::new()) else { return };
    game.put("slot1.sav", "saved");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    game.add_other_game();
    let mapping = std::fs::read_to_string(game.mapping()).unwrap();
    let zips = game.dir.path().join("zips");
    let (export, mut fifo) = game.stopped_at_the_mapping(&["export", "fixture-game", zips.to_str().unwrap()], &mapping);

    // Its own game's restore and backup wait for it, and hold up no other game while they do. The restore goes first: the backup
    // finds the game's files taken by it and queues behind it.
    let restore = game.spawn(&["restore", "fixture-game", "--yes"]);
    std::thread::sleep(std::time::Duration::from_millis(100));
    let waiting = [restore, game.spawn_backup()];
    std::thread::sleep(std::time::Duration::from_millis(100));

    let limit = speed_limit(1500, 20000);
    let list = output_within(game.spawn(&["list", "other-game"]), limit);
    let backup = output_within(game.spawn(&["backup", "other-game"]), limit);
    fifo.write_all(mapping.as_bytes()).unwrap();
    drop(fifo);
    let done = export.wait_with_output().unwrap();
    for process in waiting {
        let ended = process.wait_with_output().unwrap();
        assert!(ended.status.success(), "{}", text(&ended.stderr));
    }

    for (what, ended) in [("list", list), ("backup", backup)] {
        let ended = ended.unwrap_or_else(|| panic!("another game's {what} waited for the export"));
        assert!(ended.status.success(), "{what}: {}", text(&ended.stderr));
    }
    assert!(done.status.success(), "{}", text(&done.stderr));
    only_zip(&zips);
}

#[test]
fn an_export_beside_a_pruning_backup_zips_every_backup_whole() {
    use std::io::Write;
    let Some(game) = SavedGame::new(1, |_| String::new()) else { return };
    game.put("slot1.sav", "kept");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    let exported = game.backup_folder();
    let id = exported.file_name().unwrap().to_string_lossy().into_owned();
    let mapping = std::fs::read_to_string(game.mapping()).unwrap();
    let zips = game.dir.path().join("zips");
    let (export, mut fifo) = game.stopped_at_the_mapping(&["export", "fixture-game", zips.to_str().unwrap()], &mapping);

    game.put("slot1.sav", "newer");
    let mut backup = game.spawn_backup();
    let waited = waits(&mut backup);
    let held = exported.exists();
    fifo.write_all(mapping.as_bytes()).unwrap();
    drop(fifo);
    for process in [export.wait_with_output(), backup.wait_with_output()] {
        let done = process.unwrap();
        assert!(done.status.success(), "{}", text(&done.stderr));
    }
    assert!(waited && held, "the backup pruned under the export");

    let mut zip = only_zip(&zips);
    assert!(read_zipped(&mut zip, "fixture-game/Fixture Game/mapping.yaml").contains(&id));
    assert_eq!(read_zipped(&mut zip, &format!("fixture-game/Fixture Game/{id}/drive-0/universe/prefix/{FIXTURE_SAVES}/slot1.sav")), "kept");
    assert_eq!(game.held("slot1.sav"), ["newer"]);

    let mapping = std::fs::read_to_string(game.mapping()).unwrap();
    let zips = game.dir.path().join("zips again");
    let (export, mut fifo) = game.stopped_at_the_mapping(&["export", "fixture-game", zips.to_str().unwrap()], &mapping);
    let mut restore = game.spawn(&["restore", "fixture-game", "--yes"]);
    let waited = waits(&mut restore);
    fifo.write_all(mapping.as_bytes()).unwrap();
    drop(fifo);
    for process in [export.wait_with_output(), restore.wait_with_output()] {
        let done = process.unwrap();
        assert!(done.status.success(), "{}", text(&done.stderr));
    }
    assert!(waited, "the restore ran beside the export");
}

#[test]
fn a_failed_export_leaves_no_zip_and_names_the_file_it_could_not_read() {
    use std::os::unix::fs::PermissionsExt;
    let Some(game) = SavedGame::new(5, |_| String::new()) else { return };
    game.put("slot1.sav", "saved");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    let stored = game.backup_folder().join("drive-0/universe/prefix").join(FIXTURE_SAVES).join("slot1.sav");
    let zips = game.dir.path().join("zips");

    std::fs::set_permissions(&stored, std::fs::Permissions::from_mode(0o000)).unwrap();
    let failed = game.saves(&["export", "fixture-game", zips.to_str().unwrap()]);
    std::fs::set_permissions(&stored, std::fs::Permissions::from_mode(0o644)).unwrap();
    assert!(!failed.status.success(), "{}", text(&failed.stderr));
    assert!(text(&failed.stderr).contains(stored.to_str().unwrap()), "{}", text(&failed.stderr));
    assert_eq!(files_under(&zips), Vec::<std::path::PathBuf>::new());

    let done = game.saves(&["export", "fixture-game", zips.to_str().unwrap()]);
    assert!(done.status.success(), "{}", text(&done.stderr));
    let id = game.backup_folder().file_name().unwrap().to_string_lossy().into_owned();
    assert_eq!(read_zipped(&mut only_zip(&zips), &format!("fixture-game/Fixture Game/{id}/drive-0/universe/prefix/{FIXTURE_SAVES}/slot1.sav")), "saved");
}

#[test]
fn a_mapping_that_cant_be_read_is_reported_and_costs_no_backup() {
    let Some(game) = SavedGame::new(1, |_| String::new()) else { return };
    game.put("slot1.sav", "kept");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    let mapping = game.mapping();
    let (good, folder) = (std::fs::read_to_string(&mapping).unwrap(), game.backup_folder());
    let stored = folder.join("drive-0/universe/prefix").join(FIXTURE_SAVES).join("slot1.sav");
    let named = mapping.to_str().unwrap();
    game.put("slot1.sav", "progress");

    for (broken, damage) in [("cut short", Some("name: Fixture Game\nbackups: [")), ("empty", Some("")), ("not a mapping", Some("words")), ("gone", None)] {
        match damage {
            Some(bytes) => std::fs::write(&mapping, bytes).unwrap(),
            None => std::fs::remove_file(&mapping).unwrap(),
        }
        let list = game.saves(&["list", "fixture-game", "--json"]);
        let data: serde_json::Value = serde_json::from_slice(&list.stdout).unwrap_or_else(|e| panic!("{broken}: {e}: {}", text(&list.stderr)));
        assert!(data["error"].as_str().unwrap().contains(named), "{broken}: {data}");
        assert_eq!(data["unreadable"], named, "{broken}: {data}");
        assert_eq!(data["files"].as_array().unwrap().len(), 1, "{broken}: the live saves are still found: {data}");

        for action in [
            &["saves", "backup", "fixture-game"][..],
            &["saves", "restore", "fixture-game", "--yes"][..],
            &["data", "fixture-game", "reset-prefix", "--yes"][..],
        ] {
            let refused = universe(&game.dir, action, &[("PATH", &game.path)]);
            assert!(!refused.status.success(), "{broken}: {action:?}: {}", text(&refused.stdout));
            assert!(text(&refused.stderr).contains(named), "{broken}: {action:?}: {}", text(&refused.stderr));
        }
        assert_eq!(std::fs::read_to_string(&stored).unwrap(), "kept", "{broken}");
        assert_eq!(game.read("slot1.sav"), "progress", "{broken}");

        let zips = game.dir.path().join("zips").join(broken);
        let exported = game.saves(&["export", "fixture-game", zips.to_str().unwrap()]);
        assert!(exported.status.success(), "{broken}: {}", text(&exported.stderr));
        let id = folder.file_name().unwrap().to_string_lossy();
        assert_eq!(
            read_zipped(&mut only_zip(&zips), &format!("fixture-game/Fixture Game/{id}/drive-0/universe/prefix/{FIXTURE_SAVES}/slot1.sav")),
            "kept",
            "{broken}"
        );
        std::fs::write(&mapping, &good).unwrap();
    }

    assert_eq!(game.saves(&["list", "fixture-game", "--json"]).status.code(), Some(0));
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    assert_eq!(game.held("slot1.sav"), ["progress"], "the file put back, backups go on");

    let title = mapping.parent().unwrap();
    std::fs::write(&mapping, "words").unwrap();
    std::fs::rename(title, game.dir.path().join("moved away")).unwrap();
    std::fs::create_dir_all(title).unwrap();
    let list = game.saves(&["list", "fixture-game", "--json"]);
    let data: serde_json::Value = serde_json::from_slice(&list.stdout).unwrap();
    assert_eq!((&data["error"], &data["unreadable"]), (&serde_json::json!(""), &serde_json::Value::Null), "an empty folder lost nothing");
    game.put("slot1.sav", "fresh start");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    assert_eq!(game.held("slot1.sav"), ["fresh start"], "the guide's way forward: the folder moved, the next backup starts a new list");
}

#[test]
fn a_backup_reaches_the_disk_before_the_one_it_prunes_goes() {
    let Some(game) = SavedGame::new(1, |_| String::new()) else { return };
    game.put("slot1.sav", "kept");
    assert!(game.saves(&["backup", "fixture-game"]).status.success());
    let old = game.backup_folder().file_name().unwrap().to_string_lossy().into_owned();
    game.put("slot1.sav", "newer");

    let log = game.dir.path().join("strace.log");
    let backup = command(&game.dir, &["saves", "backup", "fixture-game"], &[("PATH", &game.path)]);
    let mut traced = Command::new("strace");
    traced
        .args(["-f", "-y", "-qq", "-s", "512", "-e", "trace=fsync,fdatasync,rename,renameat,renameat2,unlinkat", "-o"])
        .arg(&log)
        .arg(backup.get_program())
        .args(backup.get_args());
    traced.envs(backup.get_envs().filter_map(|(k, v)| v.map(|v| (k, v))));
    let done = traced.output().expect("strace is not on PATH: the dev shell and the Nix check have it");
    assert!(done.status.success(), "{}", text(&done.stderr));
    assert_eq!(game.held("slot1.sav"), ["newer"]);

    let trace = std::fs::read_to_string(&log).unwrap();
    let calls: Vec<&str> = trace.lines().collect();
    let first = |what: &str, seen: &dyn Fn(&str) -> bool| calls.iter().position(|l| seen(l)).unwrap_or_else(|| panic!("no {what} in:\n{trace}"));
    let new = game.backup_folder().file_name().unwrap().to_string_lossy().into_owned();
    let unlink = first("unlink of the old backup", &|l| l.contains("unlinkat(") && l.contains(&format!("/{old}/")) && !l.contains(".staging"));
    let moved = first("rename into the store", &|l| l.contains("rename") && l.contains(".staging") && l.contains(&format!("/{new}\"")));
    // Its name while staged: within the second of the old backup, the store gives it another.
    let staged = calls[moved].split(".staging/Fixture Game/").nth(1).and_then(|l| l.split('"').next()).unwrap();
    let file = first("fsync of the new file", &|l| l.contains("fsync(") && l.contains(&format!("/{staged}/")) && l.contains("slot1.sav>"));
    let folder = first("fsync of the new folder", &|l| l.contains("fsync(") && l.contains(&format!("/{staged}>")));
    let written = first("fsync of the mapping", &|l| l.contains("fsync(") && l.contains("/mapping.tmp>"));
    let committed = first("rename of the mapping", &|l| l.contains("rename") && l.contains("mapping.tmp"));
    let store = |after: usize| calls[after..].iter().position(|l| l.contains("fsync(") && l.contains("/Fixture Game>")).map(|at| at + after);
    let (entry, record) = (store(moved).expect("no fsync of the store after the rename"), store(committed).expect("no fsync of the store after the mapping"));
    assert!(file < moved && folder < moved, "{trace}");
    assert!(moved < entry && entry < committed, "{trace}");
    assert!(written < committed && committed < record && record < unlink, "{trace}");
}

fn files_under(dir: &std::path::Path) -> Vec<std::path::PathBuf> {
    std::fs::read_dir(dir).into_iter().flatten().flatten().flat_map(|e| if e.path().is_dir() { files_under(&e.path()) } else { vec![e.path()] }).collect()
}

/// The strict limit at conftest.py's default 2 s test budget, the loose one where it was raised or turned off (a loaded run, the flake).
fn speed_limit(strict_ms: u64, loose_ms: u64) -> std::time::Duration {
    let strict = std::env::var("UNIVERSE_TEST_BUDGET_S").map_or(true, |b| b.parse::<f64>() == Ok(2.0));
    std::time::Duration::from_millis(if strict { strict_ms } else { loose_ms })
}

/// The command's output with the CPU time (user and system) the process itself used: a runner that stalls it, on a cold disk or a busy neighbour, does not charge it.
fn ran_for_cpu(mut cmd: Command) -> (std::process::Output, std::time::Duration) {
    use std::io::Read;
    use std::process::Stdio;
    let mut child = cmd.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().unwrap();
    let mut err = child.stderr.take().unwrap();
    let errors = std::thread::spawn(move || {
        let mut buf = Vec::new();
        err.read_to_end(&mut buf).unwrap();
        buf
    });
    let mut stdout = Vec::new();
    child.stdout.take().unwrap().read_to_end(&mut stdout).unwrap();
    let pid = child.id() as libc::pid_t;
    let (mut status, mut usage) = (0, unsafe { std::mem::zeroed::<libc::rusage>() });
    assert_eq!(unsafe { libc::wait4(pid, &mut status, 0, &mut usage) }, pid);
    let micros = |t: libc::timeval| t.tv_sec as u64 * 1_000_000 + t.tv_usec as u64;
    let cpu = std::time::Duration::from_micros(micros(usage.ru_utime) + micros(usage.ru_stime));
    let _already_reaped = child.wait();
    use std::os::unix::process::ExitStatusExt;
    (std::process::Output { status: std::process::ExitStatus::from_raw(status), stdout, stderr: errors.join().unwrap() }, cpu)
}

#[test]
fn ls_lists_a_thousand_games_within_its_budget() {
    let dir = no_desktop();
    for i in 0..1000 {
        let game = dir.path().join(format!("data/games/game-{i:04}"));
        std::fs::create_dir_all(&game).unwrap();
        std::fs::write(game.join("game.toml"), format!("schema = 1\nid = \"game-{i:04}\"\ntitle = \"Game {i}\"\n")).unwrap();
    }
    let started = std::time::Instant::now();
    let (out, cpu) = ran_for_cpu(command(&dir, &["ls", "--json"], &[NO_BUS]));
    let wall = started.elapsed();
    let games: Vec<serde_json::Value> = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)));
    assert_eq!(games.len(), 1000);
    assert!(cpu < speed_limit(1500, 6000), "listed in {cpu:?} of CPU, {wall:?} on the clock");
}

#[path = "../src/testpe.rs"]
mod testpe;

#[test]
fn info_reads_the_installed_version_from_the_program_until_set_pins_one() {
    let dir = no_desktop();
    let exe = dir.path().join("games/Sekiro/sekiro.exe");
    std::fs::create_dir_all(exe.parent().unwrap()).unwrap();
    testpe::Exe { strings: &[("ProductVersion", "1.6.0.0")], ..Default::default() }.write(&exe);
    let game = dir.path().join("data/games/sekiro");
    std::fs::create_dir_all(&game).unwrap();
    let toml = format!("schema = 1\nid = \"sekiro\"\ntitle = \"Sekiro\"\n[launch]\nrunner = \"proton\"\nexe = \"{}\"\n", exe.display());
    std::fs::write(game.join("game.toml"), toml).unwrap();
    let version = || {
        let out = universe(&dir, &["--json", "info", "sekiro"], &[NO_BUS]);
        serde_json::from_slice::<serde_json::Value>(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)))["version"].clone()
    };
    let v = version();
    assert_eq!(
        (v["installed"].as_str(), v["from"].as_str(), v["channel"].as_str(), v["final"].as_bool()),
        (Some("1.6.0.0"), Some("exe"), Some("pc"), Some(false))
    );
    let set = universe(&dir, &["set", "sekiro", "version.pin=1.06", "version.seen=5794815", "version.final=true"], &[NO_BUS]);
    assert!(set.status.success(), "{}", text(&set.stderr));
    let v = version();
    assert_eq!(
        (v["installed"].as_str(), v["from"].as_str(), v["seen"].as_str(), v["final"].as_bool()),
        (Some("1.06"), Some("pin"), Some("5794815"), Some(true)),
        "a pin wins, a build stays text"
    );
    assert!(!universe(&dir, &["set", "sekiro", "version.switch_title_id=0100"], &[NO_BUS]).status.success());
}

#[test]
fn restore_brings_a_removed_game_back_with_its_recordings_and_overwrites_none() {
    let dir = no_desktop();
    let rec = dir.path().join("recordings");
    std::fs::write(
        dir.path().join("config/config.toml"),
        format!("schema = 1\n[desktop]\nprofile = \"none\"\n[paths]\nrecordings_root = \"{}\"\n", rec.display()),
    )
    .unwrap();
    let game = dir.path().join("data/games/dishonored");
    std::fs::create_dir_all(&game).unwrap();
    std::fs::write(
        game.join("game.toml"),
        "schema = 1\nid = \"dishonored\"\ntitle = \"Dishonored\"\n[source]\nkind = \"lutris\"\n[lutris]\nslug = \"dishonored\"\n",
    )
    .unwrap();
    let (live, archived) = (rec.join("dishonored"), rec.join(".archive/dishonored"));
    std::fs::create_dir_all(live.join("clips")).unwrap();
    for (name, text) in [("a.mkv", "archived"), ("b.mkv", "b"), ("clips/c.mkv", "c")] {
        std::fs::write(live.join(name), text).unwrap();
    }
    let listed = |dir: &tempfile::TempDir| -> Vec<serde_json::Value> { serde_json::from_slice(&universe(dir, &["ls", "--json"], &[NO_BUS]).stdout).unwrap() };
    assert_eq!(listed(&dir)[0]["source"]["kind"], "manual", "a Lutris import from before reads as added by hand");

    let removed = |dir: &tempfile::TempDir| -> Vec<serde_json::Value> {
        serde_json::from_slice(&universe(dir, &["ls", "--removed", "--json"], &[NO_BUS]).stdout).unwrap()
    };
    assert!(removed(&dir).is_empty());
    assert!(universe(&dir, &["rm", "-y", "dishonored"], &[NO_BUS]).status.success());
    assert!(archived.join("b.mkv").is_file() && !live.exists(), "rm archives the recordings");
    assert_eq!(removed(&dir).iter().map(|g| g["id"].clone()).collect::<Vec<_>>(), ["dishonored"], "ls --removed lists what restore brings back");
    assert!(listed(&dir).is_empty());
    std::fs::create_dir_all(&live).unwrap();
    std::fs::write(live.join("a.mkv"), "recorded since").unwrap();
    let out = universe(&dir, &["restore", "dishonored"], &[NO_BUS]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(std::fs::read_to_string(live.join("a.mkv")).unwrap(), "recorded since", "never over a file already there");
    assert_eq!(std::fs::read_to_string(archived.join("a.mkv")).unwrap(), "archived", "which stays archived");
    assert!(text(&out.stderr).contains(&*archived.join("a.mkv").to_string_lossy()), "and is named");
    assert!(live.join("b.mkv").is_file() && live.join("clips/c.mkv").is_file(), "the rest back in place");
    assert!(!archived.join("b.mkv").exists() && !archived.join("clips").exists());
    let games = listed(&dir);
    assert_eq!((games.len(), games[0]["hidden"].as_bool(), games[0]["removed"].as_bool()), (1, Some(false), Some(false)), "in the library again");
    assert!(removed(&dir).is_empty());
    assert!(!universe(&dir, &["restore", "dishonored"], &[NO_BUS]).status.success(), "a game in the library has nothing to restore");

    assert!(universe(&dir, &["rm", "-y", "dishonored"], &[NO_BUS]).status.success());
    assert!(archived.join("b.mkv").is_file() && archived.join("clips/c.mkv").is_file(), "a second rm archives next to what stayed archived");
    assert_eq!(std::fs::read_to_string(live.join("a.mkv")).unwrap(), "recorded since", "and never over it");
}

#[test]
fn a_store_game_whose_folder_vanished_installs_again_elsewhere_and_launches_from_there() {
    use std::os::unix::fs::PermissionsExt;
    let dir = no_desktop();
    let (gone, moved) = (dir.path().join("unmounted/Quest"), dir.path().join("games/Quest"));
    std::fs::write(dir.path().join("config/config.toml"), "schema = 1\n[desktop]\nprofile = \"none\"\n[sources]\nenabled = [\"shim\"]\n").unwrap();
    let source = dir.path().join("sources/shim");
    std::fs::create_dir_all(&source).unwrap();
    std::fs::write(source.join("source.toml"), "api = 2\nid = \"shim\"\nname = \"Shim\"\nexe = \"run\"\n").unwrap();
    let event = format!(r#"{{"event":"game","id":"7","title":"Quest","owned":true,"installed":true,"dir":"{}","exe":"bin/quest.sh"}}"#, moved.display());
    let run = format!(
        "#!/bin/sh\ncase \"$1\" in\n  status) echo '{{\"event\":\"logged_in\",\"user\":\"shim\"}}' ;;\n  install) mkdir -p '{0}/bin' && touch '{0}/bin/quest.sh' && echo '{event}' ;;\nesac\necho '{{\"event\":\"done\"}}'\n",
        moved.display()
    );
    std::fs::write(source.join("run"), run).unwrap();
    std::fs::set_permissions(source.join("run"), std::fs::Permissions::from_mode(0o755)).unwrap();
    let game = dir.path().join("data/games/quest");
    std::fs::create_dir_all(&game).unwrap();
    std::fs::write(
        game.join("game.toml"),
        format!(
            "schema = 1\nid = \"quest\"\ntitle = \"Quest\"\n[source]\nkind = \"shim\"\nid = \"7\"\ndir = \"{0}\"\n[launch]\nrunner = \"linux\"\nexe = \"{0}/bin/quest.sh\"\n",
            gone.display()
        ),
    )
    .unwrap();
    let quest = || -> serde_json::Value {
        let out = universe(&dir, &["ls", "--json"], &[NO_BUS]);
        let games: Vec<serde_json::Value> = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)));
        games.into_iter().find(|g| g["id"] == "quest").expect("quest stays in the library")
    };
    assert_eq!(quest()["installed"], false, "its folder is gone");
    let out = universe(&dir, &["install", "7", "--source", "shim"], &[NO_BUS]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let quest = quest();
    assert_eq!(quest["installed"], true, "{quest}");
    assert_eq!(quest["launch"]["exe"], moved.join("bin/quest.sh").to_string_lossy().as_ref(), "it launches from where it was installed");
}

#[test]
fn a_paused_gog_download_is_refused_while_it_runs_then_goes_to_the_trash_and_off_the_listing() {
    if races_processes("a download is stopped by a signal mid-way") {
        return;
    }
    use std::os::unix::process::CommandExt;
    let dir = no_desktop();
    let repo = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..").canonicalize().unwrap();
    let games = dir.path().join("games");
    std::fs::write(
        dir.path().join("config/config.toml"),
        format!("schema = 1\n[desktop]\nprofile = \"none\"\n[sources]\nenabled = [\"gog\"]\n[sources.gog]\ngames_dir = \"{}\"\n", games.display()),
    )
    .unwrap();
    std::fs::create_dir_all(dir.path().join("data/sources/gog")).unwrap();
    std::fs::write(dir.path().join("data/sources/gog/library.json"), r#"[{"id": "1434554947", "title": "Mini Metro", "owned": true, "installed": false}]"#)
        .unwrap();
    let path = format!("{}:{}", repo.join("sources/gog/tests/shims").display(), std::env::var("PATH").unwrap());
    let sources = repo.join("sources");
    let log = dir.path().join("gogdl.log");
    let env =
        [NO_BUS, ("PATH", path.as_str()), ("UNIVERSE_SOURCES_PATH", sources.to_str().unwrap()), ("SHIM_MODE", "partial"), ("SHIM_LOG", log.to_str().unwrap())];
    let folder = games.join("Mini Metro");
    let mut install = command(&dir, &["install", "1434554947", "--source", "gog"], &env).process_group(0).spawn().unwrap();
    let started = std::time::Instant::now();
    while !folder.join(".gogdl-resume").exists() {
        assert!(started.elapsed() < std::time::Duration::from_secs(10), "gogdl began no download");
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    let out = universe(&dir, &["uninstall", "1434554947", "--source", "gog", "--yes", "--json"], &env);
    let refused: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)));
    assert_eq!((out.status.code(), &refused["error"]), (Some(1), &serde_json::json!("busy")), "refused while it runs: {}", text(&out.stderr));
    assert!(folder.join("part.bin").is_file(), "the running download keeps its files");
    rustix::process::kill_process_group(rustix::process::Pid::from_raw(install.id() as i32).unwrap(), rustix::process::Signal::TERM).unwrap();
    install.wait().unwrap();
    let partial = || -> serde_json::Value {
        let out = universe(&dir, &["library", "gog", "--json"], &env);
        let rows: Vec<serde_json::Value> = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)));
        rows.into_iter().find(|r| r["id"] == "1434554947").expect("the game stays listed")["partial_dir"].clone()
    };
    assert_eq!(partial(), folder.to_string_lossy().as_ref(), "stopped: a Paused row");

    let out = universe(&dir, &["uninstall", "1434554947", "--source", "gog", "--yes"], &env);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(!folder.exists() && dir.path().join(".local/share/Trash/files/Mini Metro/part.bin").is_file(), "to the trash");
    assert_eq!(partial(), serde_json::Value::Null, "no Paused row on the next scan");
    let partials = std::fs::read_to_string(dir.path().join("data/sources/gog/partials.json")).unwrap();
    assert!(!partials.contains("1434554947"), "the store's record is cleared: {partials}");
}

#[test]
fn update_lists_a_game_updated_by_hand_until_it_is_marked_current() {
    let dir = no_desktop();
    let exe = dir.path().join("games/GTA V/GTA5_Enhanced.exe");
    std::fs::create_dir_all(exe.parent().unwrap()).unwrap();
    testpe::Exe { strings: &[("ProductVersion", "1.0.1158.13")], ..Default::default() }.write(&exe);
    let game = dir.path().join("data/games/gta");
    std::fs::create_dir_all(&game).unwrap();
    let toml = format!(
        "schema = 1\nid = \"gta\"\ntitle = \"GTA V\"\n[launch]\nrunner = \"proton\"\nexe = \"{}\"\n[metadata]\nsteam_appid = 3240220\n[version]\nseen = \"24129078\"\n",
        exe.display()
    );
    std::fs::write(game.join("game.toml"), &toml).unwrap();
    let hidden = dir.path().join("data/games/hidden");
    std::fs::create_dir_all(&hidden).unwrap();
    std::fs::write(hidden.join("game.toml"), toml.replace("\"gta\"", "\"hidden\"").replace("\"GTA V\"", "\"Put Away\"\nhidden = true")).unwrap();
    // Steam's answer kept an hour ago: the check asks nothing.
    let at = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs() - 3600;
    let kept = format!(r#"{{"steam": {{"3240220": {{"build": "24129523", "date": "2026-09-11", "at": {at}}}}}}}"#);
    std::fs::create_dir_all(dir.path().join("cache")).unwrap();
    std::fs::write(dir.path().join("cache/upstream.json"), kept).unwrap();
    let rows = |args: &[&str]| {
        let out = universe(&dir, &[&["--json", "update"], args].concat(), &[NO_BUS]);
        let rows: Vec<serde_json::Value> = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)));
        rows.iter()
            .map(|r| [&r["id"], &r["status"], &r["how"], &r["latest"], &r["seen"]].map(|v| v.as_str().unwrap_or_default().to_string()))
            .collect::<Vec<_>>()
    };
    assert_eq!(rows(&[]), [["gta", "update", "manual", "24129523", "24129078"]], "a hidden game's update is not pending");
    let one = universe(&dir, &["update", "gta"], &[NO_BUS]);
    assert!(!one.status.success() && text(&one.stderr).contains("universe update gta --mark-current"), "{}", text(&one.stderr));
    assert!(!universe(&dir, &["update", "gta", "--mark-current", "v2"], &[NO_BUS]).status.success(), "a build is a number");
    let marked = universe(&dir, &["update", "gta", "--mark-current", "24129523"], &[NO_BUS]);
    assert!(marked.status.success(), "{}", text(&marked.stderr));
    assert!(rows(&[]).is_empty());
    assert_eq!(rows(&["--all"]), [["gta", "current", "manual", "24129523", "24129523"], ["hidden", "update", "manual", "24129523", "24129078"]]);
}

#[test]
fn cinnamon_records_no_window_alone_and_says_so_before_any_wait() {
    let dir = tempfile::tempdir().unwrap();
    let recorded = ["session-window", "--wait", "60", "--restore", "token", "--json"];
    for (profile, refused) in [("cinnamon", true), ("kde", false)] {
        std::fs::create_dir_all(dir.path().join("config")).unwrap();
        let config = doctor_config(&dir, "[modules]\nenabled = [\"capture\"]").replace("profile = \"none\"", &format!("profile = \"{profile}\""));
        std::fs::write(dir.path().join("config/config.toml"), config).unwrap();
        let out = universe(&dir, &recorded, &[]);
        let said = String::from_utf8_lossy(&out.stderr);
        assert!(!out.status.success(), "{said}");
        assert_eq!(said.contains("Cinnamon"), refused, "{profile}: {said}");
        let listed = doctor_checks(&dir).1.iter().any(|c| c["check"] == "window-recording");
        assert_eq!(listed, refused, "{profile}");
        let wayland = universe(&dir, &["doctor", "--json"], &[("XDG_SESSION_TYPE", "wayland"), ("WAYLAND_DISPLAY", "wayland-0")]);
        let checks: Vec<serde_json::Value> = serde_json::from_slice(&wayland.stdout).unwrap();
        let faulted = checks.iter().any(|c| c["check"] == "cursor" && c["ok"] == false);
        assert!(!faulted, "a setting on by default is no fault of the player's: {checks:?}");
    }
}

#[test]
fn session_window_without_a_session_fails_at_once_even_told_to_wait() {
    let dir = no_desktop();
    for args in [&["session-window", "--json"][..], &["session-window", "--wait", "60", "--json"]] {
        let started = std::time::Instant::now();
        let out = universe(&dir, args, &[NO_BUS]);
        assert!(started.elapsed() < std::time::Duration::from_secs(20), "{args:?} waited for a session that is not there");
        let failed: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap();
        assert_eq!((out.status.code(), &failed["error"]), (Some(1), &serde_json::json!("not_found")), "{args:?}: not the `null` of no window");
        assert!(text(&out.stderr).contains("not found:"), "{args:?}: {}", text(&out.stderr));
    }
}

#[test]
fn screen_mode_answers_zeros_for_a_connector_that_is_not_there() {
    let dir = no_desktop();
    let mode = |args: &[&str]| -> serde_json::Value {
        let out = universe(&dir, args, &[NO_BUS]);
        assert!(out.status.success(), "{args:?}: {}", text(&out.stderr));
        serde_json::from_slice(&out.stdout).unwrap()
    };
    assert_eq!(mode(&["screen-mode", "NOPE-9", "--json"]), serde_json::json!({"screen": "NOPE-9", "width": 0, "height": 0, "refresh": 0, "vrr": false}));
    let picked = mode(&["screen-mode", "--json"]);
    let mut keys: Vec<&str> = picked.as_object().unwrap().keys().map(String::as_str).collect();
    keys.sort_unstable();
    assert_eq!(keys, ["height", "refresh", "screen", "vrr", "width"]);
    assert!(picked["refresh"].is_u64(), "{picked}");
}

#[test]
fn generate_markdown_writes_a_page_per_visible_command_and_the_global_options_once() {
    let dir = tempfile::tempdir().unwrap();
    let pages = dir.path().join("pages");
    let out = universe(&dir, &["__generate", "--markdown", pages.to_str().unwrap()], &[]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let names: Vec<String> = std::fs::read_dir(&pages).unwrap().map(|e| e.unwrap().file_name().to_string_lossy().into_owned()).collect();
    for page in ["universe.md", "ls.md", "launch-keys.md", "media.md", "controller.md"] {
        assert!(names.iter().any(|n| n == page), "no {page}: {names:?}");
    }
    for hidden in ["__generate.md", "__complete.md", "osd.md", "session-end.md", "splash.md", "overlay.md"] {
        assert!(!names.iter().any(|n| n == hidden), "{hidden} is hidden: {names:?}");
    }
    // docs/reference.md is where the site and the README send a reader for the commands.
    let reference = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../docs/reference.md")).unwrap();
    for command in names.iter().filter_map(|n| n.strip_suffix(".md")).filter(|c| *c != "universe") {
        assert!(reference.contains(&format!("\n| `{command}` |")), "docs/reference.md lists no {command}");
    }
    let read = |name: &str| std::fs::read_to_string(pages.join(name)).unwrap();
    assert!(read("media.md").contains("\n## universe media refresh\n"), "{}", read("media.md"));
    assert!(read("universe.md").contains("`--json`") && !read("ls.md").contains("--json"), "{}", read("ls.md"));
}

#[test]
fn osd_takes_a_dash_led_label_past_the_dashes_and_refuses_a_bad_argument_as_usage() {
    let dir = no_desktop();
    // clap exits 2 on a usage error; a call it parsed and the desktop cannot show exits 1.
    for (args, code) in [
        (&["osd", "--", "video-display-symbolic", "-1 frame"][..], 1),
        (&["osd", "audio-volume-high-symbolic", "Volume", "--level", "0.5"], 1),
        (&["osd", "audio-volume-high-symbolic", "Volume", "--level", "loud"], 2),
        (&["osd", "video-display-symbolic"], 2),
    ] {
        let out = universe(&dir, args, &[NO_BUS]);
        let err = text(&out.stderr);
        assert_eq!(out.status.code(), Some(code), "{args:?}: {err}");
        assert!(code == 2 || err.contains("desktop.profile"), "{args:?}: {err}");
    }
}

#[test]
fn an_extension_install_asks_first_then_lists_and_goes() {
    let dir = no_desktop();
    let ext = dir.path().join("work/hello");
    std::fs::create_dir_all(&ext).unwrap();
    std::fs::write(ext.join("module.toml"), "api = 2\nid = \"hello\"\nname = \"Hello\"\nversion = \"1.0.0\"\n[requires]\nbins = [\"helper\\u001b[2K\"]\n")
        .unwrap();
    let index = dir.path().join("index.json");
    std::fs::write(&index, r#"{"schema": 1, "extensions": []}"#).unwrap();
    let env = [("UNIVERSE_EXTENSIONS_INDEX", index.to_str().unwrap()), NO_BUS];
    let asked = universe(&dir, &["extension", "install", ext.to_str().unwrap()], &env);
    assert!(!asked.status.success() && text(&asked.stderr).contains("runs with your rights"), "no terminal, no --yes: {}", text(&asked.stderr));
    let out = universe(&dir, &["extension", "install", ext.to_str().unwrap(), "--yes", "--json"], &env);
    assert!(out.status.success(), "{}", text(&out.stderr));
    let listed: serde_json::Value = serde_json::from_slice(&universe(&dir, &["extension", "ls", "--json"], &env).stdout).unwrap();
    let rows = listed["extensions"].as_array().unwrap();
    assert_eq!((rows.len(), &rows[0]["id"], &rows[0]["origin"]), (1, &serde_json::json!("hello"), &serde_json::json!("unlisted")));
    let modules = |dir| -> Vec<serde_json::Value> { serde_json::from_slice(&universe(dir, &["module", "ls", "--json"], &env).stdout).unwrap() };
    assert!(modules(&dir).iter().any(|m| m["id"] == "hello"), "an installed module is a module");
    universe(&dir, &["module", "enable", "hello"], &env);
    let doctor = text(&universe(&dir, &["doctor"], &env).stdout);
    assert!(doctor.contains("helper[2K") && !doctor.contains("helper\u{1b}[2K"), "{doctor}");
    assert!(universe(&dir, &["extension", "remove", "hello"], &env).status.success());
    assert!(!modules(&dir).iter().any(|m| m["id"] == "hello"));
}

#[test]
fn extension_ls_lists_a_theme_loaded_in_place_from_the_config_folder_as_local() {
    let dir = no_desktop();
    let own = dir.path().join("config/themes/dusk");
    std::fs::create_dir_all(&own).unwrap();
    std::fs::write(own.join("theme.toml"), "api = 2\nid = \"dusk\"\nname = \"Dusk\"\nversion = \"1.0.0\"\n").unwrap();
    std::fs::write(own.join("theme.qml"), "import QtQuick\nItem {}\n").unwrap();
    let index = dir.path().join("index.json");
    std::fs::write(&index, r#"{"schema": 1, "extensions": []}"#).unwrap();
    let env = [("UNIVERSE_EXTENSIONS_INDEX", index.to_str().unwrap()), NO_BUS];
    let listed: serde_json::Value = serde_json::from_slice(&universe(&dir, &["extension", "ls", "--json"], &env).stdout).unwrap();
    let rows = listed["extensions"].as_array().unwrap();
    assert_eq!((rows.len(), &rows[0]["id"], &rows[0]["kind"], &rows[0]["origin"]), (1, &"dusk".into(), &"theme".into(), &"local".into()));
    assert!(text(&universe(&dir, &["extension", "ls"], &env).stdout).contains("dusk"));
}

/// Serves `files` by path on the loopback, what is not there as a 404.
struct Site {
    base: String,
    files: std::sync::Arc<std::sync::Mutex<std::collections::HashMap<String, Vec<u8>>>>,
}

impl Site {
    fn new() -> Site {
        use std::io::{BufRead, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        let files = std::sync::Arc::new(std::sync::Mutex::new(std::collections::HashMap::<String, Vec<u8>>::new()));
        let served = files.clone();
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let mut lines = std::io::BufReader::new(&stream).lines().map_while(Result::ok).take_while(|l| !l.is_empty());
                let path = lines.next().and_then(|l| l.split(' ').nth(1).map(String::from)).unwrap_or_default();
                lines.for_each(drop);
                let body = served.lock().unwrap().get(path.trim_start_matches('/')).cloned();
                let (status, body) = body.map_or(("404 Not Found", Vec::new()), |b| ("200 OK", b));
                let mut out = &stream;
                let _ = write!(out, "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
                let _ = out.write_all(&body);
            }
        });
        Site { base, files }
    }

    fn put(&self, path: &str, bytes: impl Into<Vec<u8>>) -> String {
        self.files.lock().unwrap().insert(path.into(), bytes.into());
        format!("{}/{path}", self.base)
    }

    fn index(&self, extensions: &[serde_json::Value], removed: serde_json::Value) {
        self.put("index.json", serde_json::json!({"schema": 1, "extensions": extensions, "removed": removed}).to_string());
    }
}

/// What the registry makes of a packed entry: the entry's fields, the manifest's version and api.
fn indexed(entry: &str, version: &str) -> serde_json::Value {
    let mut row = serde_json::to_value(toml::from_str::<toml::Value>(entry).unwrap()).unwrap();
    row["version"] = version.into();
    row["api"] = 2.into();
    row
}

#[test]
fn a_packed_extension_is_served_listed_installed_updated_withdrawn_and_seen_offline() {
    let dir = no_desktop();
    let site = Site::new();
    let index = format!("{}/index.json", site.base);
    let env = [("UNIVERSE_EXTENSIONS_INDEX", index.as_str()), NO_BUS];
    let run = |args: &[&str]| universe(&dir, args, &env);
    let json = |args: &[&str]| -> serde_json::Value {
        let out = run(args);
        serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{args:?}: {e}: {} {}", text(&out.stdout), text(&out.stderr)))
    };
    let examples = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../examples");
    let out = dir.path().join("packed");
    // Packs a folder as its author would, and serves what came out.
    let pack = |folder: &std::path::Path, name: &str| -> serde_json::Value {
        let url = format!("{}/{name}", site.base);
        // From inside its folder too, as `pack .` is typed.
        let mut cmd = command(&dir, &["extension", "pack", ".", "--url", &url, "--json"], &env);
        let packed: serde_json::Value = serde_json::from_slice(&cmd.current_dir(folder).output().unwrap().stdout).unwrap();
        assert!(!std::path::Path::new(packed["file"].as_str().unwrap()).starts_with(folder), "{packed}");
        site.put(name, std::fs::read(packed["file"].as_str().unwrap()).unwrap());
        if let Some(shot) = packed["screenshot"].as_str().filter(|s| !s.is_empty()) {
            let shot = std::path::Path::new(shot);
            site.put(&shot.file_name().unwrap().to_string_lossy(), std::fs::read(shot).unwrap());
        }
        packed
    };
    let listed = |rows: &serde_json::Value, id: &str| rows["extensions"].as_array().unwrap().iter().find(|r| r["id"] == id).cloned();

    // A starter as copied is refused; its address and its picture replaced, it packs.
    let own = |kind: &str| {
        let to = dir.path().join("mine").join(kind);
        assert!(std::process::Command::new("cp").arg("-r").arg(examples.join(kind)).arg(&to).status().unwrap().success());
        let left = |to: &std::path::Path| text(&run(&["extension", "pack", to.to_str().unwrap(), "--out", out.to_str().unwrap()]).stderr);
        assert!(left(&to).contains("YOU/REPO"), "{kind}: {}", left(&to));
        let manifest = to.join(format!("{kind}.toml"));
        std::fs::write(&manifest, std::fs::read_to_string(&manifest).unwrap().replace("YOU/REPO", "ada/addon")).unwrap();
        if kind == "theme" {
            assert!(left(&to).contains("starter's picture"), "{}", left(&to));
            std::fs::copy(concat!(env!("CARGO_MANIFEST_DIR"), "/assets/steam/icon.png"), to.join("screenshot.png")).unwrap();
        }
        to
    };
    std::fs::create_dir_all(dir.path().join("mine")).unwrap();
    let packed: Vec<serde_json::Value> =
        [("module", "log.tar.gz"), ("source", "store.tar.gz"), ("theme", "theme.tar.gz")].iter().map(|(kind, name)| pack(&own(kind), name)).collect();
    let entries: Vec<serde_json::Value> = packed.iter().map(|p| indexed(p["entry"].as_str().unwrap(), "1.0.0")).collect();
    site.index(&entries, serde_json::json!([]));
    assert!(packed.iter().all(|p| p["submit_url"].as_str().unwrap().contains("/new/main?filename=extensions%2F")), "{packed:?}");

    let ls = json(&["extension", "ls", "--json"]);
    assert_eq!((ls["extensions"].as_array().unwrap().len(), &ls["index"]["error"]), (3, &"".into()));
    let theme = listed(&ls, "sample").unwrap();
    assert_eq!((&theme["author"], &theme["license"], &theme["installed"]), (&"Ilyas Turki".into(), &"MIT".into(), &false.into()));
    assert!(theme["screenshot"].as_str().unwrap().ends_with(".png"), "{theme}");

    let asked = run(&["extension", "install", "session-log"]);
    assert!(
        !asked.status.success() && text(&asked.stderr).contains("\nIt runs with your rights: your files and your accounts.\nBy Ilyas Turki\n"),
        "{}",
        text(&asked.stderr)
    );
    assert!(text(&asked.stderr).contains("https://github.com/ada/addon\n"), "where to read what it runs: {}", text(&asked.stderr));
    for id in ["session-log", "sample-store", "sample"] {
        let installed = run(&["extension", "install", id, "--yes"]);
        assert!(installed.status.success() && text(&installed.stderr).contains("runs with your rights"), "{id}: {}", text(&installed.stderr));
    }
    assert!(run(&["module", "enable", "session-log"]).status.success());
    assert!(run(&["source", "enable", "sample-store"]).status.success());
    let library = json(&["library", "sample-store", "--refresh", "--json"]);
    assert!(library.as_array().unwrap().iter().any(|g| g["id"] == "hello"), "the packed store lists its games: {library}");

    // A newer version of the module: listed as waiting, then taken.
    let newer = dir.path().join("work/session-log");
    std::fs::create_dir_all(newer.join("bin")).unwrap();
    for file in ["module.toml", "bin/end"] {
        std::fs::copy(dir.path().join("mine/module").join(file), newer.join(file)).unwrap();
    }
    let manifest = std::fs::read_to_string(newer.join("module.toml")).unwrap().replace("1.0.0", "1.1.0");
    std::fs::write(newer.join("module.toml"), manifest).unwrap();
    let next = indexed(pack(&newer, "log-1.1.tar.gz")["entry"].as_str().unwrap(), "1.1.0");
    site.index(&[next.clone(), entries[1].clone(), entries[2].clone()], serde_json::json!([]));
    assert_eq!(listed(&json(&["extension", "ls", "--json"]), "session-log").unwrap()["update"], "1.1.0");
    let updated = run(&["extension", "update"]);
    assert!(updated.status.success() && text(&updated.stderr).contains("runs with your rights"), "{}", text(&updated.stderr));
    assert_eq!(listed(&json(&["extension", "ls", "--json"]), "session-log").unwrap()["installed_version"], "1.1.0");

    // Withdrawn: off and said so, its folder kept.
    let on_a_terminal = |args: &[&str]| {
        use std::os::fd::FromRawFd;
        let (mut primary, mut terminal) = (0, 0);
        // SAFETY: openpty fills both descriptors; no name, settings or size is asked for.
        assert_eq!(unsafe { libc::openpty(&mut primary, &mut terminal, std::ptr::null_mut(), std::ptr::null(), std::ptr::null()) }, 0);
        // SAFETY: both were just opened, the terminal for the command, the primary for the reader.
        let (stderr, mut shown) = unsafe { (std::fs::File::from_raw_fd(terminal), std::fs::File::from_raw_fd(primary)) };
        assert!(command(&dir, args, &env).stderr(stderr).output().unwrap().status.success());
        let mut said = Vec::new();
        let _ = std::io::Read::read_to_end(&mut shown, &mut said);
        text(&said).to_string()
    };
    site.index(&[entries[2].clone()], serde_json::json!([{"id": "session-log", "reason": "it sent titles away"}]));
    for _ in 0..2 {
        let ls = json(&["extension", "ls", "--json"]);
        assert_eq!(ls["withdrawn"][0]["id"], "session-log", "a program reading the list is no player told");
        assert!(run(&["extension", "ls"]).status.success());
    }
    let ls = json(&["extension", "ls", "--json"]);
    assert_eq!(listed(&ls, "session-log").unwrap()["withdrawn"], "it sent titles away");
    assert!(on_a_terminal(&["extension", "ls"]).contains("it sent titles away"), "a person is told");
    assert!(!on_a_terminal(&["extension", "ls"]).contains("it sent titles away"), "once");
    assert_eq!(json(&["extension", "ls", "--json"])["withdrawn"], serde_json::json!([]));
    let module = json(&["module", "ls", "--json"]).as_array().unwrap().iter().find(|m| m["id"] == "session-log").cloned().unwrap();
    assert!(module["incompatible"].as_str().unwrap().contains("it sent titles away"), "{module}");
    assert!(dir.path().join("data/extensions/module/session-log/module.toml").is_file());
    let on = run(&["module", "enable", "session-log"]);
    assert!(!on.status.success() && text(&on.stderr).contains("it sent titles away"), "{}", text(&on.stderr));
    site.index(&[next, entries[2].clone()], serde_json::json!([]));
    let lifted = listed(&json(&["extension", "ls", "--json"]), "session-log").unwrap();
    assert_eq!((&lifted["withdrawn"], &lifted["enabled"]), (&"".into(), &false.into()), "lifted, it stays off");
    site.index(&[entries[2].clone()], serde_json::json!([{"id": "session-log", "reason": "it sent titles away"}]));
    json(&["extension", "ls", "--json"]);
    let refused = run(&["extension", "install", "session-log", "--yes"]);
    assert!(!refused.status.success() && text(&refused.stderr).contains("withdrawn"), "{}", text(&refused.stderr));

    // Offline: the list last seen, marked as such.
    site.files.lock().unwrap().remove("index.json");
    let ls = json(&["extension", "ls", "--json"]);
    assert_eq!(ls["index"]["stale"], true);
    assert!(listed(&ls, "sample").unwrap()["listed"] == true && !ls["index"]["error"].as_str().unwrap().is_empty());
}

#[test]
fn a_link_whose_file_changed_is_replaced_only_when_accepted_and_an_oversized_one_not_at_all() {
    let dir = no_desktop();
    let site = Site::new();
    let index = format!("{}/index.json", site.base);
    let env = [("UNIVERSE_EXTENSIONS_INDEX", index.as_str()), NO_BUS];
    site.index(&[], serde_json::json!([]));
    let folder = dir.path().join("work/hello");
    std::fs::create_dir_all(&folder).unwrap();
    let serve = |version: &str| {
        let manifest = format!(
            "api = 2\nid = \"hello\"\nname = \"Hello\"\nversion = \"{version}\"\ndescription = \"Says hello.\"\nhomepage = \"https://github.com/ada/hello\"\n"
        );
        std::fs::write(folder.join("module.toml"), manifest).unwrap();
        let out = universe(&dir, &["extension", "pack", folder.to_str().unwrap(), "--out", dir.path().join("packed").to_str().unwrap(), "--json"], &env);
        let packed: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)));
        site.put("hello.tar.gz", std::fs::read(packed["file"].as_str().unwrap()).unwrap())
    };
    let url = serve("1.0.0");
    let installed = |dir| -> String {
        let ls: serde_json::Value = serde_json::from_slice(&universe(dir, &["extension", "ls", "--json"], &env).stdout).unwrap();
        ls["extensions"][0]["installed_version"].as_str().unwrap().to_string()
    };
    let update = |args: &[&str]| -> serde_json::Value {
        let out = universe(&dir, args, &env);
        serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)))
    };
    assert!(universe(&dir, &["extension", "install", &url, "--yes"], &env).status.success());
    assert_eq!(update(&["extension", "update", "--json"])["result"], serde_json::json!([]), "the same bytes change nothing");
    serve("2.0.0");
    let asked = update(&["extension", "update", "--json"]);
    assert_eq!((&asked["result"][0]["changed"], &asked["result"][0]["version"]), (&true.into(), &"2.0.0".into()), "{asked}");
    assert_eq!(installed(&dir), "1.0.0");
    assert!(universe(&dir, &["extension", "update", "hello", "--yes"], &env).status.success());
    assert_eq!(installed(&dir), "2.0.0");

    let huge = site.put("huge.tar.gz", vec![0u8; 50_000_001]);
    let refused = universe(&dir, &["extension", "install", &huge, "--yes"], &env);
    assert!(!refused.status.success() && text(&refused.stderr).contains("is over 50 MB"), "{}", text(&refused.stderr));
}

#[test]
fn a_question_without_a_terminal_or_yes_is_refused_and_every_change_answers_one_json_object() {
    let dir = no_desktop();
    let exe = dir.path().join("games/quest.sh");
    std::fs::create_dir_all(exe.parent().unwrap()).unwrap();
    std::fs::write(&exe, "#!/bin/sh\n").unwrap();
    let object = |out: &std::process::Output| -> serde_json::Value {
        serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {} {}", text(&out.stdout), text(&out.stderr)))
    };
    let added = universe(&dir, &["add", exe.to_str().unwrap(), "--runner", "linux", "--title", "Quest", "--json"], &[NO_BUS]);
    let added = object(&added);
    assert_eq!((&added["ok"], &added["error"], &added["result"]["id"]), (&serde_json::json!(true), &serde_json::Value::Null, &serde_json::json!("quest")));
    assert!(added["message"].is_string());
    let asks: [&[&str]; 6] = [
        &["rm", "quest"],
        &["uninstall", "quest"],
        &["data", "quest", "reset-prefix"],
        &["journal", "quest", "--remove", "20261004-120000"],
        &["recordings", "quest", "--remove", "20261004-120000"],
        &["storage", "trash", "/nowhere"],
    ];
    for args in asks {
        let out = universe(&dir, args, &[NO_BUS]);
        assert_eq!(out.status.code(), Some(2), "{args:?}: {}", text(&out.stderr));
        assert!(text(&out.stderr).contains("--yes"), "{args:?}: {}", text(&out.stderr));
        let out = universe(&dir, &[&["--json"], args].concat(), &[NO_BUS]);
        assert_eq!(out.status.code(), Some(2), "{args:?} --json");
        assert_eq!((&object(&out)["ok"], &object(&out)["error"]), (&serde_json::json!(false), &serde_json::json!("usage")), "{args:?}");
    }
    assert!(dir.path().join("data/games/quest/game.toml").is_file(), "nothing was removed");
    let on_a_terminal = |args: &[&str], answer: &str| {
        use std::os::fd::FromRawFd;
        let (mut primary, mut terminal) = (0, 0);
        // SAFETY: openpty fills both descriptors; no name, settings or size is asked for.
        assert_eq!(unsafe { libc::openpty(&mut primary, &mut terminal, std::ptr::null_mut(), std::ptr::null(), std::ptr::null()) }, 0);
        // SAFETY: the descriptors are this closure's: the terminal goes to the child as its stdin, the primary types the answer.
        let (stdin, mut keys) = unsafe { (std::fs::File::from_raw_fd(terminal), std::fs::File::from_raw_fd(primary)) };
        std::io::Write::write_all(&mut keys, answer.as_bytes()).unwrap();
        command(&dir, args, &[NO_BUS]).stdin(stdin).output().unwrap()
    };
    let kept = on_a_terminal(&["rm", "quest"], "n\n");
    assert_eq!(kept.status.code(), Some(0), "a no on a terminal is no failure: {}", text(&kept.stderr));
    assert!(dir.path().join("data/games/quest/game.toml").is_file() && !text(&kept.stdout).contains("removed"), "{}", text(&kept.stdout));
    let refused = on_a_terminal(&["--json", "rm", "quest"], "y\n");
    assert_eq!((refused.status.code(), &object(&refused)["error"]), (Some(2), &serde_json::json!("usage")), "--json asks nothing, terminal or not");
    let missing = universe(&dir, &["--json", "info", "nope"], &[NO_BUS]);
    assert_eq!((missing.status.code(), &object(&missing)["error"]), (Some(1), &serde_json::json!("not_found")));
    assert!(text(&missing.stderr).contains("no game matches"), "stderr keeps the line a script reads");
    for (args, key, expected) in [
        (&["set", "quest", "fps_limit=60"][..], "set", serde_json::json!({"launch.fps_limit": "60"})),
        (&["config", "set", "launch.hdr", "true"], "key", serde_json::json!("launch.hdr")),
        (&["rm", "quest", "--yes"], "id", serde_json::json!("quest")),
        (&["restore", "quest"], "id", serde_json::json!("quest")),
    ] {
        let out = universe(&dir, &[&["--json"], args].concat(), &[NO_BUS]);
        assert!(out.status.success(), "{args:?}: {}", text(&out.stderr));
        let done = object(&out);
        assert_eq!((&done["ok"], &done["result"][key]), (&serde_json::json!(true), &expected), "{args:?}: {done}");
    }
}

/// A store `shim` whose games `a` and `b` have an update; `b`'s fails. Its verbs land in `calls`.
fn updating_store(dir: &tempfile::TempDir) -> std::path::PathBuf {
    use std::os::unix::fs::PermissionsExt;
    std::fs::write(dir.path().join("config/config.toml"), "schema = 2\n[desktop]\nprofile = \"none\"\n[sources]\nenabled = [\"shim\"]\n").unwrap();
    let source = dir.path().join("sources/shim");
    std::fs::create_dir_all(&source).unwrap();
    std::fs::write(source.join("source.toml"), "api = 2\nid = \"shim\"\nname = \"Shim\"\nexe = \"run\"\n[login]\nkind = \"key\"\nhint = \"Make a key.\"\n")
        .unwrap();
    let calls = dir.path().join("calls");
    let run = format!(
        r#"#!/bin/sh
echo "$*" >> '{calls}'
case "$1 $2" in
  "update ") for g in a b; do echo "{{\"event\":\"update\",\"id\":\"$g\",\"title\":\"$g\",\"local_build\":\"1\",\"remote_build\":\"2\",\"version\":\"2\"}}"; done ;;
  "update b") echo "disk full" >&2; exit 1 ;;
  "login ") echo '{{"event":"login_url","url":"https://example.invalid/keys"}}' ;;
  "login good") echo '{{"event":"logged_in","user":"player"}}' ;;
  "login "*) echo "the store refused the key" >&2; exit 1 ;;
esac
echo '{{"event":"done"}}'
"#,
        calls = calls.display()
    );
    std::fs::write(source.join("run"), run).unwrap();
    std::fs::set_permissions(source.join("run"), std::fs::Permissions::from_mode(0o755)).unwrap();
    for g in ["a", "b"] {
        let folder = dir.path().join(format!("games/{g}"));
        std::fs::create_dir_all(&folder).unwrap();
        std::fs::write(folder.join("run.sh"), "#!/bin/sh\n").unwrap();
        let game = dir.path().join(format!("data/games/{g}"));
        std::fs::create_dir_all(&game).unwrap();
        std::fs::write(
            game.join("game.toml"),
            format!(
                "schema = 1\nid = \"{g}\"\ntitle = \"{g}\"\n[source]\nkind = \"shim\"\nid = \"{g}\"\ndir = \"{0}\"\n[launch]\nrunner = \"linux\"\nexe = \"{0}/run.sh\"\n",
                folder.display()
            ),
        )
        .unwrap();
    }
    calls
}

#[test]
fn update_yes_exits_non_zero_when_one_store_update_fails_and_says_which_in_one_object() {
    let dir = no_desktop();
    let calls = updating_store(&dir);
    let listed = universe(&dir, &["--json", "update"], &[NO_BUS]);
    let rows: Vec<serde_json::Value> = serde_json::from_slice(&listed.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&listed.stderr)));
    assert_eq!(rows.iter().map(|r| r["id"].clone()).collect::<Vec<_>>(), ["a", "b"], "--json without --yes lists");
    let asked = universe(&dir, &["update"], &[NO_BUS]);
    assert_eq!(asked.status.code(), Some(2), "{}", text(&asked.stderr));
    let applied = |calls: &std::path::Path| std::fs::read_to_string(calls).unwrap().lines().filter(|l| l.starts_with("update ") && l.len() > 7).count();
    assert_eq!(applied(&calls), 0, "no terminal, no --yes: nothing updated");
    let out = universe(&dir, &["update", "--yes", "--json"], &[NO_BUS]);
    assert_eq!(out.status.code(), Some(1), "{}", text(&out.stderr));
    let done: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stdout)));
    assert_eq!(
        (&done["ok"], &done["error"], &done["result"]["updated"]),
        (&serde_json::json!(false), &serde_json::json!("partial"), &serde_json::json!(["a"]))
    );
    assert_eq!(done["result"]["failed"][0]["id"], "b", "{done}");
    assert_eq!(applied(&calls), 2);
    assert_eq!(universe(&dir, &["update", "--yes"], &[NO_BUS]).status.code(), Some(1), "on a terminal's text too");
}

#[test]
fn login_without_a_terminal_hands_over_the_link_and_the_next_command_then_says_what_follows() {
    let dir = no_desktop();
    updating_store(&dir);
    let piped = |args: &[&str], input: &str| {
        use std::io::Write;
        let mut child = command(&dir, args, &[NO_BUS])
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .spawn()
            .unwrap();
        child.stdin.take().unwrap().write_all(input.as_bytes()).unwrap();
        child.wait_with_output().unwrap()
    };
    let link = piped(&["login", "shim"], "");
    assert!(link.status.success(), "{}", text(&link.stderr));
    assert!(text(&link.stdout).contains("https://example.invalid/keys") && text(&link.stdout).contains("universe login shim <key>"), "{}", text(&link.stdout));
    let link: serde_json::Value = serde_json::from_slice(&piped(&["--json", "login", "shim"], "").stdout).unwrap();
    assert_eq!(
        (&link["result"]["url"], &link["result"]["next"]),
        (&serde_json::json!("https://example.invalid/keys"), &serde_json::json!("universe login shim <key>"))
    );
    let refused = universe(&dir, &["login", "shim", "bad"], &[NO_BUS]);
    assert_eq!(refused.status.code(), Some(1));
    assert!(text(&refused.stderr).contains("`universe login shim`"), "a failed login says how to try again: {}", text(&refused.stderr));
    let signed = piped(&["--json", "login", "shim"], "good\n");
    let signed: serde_json::Value = serde_json::from_slice(&signed.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&signed.stderr)));
    assert_eq!(signed["result"]["user"], "player", "a key piped in is taken");
    assert!(signed["result"]["next"].as_array().unwrap().iter().any(|n| n.as_str().unwrap().contains("universe library shim")), "{signed}");
}

#[path = "../src/testbus/mod.rs"]
#[allow(dead_code)]
mod testbus;

const NO_SYSTEM_BUS: (&str, &str) = ("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=/dev/null/bus");

const SYSTEMD_PATH: &str = "/org/freedesktop/systemd1";

/// A user manager on the test bus that starts nothing: it keeps the name of each unit asked of it.
struct Starts {
    units: std::sync::Arc<std::sync::Mutex<Vec<String>>>,
    _conn: zbus::Connection,
}

struct Recorder(std::sync::Arc<std::sync::Mutex<Vec<String>>>);

#[zbus::interface(name = "org.freedesktop.systemd1.Manager")]
impl Recorder {
    fn subscribe(&self) {}

    async fn start_transient_unit(
        &self,
        #[zbus(signal_emitter)] emitter: zbus::object_server::SignalEmitter<'_>,
        name: String,
        _mode: String,
        _props: Vec<(String, zbus::OwnedVariant)>,
        _aux: Vec<(String, Vec<(String, zbus::OwnedVariant)>)>,
    ) -> zbus::fdo::Result<zbus::OwnedObjectPath> {
        self.0.lock().unwrap().push(name.clone());
        let job: zbus::OwnedObjectPath = zbus::ObjectPath::try_from(format!("{SYSTEMD_PATH}/job/1")).unwrap().into();
        Recorder::job_removed(&emitter, 1, job.as_ref(), &name, "done").await?;
        Ok(job)
    }

    #[zbus(signal)]
    async fn job_removed(emitter: &zbus::object_server::SignalEmitter<'_>, id: u32, job: zbus::ObjectPath<'_>, unit: &str, result: &str) -> zbus::Result<()>;
}

impl Starts {
    async fn serve(bus: &testbus::Bus) -> Starts {
        let conn = bus.connect().await;
        let units = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        conn.object_server().at(SYSTEMD_PATH, Recorder(units.clone())).await.unwrap();
        conn.request_name("org.freedesktop.systemd1").await.unwrap();
        Starts { units, _conn: conn }
    }

    fn units(&self) -> Vec<String> {
        self.units.lock().unwrap().clone()
    }
}

#[test]
fn network_and_bluetooth_lists_read_as_unavailable_without_a_system_bus() {
    let dir = tempfile::tempdir().unwrap();
    for what in ["network", "bluetooth"] {
        let out = universe(&dir, &[what, "--json"], &[NO_SYSTEM_BUS]);
        assert!(out.status.success(), "{what}: {}", text(&out.stderr));
        let state: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap();
        assert_eq!(state["available"], false, "{what}: {state}");
        let out = universe(&dir, &[what, "ls"], &[NO_SYSTEM_BUS]);
        assert_eq!(out.status.code(), Some(1), "{what}");
        assert!(text(&out.stderr).contains("unavailable:"), "{what}: {}", text(&out.stderr));
        let out = command(&dir, &[what, "watch", "--json"], &[NO_SYSTEM_BUS]).stdin(std::process::Stdio::null()).output().unwrap();
        assert_eq!((out.status.code(), text(&out.stdout)), (Some(1), String::new()), "{what}: a watch's stream holds its own events alone");
    }
    let out = command(&dir, &["lock", "watch", "--json"], &[NO_SYSTEM_BUS]).stdin(std::process::Stdio::null()).output().unwrap();
    assert_eq!((out.status.code(), text(&out.stdout)), (Some(1), String::new()), "lock: a watch's stream holds its own events alone");
}

#[tokio::test]
async fn network_lists_what_networkmanager_on_the_system_bus_sees() {
    let Some(bus) = testbus::Bus::start() else { return };
    let nm = testbus::nm::Nm::serve(&bus, testbus::nm::Router::default()).await;
    nm.access_point("Home", 70, "psk").await;
    let dir = tempfile::tempdir().unwrap();
    let address = bus.address.clone();
    let out = tokio::task::spawn_blocking(move || universe(&dir, &["network", "--json"], &[("DBUS_SYSTEM_BUS_ADDRESS", &address)])).await.unwrap();
    let state: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{e}: {}", text(&out.stderr)));
    let first = &state["networks"][0];
    assert_eq!((&state["device"], &first["ssid"], &first["security"]), (&serde_json::json!("wlan0"), &serde_json::json!("Home"), &serde_json::json!("psk")));
}

#[test]
fn lock_status_reads_the_pin_and_its_wait_and_forget_clears_both() {
    let dir = tempfile::tempdir().unwrap();
    let status = |dir: &tempfile::TempDir| -> serde_json::Value {
        let out = universe(dir, &["lock", "status", "--json"], &[]);
        assert!(out.status.success(), "{}", text(&out.stderr));
        serde_json::from_slice(&out.stdout).unwrap()
    };
    assert_eq!(status(&dir), serde_json::json!({"pin": false, "wait_s": 0}));
    let state = dir.path().join("state");
    std::fs::write(state.join("lock-pin"), format!("sha256:{}:{}\n", "ab".repeat(16), "cd".repeat(32))).unwrap();
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs();
    std::fs::write(state.join("lock-tries"), serde_json::json!({"failures": 6, "until": now + 60}).to_string()).unwrap();
    let held = status(&dir);
    assert_eq!(held["pin"], true, "{held}");
    assert!((1..=60).contains(&held["wait_s"].as_u64().unwrap()), "{held}");

    std::fs::write(dir.path().join("config/config.toml"), "schema = [").unwrap();
    let out = universe(&dir, &["lock", "forget"], &[]);
    assert!(out.status.success(), "forgetting needs no config that loads: {}", text(&out.stderr));
    assert!(!state.join("lock-pin").exists() && !state.join("lock-tries").exists());
    assert_eq!(status(&dir), serde_json::json!({"pin": false, "wait_s": 0}));
}

#[tokio::test]
async fn lock_watch_holds_loginds_sleep_until_the_launcher_says_it_locked() {
    if races_processes("a sleep held by the watcher's fd until a line on its stdin") {
        return;
    }
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt};
    let Some(bus) = testbus::Bus::start() else { return };
    let logind = testbus::logind::Logind::serve(&bus).await;
    let dir = tempfile::tempdir().unwrap();
    let mut cmd = tokio::process::Command::from(command(&dir, &["lock", "watch", "--json"], &[("DBUS_SYSTEM_BUS_ADDRESS", &bus.address)]));
    let mut child = cmd.stdin(std::process::Stdio::piped()).stdout(std::process::Stdio::piped()).kill_on_drop(true).spawn().unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let mut lines = tokio::io::BufReader::new(child.stdout.take().unwrap()).lines();
    let mut next = async || -> serde_json::Value {
        let line =
            tokio::time::timeout(std::time::Duration::from_secs(5), lines.next_line()).await.expect("no line within 5 s").unwrap().expect("the watch ended");
        serde_json::from_str(&line).unwrap()
    };

    let first = logind.until(|i| i.len() == 1).await;
    assert_eq!((first[0].what.as_str(), first[0].mode.as_str(), first[0].held), ("sleep", "delay", true));
    logind.prepare_for_sleep(true).await;
    assert_eq!(next().await, serde_json::json!({"event": "sleeping"}));
    stdin.write_all(b"{\"cmd\": \"locked\"}\n").await.unwrap();
    logind.until(|i| !i[0].held).await;

    logind.prepare_for_sleep(false).await;
    assert_eq!(next().await, serde_json::json!({"event": "woke"}));
    logind.until(|i| i.len() == 2 && i[1].held).await;
    drop(stdin);
    let status = tokio::time::timeout(std::time::Duration::from_secs(5), child.wait()).await.expect("stdin's end stops the watch").unwrap();
    assert!(status.success());
    assert!(!logind.inhibitors()[1].held);
}

fn echoes(fd: i32) -> bool {
    // SAFETY: an all-zero termios is a valid value for tcgetattr to fill.
    let mut t: libc::termios = unsafe { std::mem::zeroed() };
    // SAFETY: `fd` is an open terminal.
    assert_eq!(unsafe { libc::tcgetattr(fd, &mut t) }, 0);
    t.c_lflag & libc::ECHO != 0
}

// Ctrl-C at the password prompt ends the CLI with the terminal's echo back on.
#[tokio::test]
async fn a_password_prompt_cut_short_puts_the_terminals_echo_back() {
    if races_processes("a Ctrl-C cuts a terminal prompt short") {
        return;
    }
    use std::os::fd::FromRawFd;
    let Some(bus) = testbus::Bus::start() else { return };
    let nm = testbus::nm::Nm::serve(&bus, testbus::nm::Router::default()).await;
    nm.access_point("Home", 70, "psk").await;
    let (mut primary, mut terminal) = (0, 0);
    // SAFETY: openpty fills both descriptors; no name, settings or size is asked for.
    assert_eq!(unsafe { libc::openpty(&mut primary, &mut terminal, std::ptr::null_mut(), std::ptr::null(), std::ptr::null()) }, 0);
    // SAFETY: the duplicate is the child's stdin alone.
    let stdin = unsafe { std::fs::File::from_raw_fd(libc::dup(terminal)) };
    let dir = tempfile::tempdir().unwrap();
    let mut child = tokio::process::Command::from(command(&dir, &["network", "connect", "Home"], &[("DBUS_SYSTEM_BUS_ADDRESS", &bus.address)]))
        .stdin(stdin)
        .stderr(std::process::Stdio::null())
        .kill_on_drop(true)
        .spawn()
        .unwrap();
    let asking = tokio::time::timeout(std::time::Duration::from_secs(5), async {
        while echoes(terminal) {
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
    });
    asking.await.expect("the prompt turns the echo off");
    // SAFETY: the child is ours and still running.
    unsafe { libc::kill(child.id().unwrap() as i32, libc::SIGINT) };
    let status = tokio::time::timeout(std::time::Duration::from_secs(5), child.wait()).await.unwrap().unwrap();
    assert!(!status.success());
    assert!(echoes(terminal), "the echo is back");
    // SAFETY: both descriptors are this test's.
    unsafe {
        libc::close(primary);
        libc::close(terminal);
    }
}

// The launcher's side of the stream: commands on stdin, a pairing's question out and its answer back in, on the watch's own agent.
#[tokio::test]
async fn bluetooth_watch_pairs_through_its_own_agent_over_stdin() {
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt};
    let Some(bus) = testbus::Bus::start() else { return };
    let bluez = testbus::bluez::Bluez::serve(&bus).await;
    bluez.add("AA:BB:CC:00:00:02", Some("K380"), "input-keyboard", false, testbus::bluez::Pairing::Confirm(4242)).await;
    let dir = tempfile::tempdir().unwrap();
    let mut child = tokio::process::Command::from(command(&dir, &["bluetooth", "watch", "--json"], &[("DBUS_SYSTEM_BUS_ADDRESS", &bus.address)]))
        .env_remove("UNIVERSE_SESSION")
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let mut lines = tokio::io::BufReader::new(child.stdout.take().unwrap()).lines();
    let mut next = async |event: &str| loop {
        let line =
            tokio::time::timeout(std::time::Duration::from_secs(5), lines.next_line()).await.expect("no line within 5 s").unwrap().expect("the watch ended");
        let v: serde_json::Value = serde_json::from_str(&line).unwrap();
        if v["event"] == event {
            return v;
        }
    };
    assert_eq!(next("ready").await["default"], false, "outside the Universe session the desktop keeps its default agent");
    stdin.write_all(b"{\"cmd\": \"pair\", \"address\": \"AA:BB:CC:00:00:02\"}\n").await.unwrap();
    let ask = next("request").await;
    assert_eq!((&ask["kind"], &ask["code"]), (&serde_json::json!("confirm"), &serde_json::json!("004242")));
    stdin.write_all(format!("{{\"cmd\": \"answer\", \"id\": {}, \"yes\": true}}\n", ask["id"]).as_bytes()).await.unwrap();
    assert_eq!(next("done").await["action"], "pair");
    drop(stdin);
    let status = tokio::time::timeout(std::time::Duration::from_secs(5), child.wait()).await.expect("a closed stdin ends the watch").unwrap();
    assert!(status.success());
}

// A pad's screenshot macro: the grab reported as the hook prints it, the path once the file is written.
#[tokio::test]
async fn the_controller_watch_reports_a_shots_grab_before_its_path() {
    use std::os::unix::fs::PermissionsExt;
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt};
    let dir = tempfile::tempdir().unwrap();
    let config = "schema = 1\n[desktop]\nprofile = \"none\"\n[controller]\nenabled = false\nmacros = []\n[modules]\nenabled = [\"screenshot\"]\n[sources]\nenabled = []\n";
    std::fs::create_dir_all(dir.path().join("config")).unwrap();
    std::fs::write(dir.path().join("config/config.toml"), config).unwrap();
    let module = dir.path().join("modules/screenshot");
    std::fs::create_dir_all(module.join("bin")).unwrap();
    std::fs::write(module.join("module.toml"), "api = 2\nid = \"screenshot\"\nname = \"Screenshots\"\n[hooks]\nscreenshot = \"bin/shot\"\n").unwrap();
    std::fs::write(module.join("bin/shot"), "#!/bin/sh\necho grabbed\nsleep 0.3\necho \"$SCREENSHOTS_DIR/x.png\"\n").unwrap();
    std::fs::set_permissions(module.join("bin/shot"), std::fs::Permissions::from_mode(0o755)).unwrap();
    std::fs::create_dir_all(dir.path().join("run")).unwrap();
    let runtime = dir.path().join("run");
    let mut cmd = tokio::process::Command::from(command(
        &dir,
        &["controller", "watch", "--json"],
        &[NO_BUS, ("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=/dev/null/bus"), ("XDG_RUNTIME_DIR", runtime.to_str().unwrap())],
    ));
    for var in ["UNIVERSE_SESSION", "SteamGameId", "GAMESCOPE_WAYLAND_DISPLAY", "RUST_LOG"] {
        cmd.env_remove(var);
    }
    let pipe = std::process::Stdio::piped;
    let mut child = cmd.stdin(pipe()).stdout(pipe()).stderr(pipe()).kill_on_drop(true).spawn().unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let mut lines = tokio::io::BufReader::new(child.stdout.take().unwrap()).lines();
    let mut log = tokio::io::BufReader::new(child.stderr.take().unwrap()).lines();
    let mut next = async |event: &str| loop {
        let line =
            tokio::time::timeout(std::time::Duration::from_secs(5), lines.next_line()).await.expect("no line within 5 s").unwrap().expect("the watch ended");
        let v: serde_json::Value = serde_json::from_str(&line).unwrap();
        if v["event"] == event {
            return (v, std::time::Instant::now());
        }
    };
    next("ready").await;
    stdin.write_all(b"{\"cmd\": \"run\", \"action\": \"screenshot\"}\n").await.unwrap();
    let (grabbed, at) = next("screenshot").await;
    assert_eq!(grabbed, serde_json::json!({"event": "screenshot", "phase": "grabbed"}));
    let (saved, saved_at) = next("screenshot").await;
    assert!(saved["path"].as_str().is_some_and(|p| p.ends_with("/x.png")) && saved.get("phase").is_none(), "{saved}");
    assert!(saved_at - at >= std::time::Duration::from_millis(250), "the grab is told as the hook prints it");
    let timing = async {
        while let Some(line) = log.next_line().await.unwrap() {
            if line.contains("screenshot by screenshot: grabbed after") {
                return line;
            }
        }
        panic!("the watch ended");
    };
    let timing = tokio::time::timeout(std::time::Duration::from_secs(5), timing).await.expect("each shot's timings on stderr, whatever RUST_LOG");
    assert!(timing.contains("ms, saved after"), "{timing}");
}

fn seed_played(dir: &tempfile::TempDir, id: &str, extra: &str, rows: &[serde_json::Value]) {
    let game = dir.path().join("data/games").join(id);
    std::fs::create_dir_all(&game).unwrap();
    std::fs::write(game.join("game.toml"), format!("schema = 1\nid = \"{id}\"\ntitle = \"{id}\"\n{extra}")).unwrap();
    let lines: String = rows.iter().map(|r| format!("{r}\n")).collect();
    std::fs::write(game.join("sessions.jsonl"), lines).unwrap();
}

fn played(started_at: &str, duration_s: u64) -> serde_json::Value {
    serde_json::json!({"session": started_at, "started_at": started_at, "duration_s": duration_s, "source": "universe"})
}

#[test]
fn stats_cut_the_day_at_six_count_a_session_where_it_began_and_undated_hours_in_all_time_alone() {
    let dir = no_desktop();
    let h = 3600;
    seed_played(
        &dir,
        "quest",
        "",
        &[
            played("2025-11-03T20:00:00+01:00", h),
            played("2025-11-30T23:00:00+01:00", 8 * h),
            played("2025-12-01T03:00:00+01:00", h),
            played("2025-12-31T22:00:00+01:00", 10 * h),
        ],
    );
    seed_played(&dir, "secret", "hidden = true\n", &[played("2025-11-26T20:00:00+01:00", h)]);
    let lump = serde_json::json!({"session": "lutris", "ended_at": "2025-09-10T00:00:00+02:00", "duration_s": 5 * h, "source": "import-lutris"});
    seed_played(&dir, "gone", "removed_at = \"2025-12-02T00:00:00+01:00\"\n", &[played("2025-11-27T20:00:00+01:00", h / 2), lump]);
    let stats = |args: &[&str]| -> serde_json::Value {
        let out = universe(&dir, &[&["stats", "--json"], args].concat(), &[]);
        assert!(out.status.success(), "{args:?}: {}", text(&out.stderr));
        serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{args:?}: {e}: {}", text(&out.stdout)))
    };
    let ranked = |r: &serde_json::Value| -> Vec<(String, u64, u64, u64)> {
        let games = r["games"].as_array().unwrap();
        games
            .iter()
            .map(|g| (g["id"].as_str().unwrap().into(), g["seconds"].as_u64().unwrap(), g["sessions"].as_u64().unwrap(), g["days_played"].as_u64().unwrap()))
            .collect()
    };
    let bucket = |r: &serde_json::Value, day: &str| r["buckets"].as_array().unwrap().iter().find(|b| b["start"] == day).map(|b| b["seconds"].as_u64().unwrap());
    let keys = |v: &serde_json::Value| v.as_object().unwrap().keys().cloned().collect::<std::collections::BTreeSet<_>>();
    let set = |names: &[&str]| names.iter().map(|k| k.to_string()).collect::<std::collections::BTreeSet<_>>();

    let week = stats(&["--week", "--at", "2025-11-26"]);
    assert_eq!(
        keys(&week),
        set(&["period", "start", "end", "previous", "next", "total_s", "undated_s", "days_played", "games_played", "sessions", "buckets", "games"])
    );
    assert_eq!(keys(&week["games"][0]), set(&["id", "title", "seconds", "sessions", "days_played", "record"]));
    assert_eq!(
        (&week["start"], &week["end"], &week["previous"], &week["next"]),
        (&"2025-11-24".into(), &"2025-11-30".into(), &"2025-11-17".into(), &"2025-12-01".into())
    );
    assert_eq!(week["buckets"].as_array().unwrap().len(), 7);
    assert_eq!(bucket(&week, "2025-11-30"), Some(8 * h), "Sunday holds the night up to 06:00 and the 03:00 session");
    assert_eq!(ranked(&week), [("quest".into(), 8 * h, 2, 1), ("secret".into(), h, 1, 1), ("gone".into(), h / 2, 1, 1)], "hidden and removed games count");
    let figures = |r: &serde_json::Value| ["total_s", "sessions", "days_played", "games_played", "undated_s"].map(|k| r[k].as_u64().unwrap());
    assert_eq!(figures(&week), [19 * h / 2, 4, 3, 3, 0]);

    let monday = stats(&["--week", "--at", "2025-12-01"]);
    assert_eq!(ranked(&monday), [("quest".into(), h, 0, 1)], "the hour past 06:00 is Monday's, the session Sunday's");

    let december = stats(&["--month", "--at", "2025-12-15"]);
    assert_eq!((december["buckets"].as_array().unwrap().len(), bucket(&december, "2025-12-31")), (31, Some(8 * h)));
    assert_eq!((figures(&december)[0], figures(&december)[1], &december["next"]), (9 * h, 1, &"2026-01-01".into()));

    let year = stats(&["--year", "--at", "2025-06-01"]);
    assert_eq!((year["buckets"].as_array().unwrap().len(), bucket(&year, "2025-11-01"), bucket(&year, "2025-12-01")), (12, Some(21 * h / 2), Some(9 * h)));
    assert_eq!((figures(&year)[1], &year["previous"]), (6, &serde_json::Value::Null), "nothing was played before 2025");
    assert_eq!(stats(&["--year", "--at", "2026-03-01"])["total_s"], 2 * h, "New Year's night past 06:00 belongs to 2026");

    let all = stats(&["--all"]);
    assert_eq!(figures(&all), [53 * h / 2, 6, 7, 3, 5 * h], "the Lutris hours count once, in all time");
    assert_eq!(
        (&all["start"], &all["buckets"][0]["start"], &all["previous"], &all["next"]),
        (&"2025-11-03".into(), &"2025-11-01".into(), &serde_json::Value::Null, &serde_json::Value::Null)
    );
    assert_eq!(ranked(&all)[1], ("gone".into(), h / 2 + 5 * h, 1, 1));
    assert_eq!(
        all["games"][1]["record"],
        serde_json::json!({"total_s": h / 2 + 5 * h, "undated_s": 5 * h, "sessions": 1, "average_s": h / 2, "longest_s": h / 2,
            "first_played": "2025-11-27T20:00:00+01:00", "last_played": "2025-11-27T20:30:00+01:00"})
    );
    let quest = &all["games"][0]["record"];
    assert_eq!(["sessions", "average_s", "longest_s"].map(|k| quest[k].as_u64().unwrap()), [4, 5 * h, 10 * h]);
    assert_eq!(quest["first_played"], "2025-11-03T20:00:00+01:00");

    let unplayed = stats(&["secret", "--week", "--at", "2025-12-02"]);
    assert_eq!((ranked(&unplayed), figures(&unplayed)[3]), (vec![("secret".into(), 0, 0, 0)], 0), "a game asked for is listed, records and all");
    assert_eq!(unplayed["games"][0]["record"]["sessions"], 1);
    assert_eq!(ranked(&stats(&["gone", "--all"])), [("gone".into(), h / 2 + 5 * h, 1, 1)], "a removed game is found by name");
    assert!(universe(&dir, &["stats", "quest", "--all"], &[]).status.success());
    assert!(universe(&dir, &["stats", "--year"], &[]).status.success());

    assert_eq!(universe(&dir, &["stats", "--week", "--month"], &[]).status.code(), Some(2));
    let out = universe(&dir, &["stats", "--json", "--at", "26/11/2025"], &[]);
    let failed: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap();
    assert_eq!((out.status.code(), &failed["ok"], &failed["error"]), (Some(1), &false.into(), &"invalid".into()));
}

mod steam_library {
    use super::*;
    use std::path::{Path, PathBuf};

    const STEAM: &[u8] = include_bytes!("fixtures/steam/shortcuts.vdf");

    struct Deck {
        dir: tempfile::TempDir,
    }

    impl Deck {
        fn new() -> Deck {
            let deck = Deck { dir: no_desktop() };
            std::fs::create_dir_all(deck.proc()).unwrap();
            deck.launcher("bin");
            deck
        }

        fn proc(&self) -> PathBuf {
            self.dir.path().join("proc")
        }

        /// A `universe-ui` beside where the wrapper's `universe` would be.
        fn launcher(&self, at: &str) -> PathBuf {
            let bin = self.dir.path().join(at);
            std::fs::create_dir_all(&bin).unwrap();
            std::fs::write(bin.join("universe-ui"), "#!/bin/sh\n").unwrap();
            bin.join("universe")
        }

        fn config(&self, user: &str) -> PathBuf {
            self.dir.path().join(".local/share/Steam/userdata").join(user).join("config")
        }

        fn user(&self, id: &str, shortcuts: Option<&[u8]>) -> PathBuf {
            let config = self.config(id);
            std::fs::create_dir_all(&config).unwrap();
            if let Some(bytes) = shortcuts {
                std::fs::write(config.join("shortcuts.vdf"), bytes).unwrap();
            }
            config.join("shortcuts.vdf")
        }

        fn steam_runs(&self) {
            std::fs::create_dir_all(self.proc().join("4242")).unwrap();
            std::fs::write(self.proc().join("4242/comm"), "steam\n").unwrap();
        }

        fn run(&self, args: &[&str], bin: &Path, env: &[(&str, &str)]) -> std::process::Output {
            let proc = self.proc();
            let mut all = vec![("UNIVERSE_BIN", bin.to_str().unwrap()), ("UNIVERSE_PROC_DIR", proc.to_str().unwrap()), ("UNIVERSE_DECK", "none")];
            all.extend_from_slice(env);
            universe(&self.dir, args, &all)
        }

        fn backups(&self, user: &str) -> Vec<PathBuf> {
            let mut found: Vec<_> =
                std::fs::read_dir(self.config(user)).unwrap().flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|e| e == "bak")).collect();
            found.sort();
            found
        }

        fn art(&self, user: &str) -> Vec<String> {
            let mut found: Vec<_> = std::fs::read_dir(self.config(user).join("grid"))
                .map(|d| d.flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect())
                .unwrap_or_default();
            found.sort();
            found
        }
    }

    /// The app id in the entry past `steam`'s own: the four bytes after its `appid` key.
    fn ours_app_id(file: &[u8]) -> u32 {
        let key = b"\x02appid\0";
        let at = file[STEAM.len() - 2..].windows(key.len()).position(|w| w == key).expect("an appid in ours") + STEAM.len() - 2 + key.len();
        u32::from_le_bytes(file[at..at + 4].try_into().unwrap())
    }

    #[test]
    fn add_puts_universe_in_every_users_library_beside_what_is_there_and_a_rerun_changes_nothing() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        let one = deck.user("1001", Some(STEAM));
        let two = deck.user("1002", None);
        std::fs::create_dir_all(deck.dir.path().join(".local/share/Steam/userdata/0/config")).unwrap();

        let out = deck.run(&["steam", "add"], &bin, &[]);
        assert!(out.status.success(), "{}", text(&out.stderr));

        let first = std::fs::read(&one).unwrap();
        assert!(first.starts_with(&STEAM[..STEAM.len() - 2]), "every entry that was there is kept byte for byte");
        assert!(first.len() > STEAM.len() && first.ends_with(&[8, 8]));
        let backups = deck.backups("1001");
        assert_eq!(backups.len(), 1, "a backup beside the file");
        assert_eq!(std::fs::read(&backups[0]).unwrap(), STEAM);
        assert!(deck.backups("1002").is_empty(), "a new file has nothing to back up");
        assert!(std::fs::read(&two).unwrap().len() > 10, "a user without shortcuts gets a file");
        assert!(!deck.config("0").join("shortcuts.vdf").exists(), "the anonymous user is skipped");

        let id = ours_app_id(&first);
        assert_eq!(id & 0x8000_0000, 0x8000_0000);
        let want: Vec<String> = [".png", "_hero.png", "_icon.png", "_logo.png", "p.png"].iter().map(|s| format!("{id}{s}")).collect();
        assert_eq!(deck.art("1001"), want, "grid, hero, logo and icon under the shortcut's app id");

        let again = deck.run(&["steam", "add"], &bin, &[]);
        assert!(again.status.success());
        assert_eq!(std::fs::read(&one).unwrap(), first, "a rerun neither duplicates nor changes");
        assert_eq!(deck.backups("1001").len(), 1, "and writes no backup");
    }

    #[test]
    fn a_moved_binary_updates_the_entry_and_the_art_stays_under_its_id() {
        let deck = Deck::new();
        let one = deck.user("1001", Some(STEAM));
        assert!(deck.run(&["steam", "add"], &deck.dir.path().join("bin/universe"), &[]).status.success());
        let before = std::fs::read(&one).unwrap();
        let art = deck.art("1001");

        assert!(deck.run(&["steam", "add"], &deck.launcher("moved"), &[]).status.success());
        let after = std::fs::read(&one).unwrap();
        assert!(after.starts_with(&STEAM[..STEAM.len() - 2]));
        assert!(text(&after).contains("/moved/universe-ui\"") && !text(&after).contains("/bin/universe-ui\""));
        assert_eq!(ours_app_id(&after), ours_app_id(&before));
        assert_eq!(deck.art("1001"), art);
        assert_eq!(text(&after).matches("Universe Big Screen").count(), 1);
    }

    #[test]
    fn a_running_steam_is_left_alone_until_asked_to_restart() {
        if races_processes("closes and starts a Steam shim") {
            return;
        }
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        let file = deck.user("1001", Some(STEAM));
        deck.steam_runs();
        let shims = deck.dir.path().join("shims");
        std::fs::create_dir_all(&shims).unwrap();
        let log = deck.dir.path().join("steam.log");
        let shim = format!("#!/bin/sh\necho \"$1\" >> {}\nif [ \"$1\" = -shutdown ]; then rm -rf {}/4242; fi\n", log.display(), deck.proc().display());
        std::fs::write(shims.join("steam"), shim).unwrap();
        std::fs::set_permissions(shims.join("steam"), std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
        let path = format!("{}:{}", shims.display(), std::env::var("PATH").unwrap());

        let out = deck.run(&["steam", "add"], &bin, &[("PATH", &path)]);
        assert!(!out.status.success(), "nothing was added");
        assert!(text(&out.stdout).contains("universe steam add --restart"), "it says how to go on: {}", text(&out.stdout));
        assert_eq!(std::fs::read(&file).unwrap(), STEAM, "the file is untouched");
        assert!(deck.backups("1001").is_empty() && deck.art("1001").is_empty());
        assert!(!log.exists(), "Steam was not asked to close");

        let out = deck.run(&["steam", "add", "--restart"], &bin, &[("PATH", &path)]);
        assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
        assert!(std::fs::read(&file).unwrap().len() > STEAM.len());
        let started = std::time::Instant::now();
        while !std::fs::read_to_string(&log).unwrap_or_default().contains("-silent") {
            assert!(started.elapsed().as_secs() < 5, "Steam was not started again: {:?}", std::fs::read_to_string(&log));
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        assert_eq!(std::fs::read_to_string(&log).unwrap().lines().next(), Some("-shutdown"), "closed first, started after");
    }

    #[test]
    fn art_the_player_chose_stays_and_art_that_is_gone_comes_back() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        deck.user("1001", Some(STEAM));
        assert!(deck.run(&["steam", "add"], &bin, &[]).status.success());
        let grid = deck.config("1001").join("grid");
        let names = deck.art("1001");
        let hero = names.iter().find(|n| n.ends_with("_hero.png")).unwrap();
        let logo = names.iter().find(|n| n.ends_with("_logo.png")).unwrap();
        std::fs::write(grid.join(hero), "the player's own").unwrap();
        std::fs::remove_file(grid.join(logo)).unwrap();

        assert!(deck.run(&["steam", "add"], &bin, &[]).status.success());
        assert_eq!(std::fs::read(grid.join(hero)).unwrap(), b"the player's own");
        assert_eq!(deck.art("1001"), names);
    }

    #[test]
    fn remove_takes_out_only_universe_and_its_art() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        let file = deck.user("1001", Some(STEAM));
        assert!(deck.run(&["steam", "add"], &bin, &[]).status.success());
        let other_art = deck.config("1001").join("grid/12345p.png");
        std::fs::write(&other_art, "someone else's").unwrap();

        let out = deck.run(&["steam", "remove"], &bin, &[]);
        assert!(out.status.success(), "{}", text(&out.stderr));
        assert_eq!(std::fs::read(&file).unwrap(), STEAM, "the other shortcuts are as they were");
        assert_eq!(deck.art("1001"), ["12345p.png"]);
        assert!(deck.backups("1001").len() == 2, "each write has its backup");
    }

    #[test]
    fn remove_leaves_a_user_with_no_shortcuts_file_without_one() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        let bare = deck.user("1001", None);
        std::fs::create_dir_all(deck.dir.path().join(".local/share/Steam/userdata/1002")).unwrap();

        let out = deck.run(&["steam", "remove"], &bin, &[]);
        assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
        assert!(!bare.exists(), "nothing of ours to take out, so nothing is written");
        assert!(!deck.config("1002").exists());
    }

    #[test]
    fn uninstall_on_a_pc_without_universe_in_steam_is_clean_even_with_steam_open() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");

        let out = deck.run(&["steam", "remove"], &bin, &[]);
        assert!(out.status.success(), "no Steam at all: {}{}", text(&out.stdout), text(&out.stderr));

        let file = deck.user("1001", Some(STEAM));
        deck.steam_runs();
        let out = deck.run(&["steam", "remove"], &bin, &[]);
        assert!(out.status.success(), "{}{}", text(&out.stdout), text(&out.stderr));
        assert_eq!(std::fs::read(&file).unwrap(), STEAM);
    }

    #[test]
    fn remove_with_steam_open_fails_when_universe_is_in_the_library() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        deck.user("1001", Some(STEAM));
        assert!(deck.run(&["steam", "add"], &bin, &[]).status.success());
        deck.steam_runs();

        let out = deck.run(&["steam", "remove"], &bin, &[]);
        assert!(!out.status.success());
        assert!(text(&out.stdout).contains("universe steam remove --restart"), "{}", text(&out.stdout));
    }

    #[test]
    fn a_steam_never_signed_in_is_an_error_to_add_to_and_nothing_to_remove() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        std::fs::create_dir_all(deck.dir.path().join(".local/share/Steam/userdata")).unwrap();
        let out = deck.run(&["steam", "add"], &bin, &[]);
        assert!(!out.status.success(), "{}", text(&out.stdout));
        assert!(text(&out.stdout).contains("sign in once, then try again"), "{}", text(&out.stdout));
        let json = deck.run(&["--json", "steam", "add"], &bin, &[]);
        let report: serde_json::Value = serde_json::from_str(&text(&json.stdout)).unwrap();
        assert_eq!(report["ok"], false);
        assert!(deck.run(&["steam", "remove"], &bin, &[]).status.success(), "there is nothing to take out");
    }

    #[test]
    fn a_file_that_does_not_read_is_never_written_and_the_other_users_still_are() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        let broken = deck.user("1001", Some(b"\0shortcuts\0\0\x30\0odd"));
        let fine = deck.user("1002", Some(STEAM));

        let out = deck.run(&["steam", "add"], &bin, &[]);
        assert!(!out.status.success());
        assert!(text(&out.stdout).contains("1001") && text(&out.stdout).contains("not touched"), "{}", text(&out.stdout));
        assert_eq!(std::fs::read(&broken).unwrap(), b"\0shortcuts\0\0\x30\0odd");
        assert!(deck.backups("1001").is_empty() && deck.art("1001").is_empty());
        assert!(std::fs::read(&fine).unwrap().len() > STEAM.len());
    }

    #[test]
    fn setup_adds_universe_on_a_deck() {
        let deck = Deck::new();
        let bin = deck.dir.path().join("bin/universe");
        let file = deck.user("1001", Some(STEAM));
        let on_deck = deck.run(&["setup"], &bin, &[("UNIVERSE_DECK", "oled")]);
        assert!(std::fs::read(&file).unwrap().len() > STEAM.len(), "{}{}", text(&on_deck.stdout), text(&on_deck.stderr));
        assert!(text(&on_deck.stdout).contains("Steam user 1001"));

        deck.user("1002", Some(b"not a shortcuts file"));
        deck.user("1003", Some(STEAM));
        deck.steam_runs();
        let blocked = deck.run(&["--json", "setup"], &bin, &[("UNIVERSE_DECK", "oled")]);
        let report: serde_json::Value = serde_json::from_str(&text(&blocked.stdout)).unwrap();
        let said = |needle: &str| report["result"]["steps"].as_array().unwrap().iter().find(|s| s["message"].as_str().unwrap().contains(needle)).cloned();
        assert_eq!(said("Steam is running").expect("it says why nothing was added")["ok"], true, "waiting for Steam to close is not a failure");
        assert_eq!(said("1002").expect("it names the file that did not read")["ok"], false);
    }
}

/// A DualSense's sysfs as hid-playstation lays it out: the event node, its input device (with the pad's address) and the HID device the LEDs hang off.
fn dualsense_sysfs(root: &std::path::Path, uniq: &str) -> std::path::PathBuf {
    let hid = root.join("devices/pci0000:00/0003:054C:0CE6.0001");
    let input = hid.join("input/input7");
    let leds = hid.join("leds/input7:rgb:indicator");
    std::fs::create_dir_all(input.join("event7")).unwrap();
    std::fs::create_dir_all(&leds).unwrap();
    std::fs::create_dir_all(root.join("class/input")).unwrap();
    std::os::unix::fs::symlink(input.join("event7"), root.join("class/input/event7")).unwrap();
    std::os::unix::fs::symlink(&input, input.join("event7/device")).unwrap();
    std::os::unix::fs::symlink(&hid, input.join("device")).unwrap();
    std::fs::write(input.join("uniq"), format!("{uniq}\n")).unwrap();
    for (file, value) in [("multi_intensity", "0 0 255"), ("brightness", "255"), ("multi_index", "red green blue")] {
        std::fs::write(leds.join(file), value).unwrap();
    }
    leds
}

#[test]
fn a_pads_light_is_set_through_its_led_files_and_kept_under_its_address() {
    let dir = tempfile::tempdir().unwrap();
    let sys = dir.path().join("sys");
    let leds = dualsense_sysfs(&sys, "AA:BB:CC:00:11:22");
    let env = [("UNIVERSE_SYSFS_DIR", sys.to_str().unwrap())];
    let read = |f: &str| std::fs::read_to_string(leds.join(f)).unwrap();
    let config = || std::fs::read_to_string(dir.path().join("config/config.toml")).unwrap_or_default();

    let out = universe(&dir, &["controller", "light", "event7", "pink", "--brightness", "60", "--json"], &env);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!((read("multi_intensity").as_str(), read("brightness").as_str()), ("255 0 128", "153"));
    let saved: toml::Value = toml::from_str(&config()).unwrap();
    assert_eq!(saved["controller"]["light"]["aa-bb-cc-00-11-22"].as_str(), Some("ff0080/60"), "kept by the pad's address, so a replug finds it");

    let out = universe(&dir, &["controller", "light", "event7", "#102030"], &env);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(read("multi_intensity"), "16 32 48");
    assert!(config().contains("102030/100"), "{}", config());

    for (args, why) in [(vec!["event7", "mauve"], "a colour that is no colour"), (vec!["event9", "red"], "a pad with no light")] {
        let before = config();
        let out = universe(&dir, &[&["controller", "light"], args.as_slice()].concat(), &env);
        assert!(!out.status.success(), "{why}");
        assert_eq!(config(), before, "{why}: nothing kept");
    }

    let out = universe(&dir, &["controller", "light", "event7", "default"], &env);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(!config().contains("aa-bb-cc"), "the choice is forgotten: {}", config());

    std::fs::set_permissions(leds.join("multi_intensity"), std::os::unix::fs::PermissionsExt::from_mode(0o444)).unwrap();
    let out = universe(&dir, &["controller", "light", "event7", "red"], &env);
    if !rustix::process::geteuid().is_root() {
        assert!(!out.status.success() && text(&out.stderr).contains("udev"), "a light the user may not write says so: {}", text(&out.stderr));
        assert!(!config().contains("aa-bb-cc"), "and keeps nothing");
    }
}

#[test]
fn a_games_search_link_opens_in_whichever_browser_the_session_has() {
    let dir = no_desktop();
    add_game(&dir, "Hades II");
    let links: serde_json::Value = serde_json::from_slice(&universe(&dir, &["links", "hades", "--json"], &[]).stdout).unwrap();
    let ids: Vec<_> = links.as_array().unwrap().iter().map(|l| l["id"].as_str().unwrap()).collect();
    assert_eq!(ids, ["igdb", "steamgriddb", "protondb", "pcgamingwiki", "lutris", "howlongtobeat"]);
    assert_eq!(links[2]["url"], "https://www.protondb.com/search?q=Hades%20II");

    let seen = dir.path().join("seen");
    let bin = dir.path().join("bin");
    shim(&bin, "steam", &format!("echo steam \"$@\" >> {}\n", seen.display()));
    let path = shim(&bin, "xdg-open", &format!("echo xdg-open \"$@\" >> {}\n", seen.display()));
    let open = |env: &[(&str, &str)]| {
        let mut all = vec![("PATH", path.as_str()), ("WAYLAND_DISPLAY", "wayland-test"), NO_BUS];
        all.extend_from_slice(env);
        let out = universe(&dir, &["links", "hades", "protondb", "--json"], &all);
        serde_json::from_slice::<serde_json::Value>(&out.stdout).unwrap()
    };
    let url = "https://www.protondb.com/search?q=Hades%20II";

    let desktop = open(&[]);
    assert_eq!((&desktop["ok"], &desktop["result"]["via"]), (&true.into(), &"browser".into()));
    let steam = open(&[("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0"), ("SteamGameId", "1234")]);
    assert_eq!((&steam["ok"], &steam["result"]["via"]), (&true.into(), &"steam".into()));
    assert_eq!(text(&std::fs::read(&seen).unwrap()).lines().collect::<Vec<_>>(), [format!("xdg-open {url}"), format!("steam steam://openurl/{url}")]);

    let own = open(&[("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0"), ("UNIVERSE_OWN_GAMESCOPE", "drm")]);
    assert_eq!((&own["ok"], &own["result"]["via"], &own["result"]["url"]), (&false.into(), &"none".into(), &url.into()), "no browser: the UI shows the link");
    let bare = universe(&dir, &["links", "hades", "protondb", "--json"], &[("PATH", ""), ("WAYLAND_DISPLAY", "wayland-test"), NO_BUS]);
    let bare: serde_json::Value = serde_json::from_slice(&bare.stdout).unwrap();
    assert_eq!(bare["result"]["via"], "none", "a desktop with no xdg-open");
    assert_eq!(lines(&seen), 2, "nothing opened for either");

    let wrong = universe(&dir, &["links", "hades", "nope", "--json"], &[]);
    assert_eq!(wrong.status.code(), Some(1));
}
