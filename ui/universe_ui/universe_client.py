import contextlib
import json
import logging
import os
import tempfile
import threading
import time
from collections.abc import Callable
from functools import partial
from pathlib import Path
from typing import Any

import shiboken6
from PySide6.QtCore import QFileSystemWatcher, QObject, QTimer, Signal, Slot
from PySide6.QtGui import QImage

from .errors import UniverseError
from .qt import QULONGLONG, QVARIANT, Property


class _NoCoreError(Exception):
    pass


def _core_error() -> type[Exception]:
    try:
        from universe_core import UniverseError
    except ImportError:  # --fake without the extension built
        return _NoCoreError
    return UniverseError


CoreError = _core_error()
# Past the session toast, not over it.
SKIPPED_NOTICE_MS = 4500
SESSION_POLL_MS = 2000
# The marker goes before `session end` files the row: a close slower than the state watch's debounce has it still on its way.
ROW_WAIT_S = 5
CALL_OFF_RETRY_MS = 50


log = logging.getLogger("universe.client")


# `universe splash`'s format: `<w> <h>\n` then RGB32 rows; the helper deletes the file once shown.
def write_poster(image, ident):
    try:
        image = image.convertToFormat(QImage.Format.Format_RGB32)
        width, height, stride = image.width(), image.height(), image.bytesPerLine()
        base = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()) / "universe"
        base.mkdir(parents=True, exist_ok=True)
        path = base / f"splash-{ident}.bgrx"
        bits = image.constBits()
        with open(path, "wb") as f:
            f.write(f"{width} {height}\n".encode())
            if stride == width * 4:
                f.write(bits)
            else:
                f.writelines(bits[y * stride : y * stride + width * 4] for y in range(height))
        return str(path)
    except OSError as e:
        log.warning("launch poster: %s", e)
        return ""


