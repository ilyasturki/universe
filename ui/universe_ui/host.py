import argparse
import contextlib
import logging
import os
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from typing import TYPE_CHECKING, NamedTuple, cast

if TYPE_CHECKING:
    from PySide6.QtQuick import QQuickWindow

QML_DIR = Path(__file__).parent / "qml"
READY_ENV = "UNIVERSE_HOST_READY"
# The core's nest::OWN_ENV: the gamescope started here is the launcher's, not Steam's.
OWN_ENV = "UNIVERSE_OWN_GAMESCOPE"
# The core's desktop::HOST_VARS: gamescope sets its own for its children, and the core inside asks the desktop who has the focus.
HOST_VARS = ("XDG_CURRENT_DESKTOP", "XDG_SESSION_TYPE", "DISPLAY", "WAYLAND_DISPLAY")
# A gamescope that fails to start mostly exits at once; one that hangs (NVIDIA) shows nothing at all.
READY_S = 30
# Qt's dispatcher polling a closed fd: its notifier can no longer be unregistered, so the loop spins for good.
DEAD_NOTIFIER = "QSocketNotifier: Invalid socket"
# Logged by the thread that frees a notifier it does not own, just before its fd closes.
OFF_THREAD_NOTIFIER = "Socket notifiers cannot be enabled or disabled from another thread"
# Logged by Qt's xcb plugin just before it exit(1)s.
X_CONNECTION_BROKE = "The X11 connection broke"
RESTARTS_ENV = "UNIVERSE_UI_RESTARTS"
MAX_RESTARTS = 3
# The core's nest::SESSION_ENV: the display manager started this gamescope, so quitting logs out.
SESSION_ENV = "UNIVERSE_SESSION"
# gamescope exits 0 whatever its child did: the launcher inside writes its own code here when it quits on purpose.
DONE_ENV = "UNIVERSE_HOST_DONE"
# As ChimeraOS's gamescope-session: that many runs in a row shorter than SHORT_S end the session.
SHORT_RUNS = 5
SHORT_S = 60
# The launcher's stop of a frozen game on its way out: thaw, the game's SIGTERMs and grace, then the stop job.
LEAVE_S = 30


def parse_args(argv):
    parser = argparse.ArgumentParser(prog="universe-ui", description="Universe game launcher UI")
    parser.add_argument("--fake", action="store_true", help="fixture library, no core")
    parser.add_argument("--fake-launch", action="store_true", help="fake session runs `sleep 2` (implies --fake)")
    parser.add_argument("--windowed", action="store_true", help="a window instead of fullscreen (--size implies it)")
    parser.add_argument("--quit-after", type=int, default=0, metavar="MS", help="quit after MS (0 = never)")
    parser.add_argument("--no-gamepad", action="store_true")
    parser.add_argument("--keys", default="", metavar="LIST", help="key names to post once loaded, e.g. 'Right Right Return' (Wait idles one gap)")
    parser.add_argument("--key-gap", type=int, default=120, metavar="MS")
    parser.add_argument("--key-delay", type=int, default=1200, metavar="MS", help="delay before the first key")
    parser.add_argument("--size", metavar="WxH", help="window size, implies --windowed (default 1920x1080)")
    parser.add_argument("--theme", default="", metavar="ID", help="the look for this run, by its id (universe-ui(1) lists them)")
    parser.add_argument(
        "--boot", action=argparse.BooleanOptionalAction, default=None, help="open on the startup animation, or not (default: fullscreen starts only)"
    )
    parser.add_argument("--session", action="store_true", help="the display manager's session: gamescope on the whole screen, quitting logs out")
    parser.add_argument(
        "--overlay", default="", metavar="FILE", help="the dock alone over a game in its own gamescope, whose display `universe splash` writes to FILE"
    )
    args = parser.parse_args(argv)
    if args.session and (args.windowed or args.size):
        parser.error("--session takes the whole screen: no --windowed or --size")
    if args.overlay and (args.session or args.windowed or args.size):
        parser.error("--overlay covers the game's own screen: no --session, --windowed or --size")
    args.fake = args.fake or args.fake_launch
    args.notice = ""
    args.fullscreen = not (args.windowed or args.size or args.overlay)
    args.size = args.size or "1920x1080"
    return args


