import contextlib
import copy
import itertools
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import tomllib
from pathlib import Path
from types import SimpleNamespace

import pytest
from looks import LOOKS
from uitest import scaled

from universe_ui import host

LAUNCHER = Path(sys.executable).with_name("universe-ui")

# What the real gamescope does with the launcher, as far as the host can tell: FAKE_GAMESCOPE picks how the launcher inside
# fares (`up` then exits 7, `quits` with 3 on purpose, `crashes` until FAKE_CRASHES runs, `dies` before it is up, `hangs`,
# `orphans` dies first and leaves the launcher inside to quit with 0).
GAMESCOPE = r"""#!/usr/bin/env bash
[ "$FAKE_GAMESCOPE" = hangs ] && exec sleep 30
log="$FAKE_GAMESCOPE_LOG"
echo "${UNIVERSE_SESSION:-0} $UNIVERSE_OWN_GAMESCOPE ${WAYLAND_DISPLAY:--} ${DISPLAY:--} ${XDG_CURRENT_DESKTOP:--}" >> "$log/gamescopes"
while [ "$1" != -- ]; do shift; done; shift
# Its CAP_SYS_NICE wrapper runs secure: the launcher starts without these.
unset LD_LIBRARY_PATH PYTHONPATH TMPDIR TZDIR
wrapper=(); while [ "$1" != "$FAKE_LAUNCHER" ]; do wrapper+=("$1"); shift; done
shift
echo "$*" >> "$log/launchers"
"${wrapper[@]}" sh -c 'echo "${LD_LIBRARY_PATH:--} ${PYTHONPATH:--} ${TMPDIR:--} ${TZDIR:--}"' >> "$log/libraries"
case "$FAKE_GAMESCOPE" in
  up) touch "$UNIVERSE_HOST_READY"; exit 7;;
  quits) touch "$UNIVERSE_HOST_READY"; echo 3 > "$UNIVERSE_HOST_DONE"; exit 0;;
  crashes) touch "$UNIVERSE_HOST_READY"
    [ "$(wc -l < "$log/launchers")" -gt "${FAKE_CRASHES:-99}" ] && echo 0 > "$UNIVERSE_HOST_DONE"; exit 0;;
  dies) exit 1;;
  orphans) sh -c 'echo $$ > "$UNIVERSE_HOST_READY"; sleep 0.5; echo 0 > "$UNIVERSE_HOST_DONE"' & sleep 0.2; exit 137;;
esac
"""


@pytest.fixture
def gamescope(tmp_path):
    """`run(mode, *argv, **env)` starts the real universe-ui on a sealed profile with the fake gamescope first on PATH."""
    bindir = tmp_path / "bin"
    bindir.mkdir()
    (bindir / "gamescope").write_text(GAMESCOPE)
    (bindir / "gamescope").chmod(0o755)
    env = {k: v for k, v in os.environ.items() if k not in ("WAYLAND_DISPLAY", "DISPLAY", "XDG_CURRENT_DESKTOP", "GAMESCOPE_WAYLAND_DISPLAY")}
    env.update(
        PATH=f"{bindir}{os.pathsep}{env['PATH']}",
        HOME=str(tmp_path),
        XDG_RUNTIME_DIR=str(tmp_path),
        QT_QPA_PLATFORM="offscreen",
        FAKE_GAMESCOPE_LOG=str(tmp_path),
        FAKE_LAUNCHER=str(LAUNCHER),
        LD_LIBRARY_PATH="/nix/store/pipewire/lib",
        TMPDIR=str(tmp_path),
        TZDIR="/etc/zoneinfo",
        **{f"UNIVERSE_{kind.upper()}_HOME": str(tmp_path / kind) for kind in ("data", "config", "state", "cache")},
    )

    def lines(name):
        path = tmp_path / name
        lines = path.read_text().splitlines() if path.exists() else []
        path.unlink(missing_ok=True)
        return lines

    def run(mode, *argv, **extra):
        done = subprocess.run(
            [str(LAUNCHER), *argv], env={**env, "FAKE_GAMESCOPE": mode, **extra}, capture_output=True, text=True, timeout=scaled(30), check=False
        )
        gamescopes = [dict(zip(("session", "own", "wayland", "x11", "desktop"), row.split(), strict=True)) for row in lines("gamescopes")]
        return SimpleNamespace(
            code=done.returncode, stderr=done.stderr, gamescopes=gamescopes, launchers=[row.split() for row in lines("launchers")], libraries=lines("libraries")
        )

    if not LAUNCHER.exists():
        pytest.skip("needs the installed universe-ui")
    run.env, run.command = env, [str(bindir / "gamescope")]
    return run