class CoreClient(QObject):
    sessionStarted = Signal(str, str)
    # (session, game, duration_s, end): `end` as the session row's (quit, stopped, crashed, killed)
    sessionEnded = Signal(str, str, int, str)
    libraryChanged = Signal(list)
    recordingFiled = Signal(str, str, str)
    entryWritten = Signal(str, str)
    progress = Signal(str, QULONGLONG, QULONGLONG, str)
    jobFinished = Signal(str, bool, str)
    mediaChanged = Signal(str)
    modulesChanged = Signal()
    sourcesChanged = Signal()
    # A config.toml key written, by its dotted name (`desktop.whats_new`).
    configWritten = Signal(str)
    currentSessionChanged = Signal()
    # The game asked for, before the core has made its session: a runner's pads can hold that back for seconds.
    launchRequested = Signal(str)
    launched = Signal(str, str)
    notice = Signal(str)
    launchFailed = Signal(str, str)
    # A launch `cancelLaunch` called off ended without a session: what it met on its way out is no failure to show.
    launchCalledOff = Signal(str)
    sessionShown = Signal(str, bool)
    error = Signal(str, str)
    # An event of the question put (docs/api.md, Assistant), the last one `done` or `error`.
    askEvent = Signal("QVariantMap")  # pyright: ignore[reportArgumentType]
    # An event of the question being spoken (docs/api.md, Listening), the last one `done` or `error`.
    listenEvent = Signal("QVariantMap")  # pyright: ignore[reportArgumentType]

    _deliver = Signal(object)

    def __init__(self, core, parent=None):
        super().__init__(parent)
        self._core = core
        self._current = None
        self._asked = 0
        self._prepared = 0
        self._put_away = 0
        self._listened = 0
        self._released = self._dropped = False
        self._data = Path(core.data_home())
        self._state = Path(core.state_home())
        self._job_seq = 0
        self._jobs = {}
        self._called_off = set()
        self._launching = set()
        self._closed = False
        self._skipped_told = False
        self._fps_limit = ""
        self._fps_lock = threading.Lock()
        self._deliver.connect(lambda fn: None if self._closed else fn())
        self._dirty = set()
        self._debounce = QTimer(self)
        self._debounce.setSingleShot(True)
        self._debounce.setInterval(300)
        self._debounce.timeout.connect(self._flush)
        self._poll = QTimer(self)
        self._poll.setInterval(SESSION_POLL_MS)
        self._poll.timeout.connect(self._poll_session)
        self._watcher = QFileSystemWatcher(self)
        self._watcher.directoryChanged.connect(self._mark)
        self._watch(self._folders())
        self.refreshCurrent()
        if self._current:
            self._track(self._current["session_id"], self._current["id"])

    @property
    def core(self):
        return self._core

    @property
    def closed(self):
        return self._closed

    def _post(self, fn):
        if self._closed:
            return
        # The app may quit, and take this object, while a thread works.
        with contextlib.suppress(RuntimeError):
            self._deliver.emit(fn)

    def shutdown(self):
        self._closed = True
        close = getattr(self._core, "shutdown", None)
        if close is not None:
            close()
        self._poll.stop()
        self._debounce.stop()
        # Its inotify instance outlives the client otherwise: a process making many clients (the tests) runs out of them.
        if shiboken6.isValid(self._watcher):
            shiboken6.delete(self._watcher)

    def _call(self, fn, *args):
        try:
            return fn(*args)
        except UniverseError:
            raise
        except CoreError as e:
            kind, message = ([*list(e.args), "", ""])[:2]
            raise UniverseError(kind or "Io", message or kind) from None

    def _guarded(self, default, fn, *args):
        try:
            value = self._call(fn, *args)
        except UniverseError as e:
            self.error.emit(e.kind, e.message)
            return default
        return default if value is None else value

    def attempt(self, work):
        try:
            return self._call(work), ""
        except UniverseError as e:
            return None, e.message or e.kind

    def _done(self, fn, *args):
        try:
            self._call(fn, *args)
        except UniverseError as e:
            self.error.emit(e.kind, e.message)
            return False
        return True

    def _call_async(self, work, on_reply=None, on_error=None):
        on_error = on_error or (lambda e: self.error.emit(e.kind, e.message))

        def run():
            try:
                value = self._call(work)
            except UniverseError as e:
                err = e
                self._post(lambda: on_error(err))
                return
            except Exception as e:
                log.exception("a core call failed")
                err = UniverseError("Io", str(e) or type(e).__name__)
                self._post(lambda: on_error(err))
                return
            if on_reply is not None:
                reply = on_reply
                self._post(lambda: reply(value))

        threading.Thread(target=run, daemon=True, name="core-call").start()

    def runAsync(self, work, on_done):
        def run():
            result = work()
            self._post(lambda: on_done(result))

        threading.Thread(target=run, daemon=True, name="runAsync").start()

    def refreshCurrent(self):
        current = self._guarded(None, self._core.current)
        if current != self._current:
            self._current = current
            self.currentSessionChanged.emit()

    currentSession = Property(QVARIANT, lambda self: self._current, notify=currentSessionChanged)

    @Slot(str, result=bool)
    def isPlaying(self, ident):
        return bool(ident) and bool(self._current) and self._current.get("id") == ident

    @Slot(result="QVariant")
    def list(self, fields=None):
        return self._guarded([], self._core.list, fields)

    @Slot(str, result="QVariant")
    def game(self, ident):
        return self._guarded({}, self._core.get, ident)

    @Slot(str, result="QVariant")
    def resolve(self, query):
        return self._guarded([], self._core.resolve, query)

    @Slot(str, str, str, result=bool)
    def set(self, ident, key, value):
        return self._done(self._core.set, ident, key, str(value))

    @Slot(str, bool, result=bool)
    def remove(self, ident, purge):
        return self._done(self._core.remove, ident, purge)

    @Slot(result="QVariant")
    def removed(self):
        return self._guarded([], self._core.removed)

    # The recordings left archived, a file of that name being back in place; None when the game did not come back.
    @Slot(str, result="QVariant")
    def restore(self, ident):
        kept = self._guarded(None, self._core.restore, ident)
        if kept is not None:
            self.libraryChanged.emit([ident])
        return kept

    @Slot(str, result=bool)
    def uninstall(self, ident):
        return self._done(self._core.uninstall, ident)

    def uninstall_or_raise(self, ident):
        return self._call(self._core.uninstall, ident)

    # The store's name when it removes the game's files itself; "" when its folder goes to the trash.
    @Slot(str, result=str)
    def uninstallVia(self, ident):
        return self._guarded(None, self._core.uninstall_via, ident) or ""

    @Slot()
    def rescan(self):
        self._guarded(None, self._core.reload)

    # config.toml and the modules, not the library.
    def reloadSettings(self):
        self._guarded(None, self._core.reload_settings)

    @Slot(bool, result="QVariant")
    def importLutris(self, apply):
        return self._guarded({}, self._core.import_lutris, apply)

    @Slot(result="QVariant")
    def discover(self):
        return self._guarded({}, self._core.discover)

    @Slot(result="QVariant")
    def firstRun(self):
        return self._guarded({}, self._core.first_run)

    @Slot(str, str, str, result=str)
    def addGame(self, runner, path, title):
        ident = self._guarded("", self._core.add_game, {"runner": runner, "exe": path, "title": title})
        if ident:
            self.libraryChanged.emit([ident])
        return ident

    @Slot(result="QVariant")
    def runners(self):
        return self._guarded([], self._core.runners)

    @Slot(str, str, str, result=bool)
    def setRunnerSetting(self, runner, key, value):
        return self._done(self._core.set_runner_setting, runner, key, str(value))

    def components(self, refresh=False):
        """Raises on a core error."""
        return self._call(self._core.components, refresh) or {}

    def componentInstall(self, ident, version, accepted=False):
        return self._job("component", ident, lambda progress: self._core.component_install(ident, version, accepted, progress))

    @Slot()
    @Slot(str)
    def listen(self, game=""):
        self._listened += 1
        listened = self._listened
        self._released = self._dropped = False

        def tell(event):
            if listened != self._listened:
                return
            # A button let go, or a call-off, before the core had the call would be lost.
            if event["event"] == "listening":
                if self._dropped:
                    self._core.listen_cancel()
                elif self._released:
                    self._core.listen_stop()
            self.listenEvent.emit(event)

        def failed(e):
            tell({"event": "error", "kind": "failed", "message": e.message or e.kind})

        self._call_async(lambda: self._core.listen(lambda event: self._post(lambda: tell(event)), game), on_error=failed)

    @Slot(result=bool)
    def stopListening(self):
        self._released = True
        return self._guarded(False, self._core.listen_stop)

    @Slot(result=bool)
    def cancelListening(self):
        self._dropped = True
        return self._guarded(False, self._core.listen_cancel)

    # Draws what `setNotice` says as one desktop notification until it says None; `on_action(id)`, `closed` once the player puts it away.
    def followNotice(self, on_action):
        def tell(action):
            self._post(lambda: on_action(action))

        self._call_async(lambda: self._core.follow_notice(tell), on_error=lambda e: log.info("the answer's notification: %s", e.message))

    def setNotice(self, notice):
        self._guarded(None, self._core.set_notice, notice)

    @Slot(result="QVariantList")
    def listenInputs(self):
        return self._guarded([], self._core.listen_inputs)

    @Slot(result="QVariantMap")
    def listenReady(self):
        return self._guarded({"ready": False, "size": 0}, self._core.listen_ready)

    @Slot(result=str)
    def listenInstall(self):
        return self._job("component", "parakeet-model", self._core.listen_install, text=lambda _: "")

    # The job's text names what was updated, "" when nothing was.
    def componentUpdate(self, ident):
        def work(progress):
            done = self._core.component_update(ident, progress)
            return ", ".join(f"{u['name']} {u['version']}" + (f" failed: {u['error']}" if u.get("error") else "") for u in done)

        return self._job("component", ident, work)

    def extensions(self):
        return self._call(self._core.extensions)

    # Only from the index: unlisted installs are the CLI's. `accept`: the token of the row the player was asked about. The
    # job's text names what was installed; its result has `changed` when the entry is no longer that one.
    def extensionInstall(self, ident, accept):
        return self._job(
            "extension", ident, lambda progress: self._core.extension_install(ident, accept, progress), text=lambda r: f"{r['name']} {r['version']}"
        )

    # `accept`: the token of the row the player was asked about. The job's result is the rows.
    def extensionUpdate(self, ident, accept=""):
        def text(done):
            said = [f"{u['name']} {u['version']}" + (f" failed: {u['error']}" if u.get("error") else "") for u in done if not u.get("changed")]
            return ", ".join(said)

        return self._job("extension", ident, lambda progress: self._core.extension_update(ident, accept, progress), text=text)

    # `launched`: at a launch, only a list read hours ago is read again. The rows: what the player was not told about yet.
    def extensionSweep(self, on_withdrawn, launched=False):
        self._call_async(lambda: self._core.extension_sweep(launched), on_withdrawn, lambda e: log.warning("extension sweep: %s", e.message))

    def extensionTold(self, ids):
        self._call_async(lambda: self._core.extension_told(ids), None, lambda e: log.warning("extension told: %s", e.message))

    def extensionPicture(self, url, on_file, on_error=None):
        self._call_async(lambda: self._core.extension_picture(url), on_file, on_error or (lambda e: log.warning("picture: %s", e.message)))

    def extensionRemove(self, ident):
        return self._call(self._core.extension_remove, ident)

    def themes(self):
        return self._guarded([], self._core.themes)

    def componentRemove(self, ident, version):
        return self._call(self._core.component_remove, ident, version)

    def componentUninstall(self, ident):
        return self._call(self._core.component_uninstall, ident)

    def componentRollback(self, ident):
        return self._call(self._core.component_rollback, ident)

    def componentUse(self, ident, build):
        return self._done(self._core.component_use, ident, build)

    def launch(self, ident, screen, poster=None):
        self.launchRequested.emit(ident)

        def on_reply(session_id):
            self._launching.discard(ident)
            self._called_off.discard(ident)
            session_id = str(session_id or "")
            self._track(session_id, ident)
            self.launched.emit(session_id, ident)
            self._wait_window(session_id)

        def on_error(e):
            self._launching.discard(ident)
            if ident in self._called_off:
                self._called_off.discard(ident)
                self.launchCalledOff.emit(ident)
            else:
                self.launchFailed.emit(ident, e.message)

        def start(splash):
            if ident in self._called_off:
                self._called_off.discard(ident)
                self.launchCalledOff.emit(ident)
                return
            self._launching.add(ident)
            self._call_async(lambda: self._core.launch(ident, screen, splash), on_reply, on_error)

        if poster is None or poster.isNull():
            start("")
        else:
            self.runAsync(lambda: write_poster(poster, ident), start)

    @Slot(str)
    def stop(self, session_id):
        self._call_async(lambda: self._core.stop(session_id))

    # Its pre-launch hooks and tool fetches stop where they are; a launch past them still makes its session.
    def cancelLaunch(self, ident):
        self._called_off.add(ident)
        self._call_off(ident)

    # The worker reaches the core's launch a moment after it is asked: until it does, the core has nothing to call off.
    def _call_off(self, ident):
        if self._closed or ident not in self._launching or ident not in self._called_off:
            return
        if not self._guarded(False, self._core.cancel_launch):
            QTimer.singleShot(CALL_OFF_RETRY_MS, self, lambda: self._call_off(ident))

    # No error signal: called on the way out, from whichever thread lost the display too.
    def stopNow(self):
        try:
            self._call(self._core.stop, "")
        except UniverseError as e:
            if e.kind != "NotFound":
                log.warning("stop: %s", e.message)

    @Slot()
    def focusSession(self):
        self._call_async(self._core.focus_session)

    @Slot()
    def focusLauncher(self):
        self._call_async(lambda: self._core.focus_pid(os.getpid()), on_error=lambda e: log.info("focus launcher: %s", e.message))

    # `on_reply(None, why)` when the desktop cannot tell.
    def hostFocusAsync(self, on_reply):
        self._call_async(self._core.host_focus, lambda focus: on_reply(dict(focus or {}), ""), on_error=lambda e: on_reply(None, e.message or e.kind))

    def summon(self, on_done):
        self._call_async(self._core.summon, lambda _: on_done(), on_error=lambda e: log.info("summon: %s", e.message))

    def summonApp(self):
        self._call_async(self._core.summon_app, on_error=lambda e: log.info("summon the app: %s", e.message))

    def freeze(self, on, on_reply=None):
        self._call_async(lambda: self._core.freeze(on), on_reply)

    nested = property(lambda self: bool(self._core.nested()))
    desktopDrawsVolume = property(lambda self: bool(self._core.desktop_draws_volume()))
    # Inside Steam's gamescope (Game Mode), where Steam owns power, sound, screenshots and the HUD.
    underSteam = property(lambda self: bool(self._core.under_steam()))
    # The display manager's Universe session: the launcher alone on the screen, where quitting logs out.
    session = property(lambda self: bool(self._core.session()))
    # "lcd" or "oled" on a Steam Deck, else "".
    deck = property(lambda self: str(self._core.deck_model()))

    def gameShown(self):
        return self._guarded(False, self._core.nest_game_shown)

    def gameShownAsync(self, on_reply):
        self._call_async(self._core.nest_game_shown, lambda shown: on_reply(bool(shown)), on_error=lambda e: on_reply(False))

    def overlay(self, window, input, opacity):
        return self._done(self._core.nest_overlay, int(window), bool(input), int(opacity))

    def frame(self, on_done):
        self._call_async(self._core.nest_frame, lambda path: on_done(str(path or "")), lambda e: on_done(""))

    def hostGamescope(self, screen):
        return self._guarded(None, self._core.host_gamescope, screen or "")

    def keyboardLayout(self):
        return self._guarded({"layout": "us", "variant": ""}, self._core.keyboard_layout)

    def setFpsLimit(self, value):
        self._fps_limit = value

        # Read under the lock: whichever thread writes last writes the last step, whatever order they run in.
        def latest():
            with self._fps_lock:
                return self._core.set_fps_limit(self._fps_limit)

        self._call_async(latest)

    def runtime(self):
        return self._guarded({}, self._core.runtime)

    def setMangohud(self, on, on_reply=None):
        self._call_async(lambda: self._core.set_mangohud(on), on_reply)

    def nestFilter(self, filter, sharpness):
        return self._done(self._core.nest_filter, filter, sharpness)

    def volumeAsync(self, change, value, on_reply):
        self._call_async(lambda: self._core.volume(change, int(value)), on_reply)

    def outputsAsync(self, on_reply):
        self._call_async(self._core.outputs, on_reply)

    def setOutputAsync(self, ident, on_reply, on_error=None):
        self._call_async(lambda: self._core.set_output(ident), on_reply, on_error)

    def systemControlsAsync(self, on_reply):
        self._call_async(self._core.system_controls, lambda rows: on_reply(list(rows or [])), on_error=lambda e: on_reply([]))

    def setSystemAsync(self, ident, value, on_reply, on_error):
        self._call_async(lambda: self._core.set_system(ident, value), lambda _: on_reply(), on_error=on_error)

    def setSystemForAsync(self, game, ident, value, on_reply, on_error):
        self._call_async(lambda: self._core.set_system_for(game, ident, value), lambda _: on_reply(), on_error=on_error)

    def setSystemAllAsync(self, game, ident, value, on_reply, on_error):
        self._call_async(lambda: self._core.set_system_all(game, ident, value), lambda _: on_reply(), on_error=on_error)

    def applySystemAsync(self, on_done):
        self._call_async(self._core.apply_system, lambda _: on_done(), on_error=lambda e: on_done())

    def networkAsync(self, on_reply):
        self._call_async(self._core.network, lambda state: on_reply(dict(state or {})), on_error=lambda e: on_reply({}))

    def bluetoothAsync(self, on_reply):
        self._call_async(self._core.bluetooth, lambda state: on_reply(dict(state or {})), on_error=lambda e: on_reply({}))

    # `universe <kind> watch --json`: the core's child process, or the fake core's play of it.
    def stream(self, kind):
        from .screens.stream import FakeStream, Stream

        watch = getattr(self._core, "watch", None)
        if watch is not None:
            return FakeStream(lambda emit: watch(kind, emit), self)
        return Stream((kind, "watch", "--json"), self)

    def lockPinSet(self):
        return bool(self._guarded(False, self._core.lock_pin_set))

    # `{ok, wait_s}`: a wait above 0 refused the PIN unread.
    def checkLockPin(self, pin):
        return dict(self._guarded({"ok": False, "wait_s": 0}, self._core.check_lock_pin, pin))

    # The PIN set (`current` checked first when one is), or removed when `new` is None.
    def setLockPin(self, current, new):
        return dict(self._guarded({"ok": False, "wait_s": 0}, self._core.set_lock_pin, current, new))

    def powerActionsAsync(self, on_reply):
        self._call_async(self._core.power_actions, lambda ids: on_reply(list(ids or [])), on_error=lambda e: on_reply([]))

    # Reboot and power off stop the game first: its session-end runs before the machine goes down.
    def powerAsync(self, action, on_error):
        stop_first = action != "suspend" and bool(self._current)

        def work():
            if stop_first:
                with contextlib.suppress(UniverseError):
                    self._call(self._core.stop, "")
            self._call(self._core.power, action)

        self._call_async(work, on_error=on_error)

    def adoptScope(self):
        try:
            return str(self._call(self._core.adopt_scope) or "")
        except UniverseError as e:
            log.warning("adopt_scope: %s", e.message)
            return ""

    # `grabbed` runs on the GUI thread once the pixels are held, before the path comes back.
    @Slot(result=str)
    def screenshot(self, grabbed=None):
        return self._guarded("", self._core.screenshot, None if grabbed is None else lambda: self._post(grabbed))

    # Without `picture` the core takes it; "" sends none.
    @Slot(str, str)
    @Slot(str, str, str)
    def ask(self, ident, question, picture=None):
        self._asked += 1
        asked = self._asked

        def tell(event):
            if asked == self._asked:
                self.askEvent.emit(event)

        def failed(e):
            tell({"event": "error", "kind": "failed", "message": e.message or e.kind, "retry_at": ""})

        def put():
            return self._core.ask(ident, question, lambda event: self._post(lambda: tell(event)), picture, number=asked)

        self._call_async(put, on_error=failed)

    # What would keep a question from being answered, the `kind` of its error, "" for nothing: none is put.
    def tryAsk(self, ident, on_reply):
        def ended(event):
            on_reply(str(event.get("kind") or "failed") if event.get("event") == "error" else "")

        self._call_async(lambda: self._core.ask(ident, "?", lambda event: None, "", dry_run=True), ended, lambda e: on_reply(""))

    @Slot(result=bool)
    def cancelAsk(self):
        return self._guarded(False, self._core.ask_cancel, self._asked)

    # Where the game's saves are takes a second to find: known before the first question.
    def locateAsk(self, ident):
        self._call_async(lambda: self._core.ask_locate(ident), on_error=lambda e: log.info("the game's saves: %s", e.message))

    def prepareAsk(self, ident, on_picture):
        self._prepared += 1
        prepared = self._prepared

        def ready(path):
            # Dropped before the core had it: that call reached nothing.
            if self._put_away == prepared == self._prepared:
                self._core.ask_drop()
            on_picture(path)

        self._call_async(lambda: self._core.ask_prepare(ident), ready, lambda e: on_picture(""))

    def dropAsk(self):
        self._put_away = self._prepared
        return self._guarded(False, self._core.ask_drop)

    @Slot(str, result="QVariantList")
    def askHistory(self, ident):
        return self._guarded([], self._core.ask_history, ident)

    @Slot(result="QVariantMap")
    def askReady(self):
        return self._guarded({"on": False, "available": False, "module": ""}, self._core.ask_ready)

    @Slot(str, result="QVariantList")
    def screenshots(self, ident):
        return self._guarded([], self._core.screenshots, ident)

    @Slot(str, str, result=bool)
    def removeScreenshot(self, ident, name):
        if not self._done(self._core.remove_screenshot, ident, name):
            return False
        self.libraryChanged.emit([ident])
        return True

    @Slot(str, result="QVariant")
    def sessions(self, ident):
        return self._guarded([], self._core.sessions, ident)

    # `anchor` and `game` "" are today and the whole library.
    @Slot(str, result="QVariant")
    @Slot(str, str, result="QVariant")
    @Slot(str, str, str, result="QVariant")
    def stats(self, period, anchor="", game=""):
        return self._guarded({}, self._core.stats, period, anchor, game)

    # On the worker: a game without a cache yet, or a refresh, asks the store.
    def achievementsAsync(self, ident, refresh, on_reply, on_error=None):
        self._call_async(lambda: self._core.achievements(ident, refresh), on_reply, on_error)

    # The unit's journal on the worker: the read shells out to journalctl.
    def sessionLogAsync(self, ident, session, tail, on_reply, on_error=None):
        self._call_async(lambda: self._core.session_log(ident, session, tail), on_reply, on_error)

    # Sizes come from walking the folders, a saves lookup runs ludusavi: both on the worker.
    def gameDataAsync(self, ident, on_reply, on_error=None):
        self._call_async(lambda: self._core.game_data(ident), on_reply, on_error)

    def storageAsync(self, on_reply, on_error=None):
        self._call_async(self._core.storage, on_reply, on_error)

    def diskFreeAsync(self, on_reply):
        self._call_async(self._core.disk_free, on_reply, lambda e: None)

    def trashLeftoverAsync(self, path, on_reply, on_error=None):
        self._call_async(lambda: self._core.trash_leftover(path), on_reply, on_error)

    # Across filesystems the move copies the whole prefix.
    def movePrefixAsync(self, ident, on_reply, on_error=None):
        def moved(reply):
            self.libraryChanged.emit(list(reply.get("games") or [ident]))
            on_reply(reply)

        self._call_async(lambda: self._core.move_prefix(ident), moved, on_error)

    def resetPrefixAsync(self, ident, on_reply, on_error=None):
        self._call_async(lambda: self._core.reset_prefix(ident), on_reply, on_error)

    def prefixToolAsync(self, ident, tool, args, on_reply, on_error=None):
        self._call_async(lambda: self._core.prefix_tool(ident, tool, list(args)), on_reply, on_error)

    def savesBackupAsync(self, ident, on_reply, on_error=None):
        self._call_async(lambda: self._core.saves_backup(ident), on_reply, on_error)

    def savesRestoreAsync(self, ident, backup, on_reply, on_error=None):
        self._call_async(lambda: self._core.saves_restore(ident, backup), on_reply, on_error)

    def savesCloudAsync(self, ident, action, on_reply, on_error=None):
        self._call_async(lambda: self._core.saves_cloud(ident, action), on_reply, on_error)

    def savesExportAsync(self, ident, to, on_reply, on_error=None):
        self._call_async(lambda: self._core.saves_export(ident, to), on_reply, on_error)

    @Slot(str, result="QVariant")
    def media(self, ident):
        return self._guarded([], self._core.media, ident)

    # `build(rows)` runs on the worker too: a long list costs the UI thread only the reply.
    def mediaAsync(self, ident, build, on_reply, on_error=None):
        self._call_async(lambda: build(self._core.media(ident)), on_reply, on_error)

    def _wait_window(self, session_id):
        def missed(e):
            log.info("session window: %s", e.message)
            self.sessionShown.emit(session_id, False)

        # None is "no window yet" as much as "session gone": the poster holds while the session lives.
        def wait():
            while True:
                window = self._core.wait_session_window(session_id, 60000)
                current = self._core.current()
                if window or not current or current.get("session_id") != session_id:
                    return window

        self._call_async(wait, lambda window: self.sessionShown.emit(session_id, bool(window)), missed)

    # Once per run, after the session toast: the core skips the hooks of an enabled module whose binaries are missing and says so only in its log.
    def _notice_skipped_modules(self):
        if self._skipped_told:
            return
        self._skipped_told = True
        for m in self.modules():
            if m.get("enabled") and not m.get("available", True):
                self.notice.emit(f"{m.get('name', m['id'])} was on but ran nothing: missing {', '.join(m.get('missing') or [])}")

    def _track(self, session_id, ident):
        self.refreshCurrent()
        self.sessionStarted.emit(session_id, ident)
        self._poll.start()

    def _poll_session(self):
        if not self._current:
            self._poll.stop()
        elif not self._guarded(None, self._core.current):
            self._ended(self._current)

    # `currentSessionChanged` fires at once; the reload and the closed line run on a worker, the toast, the stats and a pending launch follow the reply.
    def _ended(self, marker):
        session_id, ident = marker["session_id"], marker["id"]
        self._poll.stop()
        self.focusLauncher()
        self.refreshCurrent()

        def closed():
            by = time.monotonic() + ROW_WAIT_S
            while True:
                self._core.reload_game(ident)
                line = next((s for s in self._core.sessions(ident) if s.get("session") == session_id), None)
                if line is not None or self._closed or time.monotonic() > by:
                    return line or {}
                time.sleep(0.05)

        def landed(line):
            line = line or {}
            self.sessionEnded.emit(session_id, ident, int(line.get("duration_s") or 0), str(line.get("end") or ""))
            QTimer.singleShot(SKIPPED_NOTICE_MS, self._notice_skipped_modules)
            self.libraryChanged.emit([ident])
            if line.get("recording"):
                self.recordingFiled.emit(session_id, ident, str(line["recording"].get("path") or ""))

        def missed(e):
            self.error.emit(e.kind, e.message)
            landed({})

        self._call_async(closed, landed, missed)

    @Slot(result="QVariant")
    def sources(self):
        return self._guarded([], self._core.sources)

    @Slot(str, result="QVariant")
    def searchLinks(self, ident):
        return self._guarded([], self._core.search_links, ident)

    @Slot(str, result="QVariant")
    def openUrl(self, url):
        return self._guarded({"opened": False, "via": "none", "url": url}, self._core.open_url, url)

    @Slot(str, result=str)
    def loginUrl(self, source):
        return self._guarded("", self._core.login_url, source)

    @Slot(str, str, result=str)
    def login(self, source, code):
        return self._job("login", source, lambda progress: self._core.login(source, code))

    @Slot(str, bool, result="QVariant")
    def sourceLibrary(self, source, refresh):
        """Raises when the store cannot be reached, so the caller keeps the listing it has instead of an empty one."""
        return self._call(self._core.library, source, refresh) or []

    @Slot(str, str, result="QVariant")
    def search(self, source, query):
        return self._guarded([], self._core.search, source, query)

    @Slot(str, str, result="QVariant")
    def info(self, source, game_id):
        return self._guarded({}, self._core.info, source, game_id)

    @Slot(str, str, result=str)
    def install(self, source, game_id):
        return self._job("install", game_id, lambda progress: self._core.install(source, game_id, progress), source=source)

    @Slot(str, str, result=str)
    def adopt(self, source, game_id):
        return self._job("adopt", game_id, lambda progress: self._core.adopt(source, game_id, progress), source=source)

    def trash(self, source, game_id):
        """The folder trashed; raises the core's refusal, for the caller to say."""
        return self._call(self._core.trash, source, game_id)

    @Slot(str, str, result=str)
    def update(self, source, game_id):
        return self._job("update", game_id, lambda progress: self._core.update(source, game_id, progress), source=source, text=self._updated)

    def _updated(self, result):
        def title(ident):
            try:
                return self._core.get(ident)["title"]
            except UniverseError:
                return ident

        said = f"{result['updated']} updated"
        busy = ", ".join(map(title, result["busy"]))
        return said + (f" · {busy} {'is' if len(result['busy']) == 1 else 'are'} in use, not updated" if busy else "")

    @Slot(str)
    def checkVersions(self, ident):
        """How each game's version stands, asked of upstream off the main thread (`ident`'s alone when given); the library reloads after."""
        self._call_async(
            lambda: self._core.check_versions(ident),
            lambda _: self.libraryChanged.emit([ident] if ident else []),
            lambda e: log.info("versions: %s", e.message or e.kind),
        )

    @Slot(str, str)
    def markCurrent(self, ident, title):
        """After an update by hand: upstream's newest build, asked anew, is taken as the one installed."""

        def marked(_):
            self.libraryChanged.emit([ident])
            self.notice.emit(f"{title} marked as current")

        self._call_async(lambda: self._core.mark_current(ident, ""), marked)

    @Slot(str, result=bool)
    def cancel(self, job):
        """Stops a job: SIGTERMs the source behind an install or update (it finishes as failed), lets a media
        fetch end after the game in hand (it finishes as ok); either way `cancelled` is set on it."""
        j = self._jobs.get(job)
        if not j or j["finished"]:
            return False
        if j["kind"] == "media":
            j["cancelled"] = True
            self._guarded(None, self._core.media_cancel)
            return True
        if j["kind"] == "component":
            j["cancelled"] = True
            return bool(self._guarded(False, self._core.component_cancel, j["target"]))
        if j["kind"] not in ("install", "update") or not j["target"]:
            return False
        j["cancelled"] = True
        return bool(self._guarded(False, self._core.cancel, j["source"], j["target"]))

    @Slot(result="QVariant")
    def updates(self):
        return self._guarded([], self._core.updates)

    @Slot(str, result=str)
    def scan(self, source):
        return self._job("scan", source, lambda progress: self._core.scan(source, progress), text=lambda ids: f"{len(ids)} game(s)")

    @Slot(result="QVariant")
    def jobs(self):
        return [dict(j) for j in self._jobs.values()]

    @Slot(str, result="QVariant")
    def jobResult(self, job):
        """What a finished job's work returned (a scan: how many games it brought), None before its end or after a failure."""
        return (self._jobs.get(job) or {}).get("result")

    @Slot(str, bool, result=str)
    def mediaRefresh(self, ident, force):
        return self._job("media", ident, lambda progress: "{}/{} updated".format(*self._core.media_refresh(ident, force, progress)))

    @Slot("QVariant", result=str)
    def mediaRefreshMany(self, ids):
        ids = [str(i) for i in ids]
        return self._job("media", "", lambda progress: "{}/{} updated".format(*self._core.media_refresh_many(ids, False, progress)))

    @Slot(result=str)
    def fetchUnfetched(self):
        """At start: the games no refresh has reached get their art, details and shots as one media job; "" when none needs it."""
        ids = self._guarded([], self._core.media_unfetched)
        return self.mediaRefreshMany(ids) if ids else ""

    @Slot(str, result="QVariant")
    def mediaStatus(self, ident):
        return self._guarded([], self._core.media_status, ident)

    @Slot(str, str, str, result=str)
    def mediaSetSlot(self, ident, slot, path):
        placed = self._guarded("", self._core.media_set_slot, ident, slot, path)
        if placed:
            self.mediaChanged.emit(ident)
        return placed

    @Slot(str, str, str, result=str)
    def mediaSetUrl(self, ident, slot, url):
        placed = self._guarded("", self._core.media_set_url, ident, slot, url)
        if placed:
            self.mediaChanged.emit(ident)
        return placed

    @Slot(str, str, result=bool)
    def mediaUnset(self, ident, slot):
        gone = self._guarded(False, self._core.media_unset, ident, slot)
        if gone:
            self.mediaChanged.emit(ident)
        return gone

    @Slot(str, str, int, result="QVariant")
    def mediaCandidates(self, ident, slot, page=0):
        return self._guarded({}, self._core.media_candidates, ident, slot, page)

    @Slot(str, str, result="QVariant")
    def mediaSearch(self, ident, query):
        return self._guarded([], self._core.media_search, ident, query)

    @Slot(str, str, str, result=bool)
    def mediaPin(self, ident, provider, provider_id):
        return self._done(self._core.media_pin, ident, provider, provider_id)

    @Slot(str, result="QVariant")
    def recordings(self, ident):
        return [row for row in self.sessions(ident) if row.get("recording")]

    @Slot(str, str, result=str)
    def fileRecording(self, session_id, path):
        return self._guarded("", self._core.file_recording, session_id, path)

    @Slot(str, str, result=bool)
    def removeRecording(self, ident, session_id):
        if not self._done(self._core.remove_recording, ident, session_id):
            return False
        self.recordingFiled.emit("", ident, "")
        return True

    @Slot(str, result="QVariant")
    def journal(self, ident):
        return self._guarded([], self._core.journal, ident)

    @Slot(str, str, result=bool)
    def removeJournalEntry(self, ident, session_id):
        if not self._done(self._core.remove_journal_entry, ident, session_id):
            return False
        self.entryWritten.emit("", ident)
        return True

    @Slot(str, "QVariant")
    def addEntry(self, session_id, entry):
        entry = json.loads(entry) if isinstance(entry, str) else dict(entry or {})
        self._guarded(None, self._core.add_entry, session_id, entry)

    @Slot(result="QVariant")
    def pendingJournals(self):
        try:
            return list(self._call(self._core.pending_journals) or [])
        except UniverseError as e:
            log.warning("pending_journals: %s", e.message)
            return []

    @Slot(str, str, result=bool)
    @Slot(str, str, bool, result=bool)
    def journalWrite(self, ident, session_id, rewrite=False):
        if not self._done(self._core.journal_write, ident, session_id, rewrite):
            return False
        self.entryWritten.emit(session_id, ident)
        return True

    @Slot(result="QVariant")
    @Slot(str, result="QVariant")
    def sweepJournals(self, ident=""):
        try:
            return dict(self._call(self._core.sweep_journals, ident) or {})
        except UniverseError as e:
            log.warning("sweep_journals: %s", e.message)
            return {}

    @Slot(result="QVariant")
    def modules(self):
        return self._guarded([], self._core.modules)

    @Slot(str, bool, result=bool)
    def enableModule(self, ident, enabled):
        if not self._done(self._core.enable_module, ident, enabled):
            return False
        self.modulesChanged.emit()
        return True

    @Slot(str, str, result="QVariant")
    def getSettings(self, module, game_id):
        return self._guarded({}, self._core.module_settings, module, game_id)

    @Slot(str, str, result="QVariant")
    def settingChoices(self, module, key):
        return self._guarded([], self._core.module_setting_choices, module, key)

    @Slot(str, str, str, str, result=bool)
    def setSetting(self, module, game_id, key, value):
        return self._done(self._core.set_module_setting, module, game_id, key, str(value))

    @Slot(str, bool)
    def enableSource(self, ident, enabled):
        if self._done(self._core.enable_source, ident, enabled):
            self.sourcesChanged.emit()

    @Slot(str, result="QVariant")
    def getSourceSettings(self, source):
        return self._guarded({}, self._core.source_settings, source)

    # A game added by hand, imported, or whose add-on was removed has no store to ask.
    @Slot(str, str, result=bool)
    def tracksAchievements(self, source, ident):
        try:
            settings = self._call(self._core.source_settings, source, ident)
        except UniverseError as e:
            if e.kind != "NotFound":
                self.error.emit(e.kind, e.message)
            return True
        return settings.get("achievements") is not False

    @Slot(str, str, result="QVariant")
    def sourceSettingChoices(self, source, key):
        return self._guarded([], self._core.source_setting_choices, source, key)

    @Slot(str, str, str, result=bool)
    def setSourceSetting(self, source, key, value):
        return self._done(self._core.set_source_setting, source, key, str(value))

    @Slot(str, result="QVariant")
    def settings(self, ident):
        out = {}
        for module in self.modules():
            if module.get("enabled") and any(s.get("scope") == "game" for s in module.get("settings") or []):
                out[module["id"]] = self.getSettings(module["id"], ident)
        return out

    @Slot(result="QVariant")
    def doctor(self):
        return self._guarded([], self._core.doctor)

    @Slot(result="QVariant")
    def config(self):
        return self._guarded({}, self._core.settings)

    @Slot(str, str, result=bool)
    def setConfig(self, key, value):
        ok = self._done(self._core.set_setting, key, str(value))
        if ok:
            self.configWritten.emit(key)
        return ok

    @Slot(str, result="QVariant")
    def screenMode(self, screen):
        return self._guarded({}, self._core.screen_mode, screen or "")

    @Slot(str, "QVariant", result="QVariant")
    def launchKeys(self, scope, screen):
        return self._guarded([], self._core.launch_keys, scope, dict(screen) if screen else None)

    @Slot(result="QVariant")
    def gpu(self):
        return self._guarded(None, self._core.gpu) or {}

    # One settings form's fields (`kind`: launch, runner, game, module, source; `ident` names the last four); `screen` a
    # `screenMode()` dict sizing the screen's choices.
    def form(self, kind, ident, screen=None):
        return self._guarded([], self._core.form, kind, ident, dict(screen) if screen else None)

    # A module's or a source's own switch changes the lists that show it.
    def setField(self, kind, ident, key, value):
        ok = self._done(self._core.set_field, kind, ident, key, str(value))
        if ok and key == "enabled" and kind in ("module", "source"):
            (self.modulesChanged if kind == "module" else self.sourcesChanged).emit()
        elif ok and kind == "launch":
            self.configWritten.emit(key)
        return ok

    def promoteField(self, kind, ident, key):
        return self._done(self._core.promote_field, kind, ident, key)

    def setFieldAll(self, kind, ident, key, value):
        return self._done(self._core.set_field_all, kind, ident, key, str(value))

    @Slot(result=str)
    def version(self):
        return self._guarded("", self._core.version)

    @Slot(result=bool)
    def onboarded(self):
        return bool(self._guarded(False, self._core.onboarded))

    @Slot()
    def markOnboarded(self):
        self._done(self._core.mark_onboarded)

    def changelog(self):
        return self._guarded([], self._core.changelog)

    def whatsNew(self):
        return self._guarded([], self._core.whats_new)

    def changelogMedia(self, url, on_file, on_error):
        self._call_async(lambda: self._core.changelog_media(url), on_file, on_error)

    @Slot(result="QVariant")
    def controllerState(self):
        return self._guarded({}, self._core.controller_state)

    def controllerPads(self):
        return self._guarded([], self._core.controller_pads)

    @Slot(str, result=bool)
    def controllerBind(self, payload):
        return self._done(self._core.set_controller_macro, json.loads(payload) if isinstance(payload, str) else dict(payload or {}))

    @Slot(str, str, str, result=bool)
    def controllerUnbind(self, family, button, trigger):
        return self._done(self._core.remove_controller_macro, family, button, trigger)

    @Slot(str, str, str, result=bool)
    def controllerSetButton(self, family, slot, codes):
        return self._done(self._core.set_controller_button, family, slot, json.loads(codes) if isinstance(codes, str) else codes)

    # Seconds on a Bluetooth pad: the core waits for it to come back.
    def controllerReconnectAsync(self, ident, on_reply):
        self._call_async(lambda: self._core.controller_reconnect(ident), lambda out: on_reply(list(out or [])), on_error=lambda e: on_reply([]))

    def _folders(self):
        games = self._data / "games"
        for d in (games, self._state):
            d.mkdir(parents=True, exist_ok=True)
        wanted = {str(games), str(self._state)}
        for d in games.iterdir():
            if d.is_dir():
                picked = d / "media" / "picked"
                dirs = (d, d / "journal", d / "journal" / "attachments", d / "media", picked, picked / "screenshots", d / "screenshots")
                wanted.update(str(p) for p in dirs if p.is_dir())
        return wanted

    def _watch(self, folders):
        new = sorted(folders - set(self._watcher.directories()))
        if new:
            self._watcher.addPaths(new)

    def _mark(self, path):
        if self._closed:
            return
        self._dirty.add(path)
        self._debounce.start()

    def _flush(self):
        dirty, self._dirty = self._dirty, set()
        games = self._data / "games"
        ids, whole, state = set(), False, False
        for p in dirty:
            path = Path(p)
            if path == self._state:
                state = True
            elif path == games:
                whole = True
            elif path.is_relative_to(games):
                ids.add(path.relative_to(games).parts[0])

        # Watched before it is read again, so what is written in between is seen.
        def watched(folders):
            self._watch(folders)
            if whole or ids:
                self.runAsync(reread, told)
            else:
                told(([], ""))

        def reread():
            failure = self.attempt(self._core.reload)[1] if whole else ""
            return [ident for ident in sorted(ids) if not self.attempt(partial(self._core.reload_game, ident))[1]], failure

        def told(result):
            changed, failure = result
            if failure:
                self.error.emit("Io", failure)
            if whole:
                self.libraryChanged.emit([])
            for ident in changed:
                self.libraryChanged.emit([ident])
                self.recordingFiled.emit("", ident, "")
                self.entryWritten.emit("", ident)
            if state:
                self._session_moved()

        self.runAsync(self._folders, watched)

    def _session_moved(self):
        was = self._current
        self.refreshCurrent()
        if self._current and not was:
            self._track(self._current["session_id"], self._current["id"])
        elif was and not self._current:
            self._ended(was)

    def _job(self, kind, target, work, source="", text: Callable[[Any], str] = str):
        self._job_seq += 1
        job = f"job-{self._job_seq}"
        self._jobs[job] = {
            "id": job,
            "kind": kind,
            "target": target,
            "source": source,
            "done": 0,
            "total": 0,
            "message": "",
            "finished": False,
            "ok": False,
            "cancelled": False,
            "result": None,
        }

        def progress(done, total, message):
            self._post(lambda: self._job_progress(job, done, total, message))

        def run():
            result = None
            try:
                result = self._call(work, progress)
                message, ok = text(result), True
            except UniverseError as e:
                message, ok = e.message, False
            except Exception as e:  # noqa: BLE001
                message, ok = str(e), False
            self._post(lambda: self._job_finished(job, ok, message, result))

        threading.Thread(target=run, daemon=True, name=job).start()
        return job

    def _job_progress(self, job, done, total, message):
        self._jobs[job].update(done=int(done), total=int(total), message=message)
        self.progress.emit(job, int(done), int(total), message)

    def _job_finished(self, job, ok, message, result=None):
        self._jobs[job].update(finished=True, ok=ok, message=message, result=result)
        self.jobFinished.emit(job, ok, message)
        self.libraryChanged.emit([])
        kind, arrived = self._jobs[job]["kind"], []
        if ok and kind == "scan":
            arrived = [str(i) for i in result or []]
        elif ok and kind == "adopt" and result:
            arrived = [str(result)]
        elif ok and kind == "install" and result:
            arrived = [str(result)] if any(str(g.get("id")) == str(result) for g in self.list(["id"])) else []
        if arrived:
            self.mediaRefreshMany(arrived)