def build_client(args):
    from .universe_client import CoreClient

    if args.fake:
        from .fake_core import FIXTURE, FakeCore

        return CoreClient(FakeCore(fixture=Path(os.environ.get("UNIVERSE_FAKE_LIBRARY") or FIXTURE), fake_launch=args.fake_launch))
    import universe_core

    return CoreClient(universe_core.Core())


def size_window(window, size):
    try:
        w, h = (int(v) for v in size.lower().split("x"))
        window.setWidth(w)
        window.setHeight(h)
    except ValueError:
        pass


def failure_screen(app, args, error):
    """The core's failure on screen until it opens; its client, or None when the player leaves."""
    import shiboken6
    from PySide6.QtCore import QTimer, QUrl
    from PySide6.QtQml import QQmlApplicationEngine

    from .failure import Failure, map_saved_pads
    from .gamepad import GamepadThread, KeyScript

    core = None
    if not args.fake:
        with contextlib.suppress(ImportError):
            import universe_core as core
    offers = {"broken": core.config_broken, "defaults": core.start_on_defaults} if core else {}
    failure = Failure(error, lambda: build_client(args), session=args.session, fullscreen=args.fullscreen, **offers)
    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("failure", failure)
    engine.load(QUrl.fromLocalFile(str(QML_DIR / "failure.qml")))
    if not engine.rootObjects():
        print("universe-ui: failure.qml failed to load", file=sys.stderr)
        return None
    window = cast("QQuickWindow", engine.rootObjects()[0])
    mark_ready()
    if not args.fullscreen:
        size_window(window, args.size)
    window.requestActivate()
    quit_on_signals(app)
    gamepad = None if args.no_gamepad else GamepadThread(app)
    if gamepad is not None:
        if core:
            map_saved_pads(gamepad, core.controller_unopened)
        gamepad.start()
    script = None
    if args.keys:
        script = KeyScript(args.keys, args.key_gap, window, gamepad=gamepad, parent=app)
        script.start(args.key_delay)
    if args.quit_after > 0:
        QTimer.singleShot(args.quit_after, failure, app.quit)

    app.exec()
    # As in run(): a slot that raised pins this frame, and the page would stay on screen over Home.
    shiboken6.delete(engine)
    if gamepad is not None:
        gamepad.stop()
    if script is not None:
        args.keys = script.stop()
    if failure.client is not None and failure.kept:
        args.notice = f"Started with default settings. Your old settings are in {Path(failure.kept).name}, next to the new file."
    return failure.client


# A session chain that covers the start itself passes --no-boot; a forced --boot still yields to Settings › Themes.
def boot_wanted(args, client, restarts=0):
    if args.boot is not None:
        return args.boot
    return args.fullscreen and not args.fake and not args.keys and not restarts and not client.currentSession and not client.underSteam


def quit_on_signals(app, on_signal=None):
    from PySide6.QtCore import QSocketNotifier

    on_signal = on_signal or app.quit
    # Python runs a handler only between bytecodes: the wakeup fd makes Qt call into Python at once.
    reader, writer = socket.socketpair()
    reader.setblocking(False)
    writer.setblocking(False)
    signal.set_wakeup_fd(writer.fileno())
    notifier = QSocketNotifier(reader.fileno(), QSocketNotifier.Type.Read, app)
    notifier.setProperty("sockets", (reader, writer))

    def drain():
        with contextlib.suppress(OSError):
            reader.recv(64)

    notifier.activated.connect(drain)
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, lambda signum, frame: on_signal())
    return notifier


_io_error_handlers = []
_leaving = threading.Lock()
_before_leaving = []


def before_leaving_with_the_display(fn):
    _before_leaving.append(fn)


def leave_with_the_display():
    """Out with 0 from whichever thread lost the display first, once `before_leaving_with_the_display`'s have run; the others wait for it."""
    if not _leaving.acquire(blocking=False):
        threading.Event().wait()
    log = logging.getLogger("universe.host")
    log.info("the X display went away: quitting")
    # A session's gamescope that died is started again.
    if not os.environ.get(SESSION_ENV):
        mark_done(0)
    for fn in _before_leaving:
        try:
            fn()
        except Exception:
            log.exception("on the way out")
    with contextlib.suppress(OSError, ValueError):
        sys.stderr.flush()
    os._exit(0)