@pytest.mark.slow
def test_fullscreen_hands_the_screen_to_gamescope_or_falls_back_to_the_desktop(gamescope):
    run = gamescope("up", "--theme", "switch2", WAYLAND_DISPLAY="wayland-0")
    assert run.code == 7, "quitting gamescope after the launcher came up quits, not a restart on the desktop"
    assert run.launchers == [["--theme", "switch2"]] and run.gamescopes[0]["own"] == "nested", "a window on the desktop, told apart from Steam's"
    env = gamescope.env
    assert run.libraries == [f"/nix/store/pipewire/lib {env.get('PYTHONPATH') or '-'} {env['TMPDIR']} /etc/zoneinfo"], (
        "the launcher inside gets back what the secure wrapper dropped: pipewire's libraries, Qt's Python path, the temp dir, the time zones"
    )
    run = gamescope("quits")
    assert run.code == 3, "gamescope exits 0 whatever the launcher quit with"
    run = gamescope("orphans")
    assert run.code == 0, "a gamescope that crashed is waited past, for the launcher inside to say how it left"
    assert run.gamescopes[0]["own"] == "drm" and run.gamescopes[0]["session"] == "0", "straight on the screen, yet no session"
    run = gamescope("dies", "--quit-after", "100")
    assert (run.code, len(run.gamescopes)) == (0, 1), "the launcher opened on the desktop and quit there"
    assert "QThread" not in run.stderr, "a quit before the pad thread is up stops it: " + run.stderr


def test_a_session_takes_the_screen_restarts_a_dead_launcher_without_the_intro_and_ends_a_crash_loop(gamescope):
    desktop = {"WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"}
    run = gamescope("crashes", "--session", FAKE_CRASHES="2", **desktop)
    assert run.code == 0
    assert run.launchers == [["--session"], ["--session", "--no-boot"], ["--session", "--no-boot"]]
    assert {tuple(g.values()) for g in run.gamescopes} == {("1", "drm", "-", "-", "Universe")}, (
        "gamescope drives the screen itself, even from inside a desktop, and the desktop detection inside finds none"
    )
    run = gamescope("crashes", "--session")
    assert (run.code, len(run.launchers)) == (1, host.SHORT_RUNS), "a launcher that keeps dying at once ends the session"
    run = gamescope("dies", "--session")
    assert (run.code, len(run.gamescopes)) == (1, 1), "no desktop to fall back to: the display manager shows its greeter again"
    assert subprocess.run([str(LAUNCHER), "--session", "--windowed"], capture_output=True, check=False).returncode == 2