def exit_with_the_display():
    import ctypes

    if _io_error_handlers:
        return

    def gone(display):
        leave_with_the_display()
        return 0

    # Xlib's default exits from whichever thread hit the error, the render thread's included, racing Qt's own shutdown into a heap corruption.
    _io_error_handlers.append(ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p)(gone))
    ctypes.CDLL("libX11.so.6").XSetIOErrorHandler(_io_error_handlers[0])


_message_handlers = []


def restart_when_wedged(argv):
    from PySide6.QtCore import qFormatLogMessage, qInstallMessageHandler

    if _message_handlers:
        return

    dead = {}

    # A notifier its thread still owns is disabled on the first warning: only a repeat is a wedge.
    def handle(mode, context, message):
        with contextlib.suppress(OSError, ValueError):
            sys.stderr.write(qFormatLogMessage(mode, context, message) + "\n")
        if message.startswith(DEAD_NOTIFIER):
            dead[message] = dead.get(message, 0) + 1
            if dead[message] > 1:
                relaunch(argv)
        elif OFF_THREAD_NOTIFIER in message:
            print_native_stack()
        elif message.startswith(X_CONNECTION_BROKE):
            leave_with_the_display()

    _message_handlers.append(handle)
    qInstallMessageHandler(handle)


def print_native_stack():
    import ctypes

    sys.stderr.flush()
    libc = ctypes.CDLL(None)
    frames = (ctypes.c_void_p * 64)()
    libc.backtrace_symbols_fd(frames, libc.backtrace(frames, 64), sys.stderr.fileno())


def relaunch(argv):
    log = logging.getLogger("universe.host")
    try:
        restarts = int(os.environ.get(RESTARTS_ENV) or 0)
        if restarts < MAX_RESTARTS:
            log.error("event loop wedged on a dead socket notifier: restarting in place")
            os.environ[RESTARTS_ENV] = str(restarts + 1)
            stop_children()
            with contextlib.suppress(OSError, ValueError):
                sys.stderr.flush()
            command = launcher_argv(argv)
            os.execvp(command[0], command)
        else:
            log.error("event loop wedged on a dead socket notifier, %d restarts already: quitting", restarts)
    finally:
        with contextlib.suppress(OSError, ValueError):
            sys.stderr.flush()
        os._exit(1)


def stop_children(wait_s=1.0):
    pids = set()
    with contextlib.suppress(OSError):
        for task in Path("/proc/self/task").iterdir():
            with contextlib.suppress(OSError):
                pids.update(int(pid) for pid in (task / "children").read_text().split())
    for pid in pids:
        with contextlib.suppress(OSError):
            os.kill(pid, signal.SIGKILL)
    deadline = time.monotonic() + wait_s
    while pids and time.monotonic() < deadline:
        for pid in list(pids):
            try:
                done, _ = os.waitpid(pid, os.WNOHANG)
            except ChildProcessError:
                done = pid
            if done:
                pids.discard(pid)
        time.sleep(0.01)


# gamescope's CAP_SYS_NICE wrapper runs secure: its children start without these.
SECURE_DROPPED = ("LD_LIBRARY_PATH", "PYTHONPATH", "TMPDIR", "TZDIR")


def launcher_argv(argv):
    # argv[0] is the installed launcher: on Nix a compiled wrapper, not a script for the interpreter.
    launcher = shutil.which(sys.argv[0])
    launcher = [launcher] if launcher else [sys.executable, sys.argv[0]]
    kept = [f"{var}={os.environ[var]}" for var in SECURE_DROPPED if os.environ.get(var)]
    if kept:
        launcher = [shutil.which("env") or "env", *kept, *launcher]
    return [*launcher, *argv]


def gamescope_argv(command, argv):
    return [*command, "--", *launcher_argv(argv)]


class Run(NamedTuple):
    up: bool
    stopped: bool
    code: int
    # The launcher's own exit code when it quit on purpose, None when it died or never came up.
    done: int | None


def gamescope_once(command, argv, ready_s=READY_S, extra_env=None):
    """One gamescope with the launcher inside, until it exits; one that shows no launcher within `ready_s` is stopped."""
    log = logging.getLogger("universe.host")
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir())
    # gamescope closes every inherited fd in its child: the launcher inside says it is up, then done, through files.
    ready = runtime / f"universe-ui-ready-{os.getpid()}"
    done = runtime / f"universe-ui-done-{os.getpid()}"
    ready.unlink(missing_ok=True)
    done.unlink(missing_ok=True)
    own = "nested" if os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY") else "drm"
    host = {f"UNIVERSE_HOST_{var}": os.environ.get(var, "") for var in HOST_VARS}
    env = {**os.environ, READY_ENV: str(ready), DONE_ENV: str(done), OWN_ENV: own, **host, **(extra_env or {})}
    proc = subprocess.Popen(gamescope_argv(command, argv), env=env)
    stopping = []

    def forward(signum, frame):
        stopping.append(signum)
        # The terminal's Ctrl+C reaches gamescope itself, in the same process group.
        if signum != signal.SIGINT:
            proc.send_signal(signum)

    previous = {sig: signal.signal(sig, forward) for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)}
    try:
        deadline = time.monotonic() + ready_s
        while not ready.exists():
            try:
                code = proc.wait(timeout=0.2)
            except subprocess.TimeoutExpired:
                if time.monotonic() < deadline or stopping:
                    continue
                log.warning("gamescope showed no launcher within %d s", ready_s)
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
                return Run(up=False, stopped=False, code=proc.returncode, done=None)
            if ready.exists():
                break
            if not stopping:
                log.warning("gamescope exited (%s) before the launcher came up", code)
            return Run(up=False, stopped=bool(stopping), code=code, done=None)
        code = proc.wait()
        # A gamescope that crashed is gone before the launcher inside, which still stops the game and says how it left.
        wait_for_launcher(ready, LEAVE_S)
        try:
            own_code = int(done.read_text())
        except (OSError, ValueError):
            own_code = None
        return Run(up=True, stopped=bool(stopping), code=code, done=own_code)
    finally:
        ready.unlink(missing_ok=True)
        done.unlink(missing_ok=True)
        for sig, handler in previous.items():
            signal.signal(sig, handler)


def wait_for_launcher(ready, wait_s):
    with contextlib.suppress(OSError, ValueError):
        pidfd = os.pidfd_open(int(ready.read_text()))
        try:
            select.select([pidfd], [], [], wait_s)
        finally:
            os.close(pidfd)


def run_in_gamescope(command, argv, ready_s=READY_S):
    """The launcher's exit code once it came up inside gamescope, gamescope's when it died; None to run on the desktop instead."""
    log = logging.getLogger("universe.host")
    if not command:
        log.warning("no gamescope: running on the desktop")
        return None
    run = gamescope_once(command, argv, ready_s)
    if run.up or run.stopped:
        return run.code if run.done is None else run.done
    log.warning("running on the desktop")
    return None


def run_session(command, argv, ready_s=READY_S, short_s=SHORT_S):
    """The launcher's exit code once it quits; with no desktop to fall back to, a gamescope that fails or keeps dying ends the session."""
    log = logging.getLogger("universe.host")
    if not command:
        log.error("no gamescope: the session cannot start")
        return 1
    short = 0
    while True:
        started = time.monotonic()
        run = gamescope_once(command, argv, ready_s, {SESSION_ENV: "1"})
        if run.done is not None:
            return run.done
        if run.stopped:
            return run.code
        if not run.up:
            log.error("ending the session")
            return 1
        short = short + 1 if time.monotonic() - started < short_s else 0
        if short >= SHORT_RUNS:
            log.error("the launcher died %d times in a row within %d s: ending the session", short, short_s)
            return 1
        log.warning("the launcher died: starting it again")
        if argv[-1:] != ["--no-boot"]:
            argv = [*argv, "--no-boot"]


def mark_ready():
    path = os.environ.pop(READY_ENV, "")
    if path:
        with contextlib.suppress(OSError):
            Path(path).write_text(str(os.getpid()))


# Left in the environment: a launcher that restarts in place still says it quit.
def mark_done(code):
    path = os.environ.get(DONE_ENV, "")
    if path:
        with contextlib.suppress(OSError):
            Path(path).write_text(str(code))