@pytest.mark.slow
def test_a_core_that_will_not_open_holds_a_page_that_retries_starts_on_the_defaults_or_quits_on_the_pad(gamescope, tmp_path):
    env = gamescope.env
    game = tmp_path / "game.sh"
    game.write_text("#!/bin/sh\n")
    game.chmod(0o755)
    subprocess.run([os.environ["UNIVERSE_BIN"], "add", "--runner", "linux", str(game)], env=env, check=True, capture_output=True)
    Path(env["UNIVERSE_STATE_HOME"]).mkdir(exist_ok=True)
    Path(env["UNIVERSE_STATE_HOME"], "onboarded").touch()
    config = Path(env["UNIVERSE_CONFIG_HOME"]) / "config.toml"
    config.parent.mkdir(exist_ok=True)
    config.write_text("not toml [")

    run = gamescope("quits", "--session")
    assert (run.code, len(run.launchers)) == (3, 1), "gamescope comes up to show the page, on the defaults: " + run.stderr

    ways_out = itertools.cycle(("Pad:B", "Pad:Down Pad:Down Pad:A", "Pad:Right Pad:Right Pad:A"))
    for look, keys in zip(LOOKS, ways_out, strict=False):
        left = tmp_path / f"left-{look}"
        run = gamescope("up", "--windowed", "--theme", look, "--key-delay", "300", "--keys", keys, **{host.DONE_ENV: str(left)})
        assert run.code == 0 and "Traceback" not in run.stderr, run.stderr
        assert left.read_text() == "0", "a plain end to run_session, no crash"

    up, done, shot = tmp_path / "up", tmp_path / "done", tmp_path / "failed.png"
    keys = f"A Shot:{shot} Await A Ready Mark:home Quit"
    argv = [str(LAUNCHER), "--windowed", "--no-gamepad", "--key-delay", "300", "--key-gap", "50", "--keys", keys]
    ui = subprocess.Popen(argv, env={**env, host.READY_ENV: str(up), host.DONE_ENV: str(done)}, stdin=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        deadline = time.monotonic() + scaled(30)
        while not shot.exists() and ui.poll() is None and time.monotonic() < deadline:
            time.sleep(0.02)
        assert up.exists() and shot.exists(), "the page is on screen, and gamescope told so"
        config.write_text("")
        _, stderr = ui.communicate("\n", timeout=scaled(30))
    finally:
        ui.kill()
    assert ui.returncode == 0 and "mark home" in stderr and "Traceback" not in stderr, stderr
    reasons = [line for line in stderr.splitlines() if "the core did not open" in line]
    assert len(reasons) == 2, "A on the file still broken stays on the page"
    assert all("config.toml" in line for line in reasons), "the reason names the file: " + stderr
    assert done.read_text() == "0", "the script carried over to the home page ended it"

    broken = b'[launch]\nhdr = "maybe" # mine\n\xff'
    config.write_bytes(broken)
    keys = "Right A Ready Mark:home Quit"
    run = gamescope("up", "--windowed", "--no-gamepad", "--key-delay", "300", "--key-gap", "50", "--keys", keys, **{host.DONE_ENV: str(done)})
    assert run.code == 0 and "mark home" in run.stderr and "Traceback" not in run.stderr, run.stderr
    kept = list(config.parent.glob("config.toml.broken-*"))
    assert [k.read_bytes() for k in kept] == [broken], "the broken file kept byte for byte beside the new one"
    assert f"kept as {kept[0]}" in run.stderr, "the page says where it is: " + run.stderr
    assert "config.toml" in next(line for line in run.stderr.splitlines() if "the core did not open" in line), "a file that is no text is named too"
    assert tomllib.loads(config.read_text()) == {"schema": 2}, "the new file holds the defaults"


def test_a_gamescope_that_shows_nothing_is_stopped(gamescope, monkeypatch):
    monkeypatch.setenv("XDG_RUNTIME_DIR", gamescope.env["XDG_RUNTIME_DIR"])
    monkeypatch.setenv("FAKE_GAMESCOPE", "hangs")
    assert host.run_in_gamescope(gamescope.command, [], ready_s=0.1) is None, "the launcher opens on the desktop instead"
    assert host.run_session(gamescope.command, [], ready_s=0.1) == 1


@pytest.mark.slow
def test_a_lost_display_stops_the_paused_game_and_ends_the_launcher_with_0(gamescope, user_systemd, tmp_path):
    import dbus

    if not shutil.which("Xvfb"):
        pytest.skip("needs Xvfb")
    done = tmp_path / "done"
    game = tmp_path / "game.sh"
    game.write_text("#!/bin/sh\nexec sleep 600\n")
    game.chmod(0o755)
    bus = os.environ["DBUS_SESSION_BUS_ADDRESS"]
    env = {**gamescope.env, "DBUS_SESSION_BUS_ADDRESS": bus, "QT_QPA_PLATFORM": "xcb", host.DONE_ENV: str(done)}
    added = subprocess.run([os.environ["UNIVERSE_BIN"], "--json", "add", "--runner", "linux", str(game)], env=env, check=True, capture_output=True, text=True)
    ident = json.loads(added.stdout)["result"]["id"]
    Path(env["UNIVERSE_STATE_HOME"]).mkdir(exist_ok=True)
    Path(env["UNIVERSE_STATE_HOME"], "onboarded").touch()
    Path(env["UNIVERSE_CONFIG_HOME"]).mkdir(exist_ok=True)
    Path(env["UNIVERSE_CONFIG_HOME"], "config.toml").write_text("schema = 2\n[launch]\ngamescope = false\n")
    server = subprocess.Popen(["Xvfb", "-displayfd", "1", "-nolisten", "tcp"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    env["DISPLAY"] = ":" + server.stdout.readline().decode().strip()
    keys = f"Ready Expect:{ident} Return"
    with open(tmp_path / "ui.log", "w") as log:
        ui = subprocess.Popen([str(LAUNCHER), "--windowed", "--no-gamepad", "--key-delay", "0", "--keys", keys], env=env, stderr=log)

    def game_started():
        lines = map(json.loads, user_systemd.read_text().splitlines()) if user_systemd.exists() else []
        return next((e for e in lines if e["unit"].startswith("universe-game-") and e.get("pid")), None)

    pid = None
    try:
        try:
            deadline = time.monotonic() + scaled(20)
            while (started := game_started()) is None and ui.poll() is None and time.monotonic() < deadline:
                time.sleep(0.02)
            assert started, "the game runs: " + (tmp_path / "ui.log").read_text()
            unit, pid = started["unit"], started["pid"]
            manager = dbus.bus.BusConnection(bus).get_object("org.freedesktop.systemd1", "/org/freedesktop/systemd1")
            manager.FreezeUnit(unit, dbus_interface="org.freedesktop.systemd1.Manager")
        finally:
            server.kill()
            server.wait()
        assert ui.wait(timeout=scaled(20)) == 0, (tmp_path / "ui.log").read_text()
    finally:
        ui.kill()
        ui.wait()
        if pid is not None:
            with contextlib.suppress(ProcessLookupError):
                os.kill(pid, signal.SIGKILL)
    lines = map(json.loads, user_systemd.read_text().splitlines())
    events = [{k: e[k] for k in ("frozen", "stop", "stop_post") if k in e} for e in lines if e["unit"] == unit]
    assert [e["frozen"] for e in events if "frozen" in e] == [True, False], f"thawed on the way out: {events}"
    assert "stop_post" in events[-1] and not any("stop" in e for e in events), f"stopped, not dropped as a frozen unit's stop: {events}"
    assert not Path(f"/proc/{pid}").exists(), "the game is gone"
    assert done.read_text() == "0", "the launcher says it left on purpose, with 0"


WEDGE = """
import os, subprocess, sys
sys.argv[0] = {relaunch!r}
from universe_ui import host
from PySide6.QtCore import QCoreApplication, QSocketNotifier, QThread, QTimer
host.restart_when_wedged(["--theme", "switch2"])
app = QCoreApplication([])
child = subprocess.Popen(["sleep", "30"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print("child", child.pid, flush=True)
reader, writer = os.pipe()
notifier = QSocketNotifier(reader, QSocketNotifier.Type.Read)

class Stale(QThread):
    def run(self):
        notifier.setEnabled(False)
        os.close(reader)

stale = Stale()
QTimer.singleShot(0, stale.start)
# The app's loop wakes for every frame; an idle one would see the dead socket again only at the next timer.
tick = QTimer()
tick.start(20)
QTimer.singleShot(5000, lambda: (print("still here", flush=True), app.quit()))
app.exec()
"""


def run_script(tmp_path, script, restarts=0):
    relaunch = tmp_path / "universe-ui"
    relaunch.write_text('#!/bin/sh\necho "relaunched $$ $* $UNIVERSE_UI_RESTARTS"\n')
    relaunch.chmod(0o755)
    env = {**os.environ, "QT_QPA_PLATFORM": "offscreen", "PYTHONPATH": os.pathsep.join(sys.path), host.RESTARTS_ENV: str(restarts)}
    proc = subprocess.Popen([sys.executable, "-c", script.format(relaunch=str(relaunch))], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    out, err = proc.communicate(timeout=scaled(20))
    return SimpleNamespace(pid=proc.pid, code=proc.returncode, out=out, err=err, child=int(out.split()[out.split().index("child") + 1]))


def test_a_loop_wedged_on_a_dead_notifier_restarts_in_place_until_it_keeps_wedging(tmp_path):
    run = run_script(tmp_path, WEDGE)
    assert run.out.rstrip().endswith(f"relaunched {run.pid} --theme switch2 1"), (
        "the same process, the same arguments, one restart counted\n" + run.out + run.err
    )
    assert "Socket notifiers cannot be enabled or disabled from another thread" in run.err and "libQt6Core" in run.err, (
        "the thread that left the notifier behind is logged with its native stack"
    )
    assert not Path(f"/proc/{run.child}").exists(), "the old image's children are killed and reaped, not left as zombies of the new one"
    run = run_script(tmp_path, WEDGE, restarts=host.MAX_RESTARTS)
    os.kill(run.child, 9)
    assert run.code == 1 and "relaunched" not in run.out, run.out + run.err


def test_a_dead_socket_its_notifier_still_owns_is_no_wedge(tmp_path):
    healed = WEDGE.replace("QTimer.singleShot(0, stale.start)", "QTimer.singleShot(0, lambda: os.close(reader))").replace("5000", "500")
    run = run_script(tmp_path, healed)
    os.kill(run.child, 9)
    assert run.err.count("QSocketNotifier: Invalid socket") == 1 and "still here" in run.out and "relaunched" not in run.out, (
        "Qt disables it on the owning thread and the loop carries on\n" + run.out + run.err
    )


# Once home shows its games, a slot raises once, then the look quits as Home › Quit does (Qt.quit) or as the window's close button does.
# "failure": the core fails first, and its page retries after a slot raised there.
QUIT = """
import sys
import weakref
import shiboken6
from PySide6.QtCore import QTimer
from PySide6.QtQml import qmlEngine
from universe_ui import host
from universe_ui.models import HeadedGames

shown = host.size_window
build = host.build_client
made = []
pages = []
init = HeadedGames.__init__

def build_client(args):
    if {route!r} == "failure" and not pages:
        raise RuntimeError("the core would not open")
    return build(args)

host.build_client = build_client

def recorded(self, parent=None):
    init(self, parent)
    made.append(weakref.ref(self))

HeadedGames.__init__ = recorded

def raise_once():
    raise RuntimeError("a slot raised")

def size_window(window, size):
    if {route!r} == "failure" and not pages:
        pages.append(window)
        QTimer.singleShot(0, raise_once)
        QTimer.singleShot(50, qmlEngine(window).rootContext().contextProperty("failure").retry)
        return shown(window, size)

    def quit():
        print("quitting", flush=True)
        window.close() if {route!r} == "close" else qmlEngine(window).quit.emit()

    def once_home_is_up():
        if any(m() is not None and m().rowCount() for m in made):
            poll.stop()
            print("page left" if any(shiboken6.isValid(p) for p in pages) else "page gone", flush=True)
            QTimer.singleShot(0, raise_once)
            QTimer.singleShot(50, quit)

    poll = QTimer(window)
    poll.timeout.connect(once_home_is_up)
    poll.start(20)
    return shown(window, size)

host.size_window = size_window
code = host.run()
print("live" if any(m() is not None and shiboken6.isValid(m()) for m in made) else "torn down", flush=True)
sys.exit(code)
"""


@pytest.mark.slow
@pytest.mark.parametrize("route", ["quit", "close", "failure"])
@pytest.mark.parametrize("name", LOOKS)
def test_a_quit_after_a_slot_raised_tears_the_look_down_before_the_app(name, route, tmp_path, fixture_art):
    env = {**os.environ, "QT_QPA_PLATFORM": "offscreen", "PIPEWIRE_REMOTE": "/nonexistent", "PYTHONPATH": os.pathsep.join(sys.path), "HOME": str(tmp_path)}
    argv = ["--fake", "--no-gamepad", "--no-boot", "--theme", name, "--size", "1280x720", "--quit-after", "30000"]
    run = subprocess.run([sys.executable, "-c", QUIT.format(route=route), *argv], env=env, capture_output=True, text=True, timeout=scaled(60), check=False)
    assert "quitting" in run.stdout, "home came up with its games before the quit: " + run.stderr
    assert "page gone" in run.stdout, "the failure page is gone once Home is up"
    assert "torn down" in run.stdout, "the look is gone once the launcher returns, not left to the interpreter's exit"
    assert run.returncode == 0, "a clean exit, no core dump: " + run.stderr
    assert run.stderr.count("Traceback") == (3 if route == "failure" else 1) and not re.search(r"\.qml:\d+|libpyside", run.stderr), (
        "the raised slot pins the launcher's frame, yet no binding of the look runs on a deleted model at exit: " + run.stderr
    )


PAD = """
import sys
from PySide6.QtCore import QTimer
from PySide6.QtQml import qmlEngine
from universe_ui import host

shown = host.size_window

def size_window(window, size):
    def report():
        controller = qmlEngine(window).rootContext().contextProperty("api").screens.controller
        print("pad", controller.connected, controller.family, flush=True)
        window.close()

    QTimer.singleShot(0, report)
    return shown(window, size)

host.size_window = size_window
sys.exit(host.run())
"""


@pytest.mark.slow
def test_a_named_fake_pad_is_connected_with_no_gamepad_read(tmp_path, fixture_art):
    env = {
        **os.environ,
        "QT_QPA_PLATFORM": "offscreen",
        "PIPEWIRE_REMOTE": "/nonexistent",
        "PYTHONPATH": os.pathsep.join(sys.path),
        "HOME": str(tmp_path),
        "UNIVERSE_FAKE_PAD": "dualsense",
    }
    argv = ["--fake", "--no-gamepad", "--no-boot", "--size", "1280x720", "--quit-after", "30000"]
    run = subprocess.run([sys.executable, "-c", PAD, *argv], env=env, capture_output=True, text=True, timeout=scaled(60), check=False)
    assert "pad True dualsense" in run.stdout, run.stderr


@pytest.mark.parametrize(
    ("argv", "session", "steam", "restarts", "wanted"),
    [
        ([], None, False, 0, True),
        (["--windowed"], None, False, 0, False),
        (["--size", "1280x800"], None, False, 0, False),
        (["--fake"], None, False, 0, False),
        (["--keys", "Right"], None, False, 0, False),
        ([], {"id": "control"}, False, 0, False),
        ([], None, True, 0, False),
        ([], None, False, 1, False),
        (["--windowed", "--fake", "--boot"], None, False, 0, True),
        (["--no-boot"], None, False, 0, False),
    ],
    ids=["fullscreen", "windowed", "size", "fake", "keys", "session", "steam", "relaunch", "forced", "off"],
)
def test_only_a_plain_fullscreen_start_opens_on_the_intro(argv, session, steam, restarts, wanted):
    client = SimpleNamespace(currentSession=session, underSteam=steam)
    assert host.boot_wanted(host.parse_args(argv), client, restarts) is wanted


def test_the_overlay_joins_the_display_splash_records_for_the_games_gamescope(tmp_path, monkeypatch):
    # Set, not deleted: monkeypatch restores only what it recorded, and join_display writes these.
    for var, value in {"DISPLAY": ":0", "WAYLAND_DISPLAY": "wayland-0", "GAMESCOPE_WAYLAND_DISPLAY": ""}.items():
        monkeypatch.setenv(var, value)
    record = tmp_path / "display-20261025-120000"
    assert not host.join_display(record, wait_s=0.05), "no record: gamescope never came up, and the overlay stays out"
    assert os.environ["DISPLAY"] == ":0"

    def splash_writes():
        tmp = record.with_suffix(".tmp")
        tmp.write_text("DISPLAY=:2\nGAMESCOPE_WAYLAND_DISPLAY=gamescope-1\n")
        tmp.rename(record)

    threading.Timer(0.1, splash_writes).start()
    assert host.join_display(record, wait_s=2), "it waits for splash, written as splash.rs writes it"
    assert (os.environ["DISPLAY"], os.environ["GAMESCOPE_WAYLAND_DISPLAY"], os.environ.get("WAYLAND_DISPLAY")) == (":2", "gamescope-1", None)
    assert host.parse_args(["--overlay", str(record)]).fullscreen is False, "the game's gamescope is the screen: no gamescope of its own"


@pytest.mark.slow
@pytest.mark.speed
def test_a_thousand_game_library_opens_on_home_within_its_budget(tmp_path, fixture_art, speed_limit):
    from universe_ui.fake_core import FIXTURE
    from universe_ui.fixtures.art import SLOTS

    painted = Path(os.environ["XDG_CACHE_HOME"]) / "universe" / "fake-art"
    art = tmp_path / "cache" / "universe" / "fake-art"
    art.mkdir(parents=True)
    for f in painted.iterdir():
        os.link(f, art / f.name)
    library = json.loads(Path(FIXTURE).read_text())
    shown = [g for g in library["games"] if not g.get("hidden")]
    # The fixture's own games keep their ids, and with them their sessions and journal; the rest share their art.
    games = [*library["games"]]
    for n in range(len(games), 1000):
        template = shown[n % len(shown)]
        ident = f"{template['id']}-{n}"
        games.append({**copy.deepcopy(template), "id": ident, "title": f"{template['title']} {n}", "favorite": False})
        for name in [f"-{slot}.png" for slot in SLOTS if slot != "screenshot"] + ["-screenshot1.png", "-screenshot2.png"]:
            os.link(painted / f"{template['id']}{name}", art / f"{ident}{name}")
    (tmp_path / "library.json").write_text(json.dumps({**library, "games": games}))
    env = {
        **os.environ,
        "QT_QPA_PLATFORM": "offscreen",
        "PYTHONPATH": os.pathsep.join(sys.path),
        "HOME": str(tmp_path),
        "UNIVERSE_CACHE_HOME": str(tmp_path / "cache"),
        "UNIVERSE_FAKE_LIBRARY": str(tmp_path / "library.json"),
    }
    argv = ["--fake", "--no-gamepad", "--size", "1280x720", "--key-delay", "0", "--key-gap", "10", "--keys", "Ready Mark:home Quit", "--quit-after", "60000"]
    started = time.time()
    run = subprocess.run(
        [sys.executable, "-c", "from universe_ui import host; host.main()", *argv], env=env, capture_output=True, text=True, timeout=scaled(90), check=False
    )
    marks = [line.split()[-1] for line in run.stderr.splitlines() if line.startswith("universe.gamepad: mark home ")]
    assert run.returncode == 0 and marks, run.stderr
    took = float(marks[0]) - started
    assert took < speed_limit(5, 15), f"home took {took:.2f} s"


@pytest.mark.slow
@pytest.mark.parametrize("sealed", [True, False])
def test_the_ui_keeps_qts_cache_in_the_profile_when_one_is_set(tmp_path, fixture_art, sealed):
    outside = {name: tmp_path / name for name in ("xdg-cache", "xdg-data", "xdg-state", "xdg-config")}
    for path in [*outside.values(), tmp_path / "home" / ".cache", tmp_path / "profile-cache" / "universe"]:
        path.mkdir(parents=True, exist_ok=True)
    painted = Path(os.environ["XDG_CACHE_HOME"]) / "universe" / "fake-art"
    shutil.copytree(painted, (tmp_path / "profile-cache" if sealed else outside["xdg-cache"]) / "universe" / "fake-art", dirs_exist_ok=True)
    env = {
        **{k: v for k, v in os.environ.items() if not k.startswith("UNIVERSE_") or k.startswith("UNIVERSE_TEST_")},
        "QT_QPA_PLATFORM": "offscreen",
        "PYTHONPATH": os.pathsep.join(sys.path),
        "HOME": str(tmp_path / "home"),
        "XDG_CACHE_HOME": str(outside["xdg-cache"]),
        "XDG_DATA_HOME": str(outside["xdg-data"]),
        "XDG_STATE_HOME": str(outside["xdg-state"]),
        "XDG_CONFIG_HOME": str(outside["xdg-config"]),
    }
    if sealed:
        env["UNIVERSE_CACHE_HOME"] = str(tmp_path / "profile-cache")
    argv = ["--fake", "--no-gamepad", "--size", "1280x720", "--key-delay", "0", "--keys", "Ready Quit", "--quit-after", "60000"]
    run = subprocess.run(
        [sys.executable, "-c", "from universe_ui import host; host.main()", *argv], env=env, capture_output=True, text=True, timeout=scaled(90), check=False
    )
    assert run.returncode == 0, run.stderr
    home = tmp_path / "profile-cache" if sealed else outside["xdg-cache"]
    assert any((home / "universe" / "universe-ui" / "qmlcache").iterdir()), "Qt compiled the UI's QML and kept it"
    if sealed:
        # libpulse's cookie is the one file left in the player's config home: the pulse server this process authenticates to reads it there.
        written = [p for p in tmp_path.rglob("*") if p.is_file() and not p.is_relative_to(tmp_path / "profile-cache")]
        stray = [p for p in written if p != outside["xdg-config"] / "pulse" / "cookie"]
        assert not stray, f"the UI wrote outside its profile: {stray}"


def test_a_fixture_palette_is_valid_for_the_hash_byte_that_maps_to_the_last_hue():
    from universe_ui.fixtures.art import _palette

    # sha1("x57") starts with the byte 0xff, which a naive scale to degrees puts at hue 360.
    light, dark = _palette("x57")
    assert light.isValid() and dark.isValid()