def join_display(path, wait_s=READY_S):
    """The game's gamescope as this process's display, once `universe splash` has written it; False when it never comes."""
    log = logging.getLogger("universe.host")
    deadline = time.monotonic() + wait_s
    while True:
        with contextlib.suppress(OSError):
            found = dict(line.split("=", 1) for line in Path(path).read_text().splitlines() if "=" in line)
            break
        if time.monotonic() > deadline:
            log.warning("no display in %s within %d s: no overlay", path, wait_s)
            return False
        time.sleep(0.1)
    if not found.get("GAMESCOPE_WAYLAND_DISPLAY") or not found.get("DISPLAY"):
        log.warning("%s names no gamescope display: no overlay", path)
        return False
    os.environ["DISPLAY"] = found["DISPLAY"]
    os.environ["GAMESCOPE_WAYLAND_DISPLAY"] = found["GAMESCOPE_WAYLAND_DISPLAY"]
    os.environ.pop("WAYLAND_DISPLAY", None)
    return True


def create_overlay(engine, size):
    from PySide6.QtCore import QUrl

    before = len(engine.rootObjects())
    engine.load(QUrl.fromLocalFile(str(QML_DIR / "overlay.qml")))
    window = engine.rootObjects()[before] if len(engine.rootObjects()) > before else None
    if window is not None:
        window.setGeometry(0, 0, size.width(), size.height())
    return window


def seal_qt_cache():
    profile = os.environ.get("UNIVERSE_CACHE_HOME")
    if profile:
        # Qt's and fontconfig's caches follow XDG_CACHE_HOME; the core still reads other programs' files in the player's own (paths::xdg).
        os.environ.setdefault("UNIVERSE_HOST_XDG_CACHE_HOME", os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"))
        os.environ["XDG_CACHE_HOME"] = profile


def run(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    args = parse_args(argv)
    seal_qt_cache()
    os.environ.setdefault("QT_FORCE_STDERR_LOGGING", "1")
    # With a desktop file name set, Qt's portal app-id registration warns when the process already has one.
    os.environ.setdefault("QT_LOGGING_RULES", "qt.multimedia.ffmpeg.info=false;qt.qpa.services.warning=false")
    # Probing VDPAU makes libvdpau try its nvidia fallback and complain on stderr when no driver is installed.
    os.environ.setdefault("QT_FFMPEG_DECODING_HW_DEVICE_TYPES", "vaapi")
    os.environ.setdefault("QT_FFMPEG_ENCODING_HW_DEVICE_TYPES", "vaapi")
    # Qt Multimedia 6.11's PipeWire backend can destroy a main-thread QSocketNotifier from its loop thread, which wedges the event loop for good.
    os.environ.setdefault("QT_AUDIO_BACKEND", "pulseaudio")
    logging.basicConfig(level=logging.INFO, format="%(name)s: %(message)s")

    if args.overlay and not join_display(args.overlay):
        return 0
    nested = bool(os.environ.get("GAMESCOPE_WAYLAND_DISPLAY"))
    if args.session and not nested:
        # The session's own screen: no desktop display to nest in, and a desktop name nothing detects as a desktop.
        os.environ.pop("WAYLAND_DISPLAY", None)
        os.environ.pop("DISPLAY", None)
        os.environ.setdefault("XDG_CURRENT_DESKTOP", "Universe")
    # Before the core opens, the library is loaded once, inside gamescope; before the app, no display is held while it runs.
    if args.fullscreen and not nested:
        if args.fake:
            from .fake_core import host_gamescope
        else:
            from universe_core import host_gamescope
        command = host_gamescope("")
        if args.session:
            return run_session(command, argv)
        code = run_in_gamescope(command, argv)
        if code is not None:
            return code

    import PySide6.QtQuick  # noqa: F401  before rootObjects(): the wrapper is otherwise a bare QWindow, no grabWindow
    import shiboken6
    from PySide6.QtCore import Qt, QTimer, QUrl
    from PySide6.QtGui import QGuiApplication
    from PySide6.QtQml import QQmlApplicationEngine

    if nested:
        # gamescope unsets WAYLAND_DISPLAY; a platform list naming wayland first would still try it.
        os.environ["QT_QPA_PLATFORM"] = "xcb"
    restart_when_wedged(argv)
    app = QGuiApplication(sys.argv[:1])
    if app.platformName() == "xcb":
        exit_with_the_display()
    app.setApplicationName("universe-ui")
    app.setOrganizationName("universe")
    app.setDesktopFileName("universe-ui")

    from . import models  # noqa: F401  (registers the Universe QML module)
    from .api import Api
    from .screens.network import FAKE as FAKE_NET
    from .screens.power import FAKE as FAKE_POWER

    # The fake library paints its art with fonts, which need the app.
    try:
        client = build_client(args)
    except Exception as error:
        if args.overlay:
            raise
        client = failure_screen(app, args, error)
        if client is None:
            mark_done(0)
            return 0
    # The game ended before its display came up: nothing to cover.
    if args.overlay and not client.currentSession:
        return 0
    if not args.fake and not args.overlay:
        client.adoptScope()

    # The core, not the client's last poll: a game started since has a session the client has not seen yet.
    def stop_the_game():
        if not args.overlay:
            client.stopNow()

    before_leaving_with_the_display(stop_the_game)
    api = Api(
        client,
        fullscreen=args.fullscreen,
        theme=args.theme,
        power_root=FAKE_POWER if args.fake else None,
        net_root=FAKE_NET if args.fake else None,
        boot=not args.overlay and not args.notice and boot_wanted(args, client, int(os.environ.get(RESTARTS_ENV) or 0)),
        notice=args.notice,
        overlay_only=bool(args.overlay),
        parent=app,
    )
    quit_on_signals(app)

    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("api", api)
    if args.overlay:
        layer = create_overlay(engine, app.primaryScreen().size())
        if layer is None:
            print("universe-ui: overlay.qml failed to load", file=sys.stderr)
            return 1
        window = cast("QQuickWindow", layer)
        api.keys.watch(window)
        # Never shown, it would still hold the pads: out, so `universe overlay` runs the macros' watcher instead.
        if not api.home.attachOverlay(window):
            print("universe-ui: the game's display is no gamescope to draw over", file=sys.stderr)
            return 1
        client.sessionEnded.connect(lambda *_: app.quit())
    else:
        engine.load(QUrl.fromLocalFile(str(QML_DIR / "main.qml")))
        if not engine.rootObjects():
            print("universe-ui: main.qml failed to load", file=sys.stderr)
            return 1
        window = cast("QQuickWindow", engine.rootObjects()[0])
        mark_ready()
        api.attachWindow(window)
    if not args.fullscreen and not args.overlay:
        size_window(window, args.size)
    # Under Steam nothing opens the dock over a game: Steam keeps the Steam button and its overlay.
    if client.nested and not client.underSteam and not args.overlay:
        overlay = create_overlay(engine, window.screen().size())
        if overlay is not None:
            api.keys.watch(overlay)
            api.home.attachOverlay(overlay)

    gamepad = watcher = None
    if not args.no_gamepad:
        from .gamepad import GamepadThread
        from .screens.controller import Watcher

        gamepad = GamepadThread(app, pad=api.pad)
        gamepad.stick.connect(api.pad.set, Qt.ConnectionType.QueuedConnection)
        api.screens.controller.mapping.connect(gamepad.setMapping)
        api.screens.controller.rescanRequested.connect(gamepad.rescan)

        def cover():
            gamepad.setCovered(api.home.padCovered or not api.focus.active)

        api.home.changed.connect(cover)
        api.focus.changed.connect(cover)
        cover()
        gamepad.follow(api.theme)
        gamepad.start()
    named = os.environ.get("UNIVERSE_FAKE_PAD")
    if named if args.no_gamepad else args.fake:
        from .screens.controller import FakeWatcher

        unbound = [s for s in os.environ.get("UNIVERSE_FAKE_UNBOUND", "").split(",") if s]
        watcher = FakeWatcher(named or "dualsense-edge", unbound, parent=app)
    elif gamepad:
        watcher = Watcher(app)
    if watcher:
        api.screens.controller.start(watcher)
    if not args.overlay:
        api.startRadios()
    if not args.keys and not args.overlay:
        api.startVersionChecks()
        api.startArtFetch()

    if args.keys:
        from .gamepad import KeyScript

        # Keys only reach an active window; a bare X server hands focus to nobody by itself.
        window.requestActivate()
        KeyScript(args.keys, args.key_gap, window, pad=api.pad, watcher=watcher, home=api.home, gamepad=gamepad, ask=api.ask, parent=app).start(args.key_delay)

    if args.quit_after > 0:
        QTimer.singleShot(args.quit_after, app.quit)

    rc = app.exec()
    # A slot that ever raised leaves this frame in sys.last_exc: an engine left to it outlives the app and its teardown crashes at exit.
    shiboken6.delete(engine)
    if gamepad is not None:
        gamepad.stop()
    stop_the_game()
    api.shutdown()
    mark_done(rc)
    return rc


def main():
    sys.exit(run())
