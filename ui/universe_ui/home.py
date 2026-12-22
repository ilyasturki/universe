import os
import time
from collections import deque
from collections.abc import Callable

from PySide6.QtCore import QObject, QTimer, QUrl, Signal, Slot

from .qt import QVARIANT, Property
from .screens.achievements import UnlockWatch

OPAQUE = 0xFFFFFFFF
POLL_MS = 250
HOLD_MS = 600
# HOME held this long leaves an installed theme for the default look, whatever its QML does.
ESCAPE_MS = 5000
# The overlay stays painted over the game this long for the flash the theme draws on a shot.
CUE_MS = 450
# And this long for the bubble or the panel leaving.
ASK_LEAVES_MS = 260
# And this long for a shot lost after its shutter: Notices' 8 s for an error, and its fade.
LOST_MS = 8500
OSD_MS = 1500
# And this long for an unlock's banner.
BANNER_MS = 5000
# Banners on screen at once; a burst waits its turn behind them.
BANNERS = 3
SHUTTER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "qml", "assets", "sounds", "shutter.wav")
# How long the swap waits for the theme to say the frame is painted (`covered`) before going ahead anyway: a 4K png decodes slowly.
COVER_MS = 700
# A frame taken at the press still stands for a flip this much later while the game runs on under the dock.
FRESH_S = 1.0


class Home(QObject):
    pressed = Signal()
    changed = Signal()
    volumeChanged = Signal()
    osdChanged = Signal()
    outputsChanged = Signal()
    screenshotGrabbed = Signal()
    screenshotTaken = Signal(str)
    screenshotLost = Signal()
    achievementUnlocked = Signal(QVARIANT)
    bannersWaitingChanged = Signal()
    stopping = Signal(str)
    escapeHeld = Signal()
    nextFrameChanged = Signal()
    askBack = Signal()
    askTapped = Signal()

    # hold_overlay_ms: how long a HOME hold lasts for a look whose hold opens its overlay (Switch 2's Quick Settings), 0 for one whose hold goes home.
    def __init__(
        self,
        client,
        controller,
        screen_mode: Callable[[], dict] = dict,
        parent=None,
        frames=lambda: True,
        focus=None,
        boot=None,
        overlay_only=False,
        hold_overlay_ms=lambda: 0,
        lock=None,
    ):
        super().__init__(parent)
        self._lock = lock
        self._hold_overlay_ms = hold_overlay_ms
        self._client = client
        # Alone over a game in its own gamescope: no launcher under the game, and a freeze would stop the gamescope that paints the dock.
        self._overlay_only = overlay_only
        self._boot = boot
        self._controller = controller
        self._focus = focus
        # A HOME press made in another app, its release dropped with it.
        self._away = False
        self._screen_mode = screen_mode
        self._frames = frames
        self._overlay = None
        self._waiting = deque()
        self._banners = 0
        self._open = False
        self._closing = False
        # The assistant's bubble or panel is over the game; `_ask_active` once the panel has taken the pad.
        self._asking = self._ask_active = False
        self._shown = "launcher"
        self._flipped = False
        self._paused = False
        self._pause_on_home = False
        self._held = False
        self._suspended = False
        self._thaw_on_release = False
        self._stopping = False
        self._flipping = False
        # A session this client launched whose window is not up yet: the theme's poster holds, the dock is reduced and nothing freezes.
        self._loading = False
        # The game this client asked for while the core has no session for it yet: the dock over the poster answers already.
        self._pending = None
        self._stop_on_launch = False
        self._frame = ""
        self._landing = ""
        self._taken = 0
        self._capturing = False
        self._captured = None
        self._next_frame = ""
        self._captured_at = 0.0
        self._captured_still = False
        self._volume = {}
        self._outputs = []
        self._polling = False
        # Bumped whenever `_shown` is set here, so a poll reply from before it is dropped.
        self._generation = 0
        self._poll = QTimer(self)
        self._poll.setInterval(POLL_MS)
        self._poll.timeout.connect(self._refresh)
        self._hold = QTimer(self)
        self._hold.setSingleShot(True)
        self._hold.timeout.connect(self._on_hold)
        self._hold_from_game = False
        # A press from a game waits for its release when a hold opens the look's overlay: a tap is `pressed`, a hold opens the overlay instead.
        self._tap_waits = False
        self._hold_opened = False
        self._hold_asks = False
        self._guide_asks = False
        self._escape = QTimer(self)
        self._escape.setSingleShot(True)
        self._escape.timeout.connect(self.escapeHeld)
        self._swap = QTimer(self)
        self._swap.setSingleShot(True)
        self._swap.timeout.connect(self._show_launcher)
        self._cue = QTimer(self)
        self._cue.setSingleShot(True)
        self._cue.setInterval(CUE_MS)
        self._cue.timeout.connect(self._cue_done)
        self._osd = False
        self._osd_timer = QTimer(self)
        self._osd_timer.setSingleShot(True)
        self._osd_timer.setInterval(OSD_MS)
        self._osd_timer.timeout.connect(self._osd_done)
        self._shutter = self._load_shutter()
        self._pad_cued = 0
        client.currentSessionChanged.connect(self._on_session)
        client.sessionStarted.connect(self._on_started)
        client.launchRequested.connect(self._on_requested)
        client.launched.connect(self._on_launched)
        client.launchFailed.connect(self._on_failed)
        client.launchCalledOff.connect(lambda ident: self._on_failed(ident, ""))
        client.sessionShown.connect(self._on_shown)
        controller.buttonPressed.connect(self._on_button)
        controller.screenshotGrabbed.connect(self._pad_grabbed)
        controller.screenshotTaken.connect(self._pad_taken)
        controller.volumeReported.connect(self._volume_reported)
        self._unlocks = UnlockWatch(client, self)
        self._unlocks.unlocked.connect(self._unlocked)
        self._on_session()

    def attachOverlay(self, window):
        self._overlay = window
        if not self._client.nested:
            return False
        self._client.overlay(window.winId(), False, 0)
        window.show()
        return True

    def shutdown(self):
        for timer in (self._poll, self._hold, self._escape, self._swap, self._cue, self._osd_timer):
            timer.stop()

    def _overlay_state(self, input, opacity):
        if self._overlay is not None and self._client.nested:
            self._client.overlay(self._overlay.winId(), input, opacity)

    def _session(self):
        current = self._client.currentSession
        return current if current and current.get("session_id") else None

    def _session_or_pending(self):
        return self._session() or self._pending

    def _game(self):
        session = self._session()
        return self._client.game(str(session.get("id") or "")) if session else {}

    def _on_session(self):
        if self._session():
            self._pause_on_home = not self._overlay_only and bool((self._game().get("effective") or {}).get("pause_on_home"))
            if self._overlay_only:
                self._set_shown("game")
            elif self._client.nested:
                self._poll.start()
                self._refresh()
        else:
            self._poll.stop()
            self._swap.stop()
            self._drop()
            self._open = self._closing = self._flipped = self._flipping = self._paused = self._thaw_on_release = self._stopping = self._loading = False
            self._set_shown("launcher")
            self._frame = ""
            self._landing = ""
            self._captured = None
            self._set_next_frame("")
        self.changed.emit()

    def _on_started(self, session_id, ident):
        if self._session():
            self._loading = True
            self.changed.emit()

    def _on_requested(self, ident):
        game = self._client.game(ident) or {}
        self._pending = {"id": ident, "title": str(game.get("title") or "")}
        self._pause_on_home = bool((game.get("effective") or {}).get("pause_on_home"))
        self._loading = True
        self.changed.emit()

    def _on_launched(self, session_id, ident):
        self._pending = None
        if self._stop_on_launch:
            self._stop_on_launch = False
            self._client.stop(session_id)
        self.changed.emit()

    def _on_failed(self, ident, message):
        if self._pending is None:
            return
        self._pending = None
        self._stop_on_launch = False
        if not self._session():
            self._on_session()

    def _on_shown(self, session_id, ok):
        if not self._session():
            return
        if ok and not self._client.nested and not self._under_lock():
            self._set_shown("game")
        self._loaded()
        self.changed.emit()

    # The game is on screen: the launcher no longer covers it, and a dock still up over it freezes it now.
    def _loaded(self):
        if not self._loading:
            return
        self._loading = False
        self._flipped = False
        if self._open and self._pause_on_home:
            self._set_paused(True)

    def _refresh(self):
        if self._polling:
            return
        self._polling = True
        generation = self._generation

        def landed(game_shown):
            self._polling = False
            if generation != self._generation or not self._session():
                return
            if game_shown and self._under_lock():
                game_shown = False
            shown = "game" if game_shown else "launcher"
            changed = shown != self._shown or (game_shown and self._loading)
            self._shown = shown
            if game_shown:
                self._loaded()
            if changed:
                self.changed.emit()

        self._client.gameShownAsync(landed)

    def _set_shown(self, shown):
        self._generation += 1
        self._shown = shown

    def _on_button(self, ident, slot, pressed):
        if slot != "guide":
            return
        focus = self._focus
        if pressed and focus is not None and focus.elsewhere:
            self._away = True
            if (self._controller.state or {}).get("home_summons", True):
                focus.summon()
            return
        if self._away and not pressed:
            self._away = False
            return
        self._away = False
        # On a plain desktop only a launch from here says the game is up; one started elsewhere is learnt from the focus.
        if pressed and focus is not None and focus.inGame and not self._client.nested and self._session():
            self._set_shown("game")
        self.guide(pressed)

    @Slot(bool)
    def guide(self, pressed):
        if self._boot is not None and self._boot.takes("guide", pressed):
            return
        if self._lock is not None and self._lock.covers():
            return
        self._held = bool(pressed)
        if not pressed and self._guide_asks:
            self._guide_asks = False
            if self._thaw_on_release:
                self._thaw_on_release = False
                self._set_paused(False)
            return
        # On a pad whose HOME asks, or with no button that does, the press over an answer is the assistant's; any other pad's leaves the panel.
        if pressed and (self._ask_active or (self._asking and not self._open and (self.asksOnHome() or not self._controller.askSlot()))):
            self._guide_asks = True
            if not self.asksOnHome():
                (self.askBack if self._ask_active else self.askTapped).emit()
            return
        if pressed:
            self._hold_from_game = self._shown == "game" and self._session() is not None
            self._hold_asks = self._hold_from_game and self.asksOnHome()
            if self._hold_from_game:
                self._capture()
            hold_ms = int((self._controller.state or {}).get("hold_ms") or HOLD_MS)
            overlay_ms = int(self._hold_overlay_ms() or 0) if self._hold_from_game else 0
            self._tap_waits, self._hold_opened = overlay_ms > 0 or self._hold_asks, False
            self._hold.start(hold_ms if self._hold_asks else max(hold_ms, overlay_ms))
            self._escape.start(ESCAPE_MS)
            if not self._tap_waits:
                self.pressed.emit()
        else:
            self._hold.stop()
            self._escape.stop()
            tapped = self._tap_waits and not self._hold_opened
            self._tap_waits = False
            if self._thaw_on_release:
                self._thaw_on_release = False
                self._set_paused(False)
            if tapped:
                self.pressed.emit()
        self.changed.emit()

    def _on_hold(self):
        if not (self._hold_from_game and self._shown == "game"):
            return
        if self._hold_asks:
            self._hold_opened = True
        elif not self._tap_waits:
            self.toLauncher()
        elif not self._open:
            self._hold_opened = True
            self.openDock()

    # HOME held is the assistant's button: a look whose hold opens its overlay keeps it, unless the player picked HOME.
    def asksOnHome(self):
        return self._controller.asksWith("guide", chosen=int(self._hold_overlay_ms() or 0) > 0)

    # The bubble is painted over the game, which keeps its input; the active panel takes it, as the dock does.
    def asking(self, shown, active):
        was_shown, was_active = self._asking, self._ask_active
        if (shown, active) == (was_shown, was_active):
            return
        self._asking, self._ask_active = shown, active
        if active and not was_active:
            if self._open:
                self.closeDock()
            if self._client.nested:
                self._overlay_state(True, OPAQUE)
                self._suspend()
                if self._pause_on_home and not self._loading:
                    self._set_paused(True)
            else:
                self.toLauncher()
        elif was_active and not active:
            if self._client.nested:
                self._cue.start(max(ASK_LEAVES_MS, self._cue.remainingTime()))
                self._drop()
                if self._paused and self._shown == "game" and not self._flipping:
                    self._thaw()
            elif self._shown == "launcher":
                self.toGame()
        elif shown:
            self._release_overlay()
        else:
            self._lift(ASK_LEAVES_MS)
            self._release_overlay()
        self.changed.emit()

    @Slot()
    def openDock(self):
        if self._open or not self._session_or_pending() or (self._lock is not None and self._lock.covers()):
            return
        if self._overlay is None:
            self.toLauncher()
            return
        self._open, self._closing = True, False
        self._overlay_state(True, OPAQUE)
        self._suspend()
        if self._pause_on_home and not self._loading:
            self._set_paused(True)
        self.changed.emit()

    def _suspend(self):
        if not self._suspended:
            self._suspended = True
            self._controller.suspend(dock=True)

    @Slot()
    def closeDock(self):
        if not self._open:
            return
        self._open, self._closing = False, True
        self.changed.emit()

    @Slot()
    def dockClosed(self):
        if not self._closing:
            return
        self._closing = False
        if self._ask_active:
            return
        self._drop()
        if self._paused and self._shown == "game" and not self._flipping:
            self._thaw()

    def _drop(self):
        self._overlay_state(False, OPAQUE if self._painted() else 0)
        if self._suspended:
            self._suspended = False
            self._controller.resume()

    def _thaw(self):
        if self._held:
            self._thaw_on_release = True
        else:
            self._set_paused(False)

    @Slot()
    def toGame(self):
        if not self._session():
            return
        if self._swap.isActive():
            self._swap.stop()
            if self._client.nested:
                self._poll.start()
        if self._open:
            self.closeDock()
        self._client.focusSession()
        self._flipped = self._flipping = False
        self._landing = ""
        self._captured = None
        if self._paused:
            self._thaw()
        self._set_shown("game")
        self.changed.emit()

    # Asked at the press so the flip need not wait: gamescope takes up to 5 s at 4K.
    def _capture(self):
        if self._capturing or self._overlay_only or not self._client.nested or not self._frames():
            return
        self._capturing = True
        self._captured = None
        self._client.frame(self._captured_done)

    def _captured_done(self, path):
        self._capturing = False
        if not self._session():
            return
        url = ""
        if path:
            # The same file every time: the query keeps the image cache from showing the previous frame.
            self._taken += 1
            url = QUrl.fromLocalFile(path).toString() + "?" + str(self._taken)
        self._captured_at = time.monotonic()
        self._captured_still = self._paused
        self._captured = url
        self._set_next_frame(url)
        if self._flipping:
            self._flip(url)

    # Held past the flip: a decoded 4K frame nothing references leaves Qt's image cache at once.
    def _set_next_frame(self, url):
        if url != self._next_frame:
            self._next_frame = url
            self.nextFrameChanged.emit()

    # A frozen game has painted nothing since: its frame stands however old.
    def _fresh(self):
        return self._captured is not None and (self._captured_still or time.monotonic() - self._captured_at < FRESH_S)

    # `landing` names the page the theme opens on the playing game once it is up: details, achievements, journal, recordings, screenshots;
    # `controller` opens the launcher's controller page, whatever plays.
    @Slot()
    @Slot(str)
    def toLauncher(self, landing=""):
        if not self._session_or_pending() or self._flipping:
            return
        if self._overlay_only:
            self.closeDock()
            self._client.summonApp()
            return
        self._landing = str(landing or "")
        # A loading game has painted nothing to bridge with.
        if not self._client.nested or not self._frames() or self._loading:
            self._flip("")
            return
        self._flipping = True
        # A quit takes the press's frame however old: the game is on its way out, and a new one costs gamescope ~0.6 s at 4K.
        if self._fresh() or (self._stopping and self._captured is not None):
            self._flip(self._captured)
        else:
            self._capture()

    def _flip(self, url):
        self._flipping = False
        self._captured = None
        if not self._session_or_pending():
            return
        self._frame = url
        self._set_shown("launcher")
        self._flipped = True
        self._thaw_on_release = False
        # Armed before `changed`: the theme answers `covered()` once the frame is painted.
        self._poll.stop()
        if url:
            self._swap.start(COVER_MS)
        else:
            self._show_launcher()
        if self._pause_on_home and not self._loading:
            self._set_paused(True)
        self.changed.emit()

    @Slot(result=str)
    def takeLanding(self):
        landing, self._landing = self._landing, ""
        return landing

    @Slot()
    def covered(self):
        if self._swap.isActive():
            self._swap.stop()
            self._show_launcher()

    # An open dock stays over the game until now, so the launcher comes up under it and nothing stands still in between.
    def _show_launcher(self):
        self._client.focusLauncher()
        if self._open:
            self.closeDock()
        session = self._session()
        if not session:
            return
        if self._stopping:
            self._client.stop(str(session.get("session_id") or ""))
        if self._client.nested:
            self._poll.start()

    # The launcher comes up first: the game is stopped once the frame is taken, since a quitting one paints nothing.
    @Slot()
    def stop(self):
        session = self._session_or_pending()
        if not session or self._stopping:
            return
        self._stopping = True
        self.stopping.emit(str(session.get("title") or ""))
        self.changed.emit()
        # No session yet: the core calls the launch off, or one it made past that is stopped the moment it is handed back.
        if session is self._pending:
            self._stop_on_launch = True
            self._client.cancelLaunch(str(session.get("id") or ""))
            self.toLauncher()
        elif self._overlay_only:
            self.closeDock()
            self._client.stop(str(session.get("session_id") or ""))
        elif self._shown == "game" or self._open:
            self.toLauncher()
        else:
            self._client.stop(str(session.get("session_id") or ""))

    # The lock is up: the launcher over the game at once, no frame waited on, the dock down and the game frozen whatever pause on HOME says.
    @Slot()
    def lock(self):
        self._hold.stop()
        self._escape.stop()
        self._held = self._tap_waits = self._thaw_on_release = False
        if self._overlay_only or not self._session_or_pending():
            return
        if self._open:
            self.closeDock()
        if self._shown == "game" or self._flipping:
            self._flip("")
        self._set_paused(True)

    # A game that comes up under the lock stays under it, frozen.
    def _under_lock(self):
        if self._lock is None or not self._lock.locked:
            return False
        self._client.focusLauncher()
        self._set_paused(True)
        return True

    def _set_paused(self, on):
        if on == self._paused or not self._session() or (on and self._stopping):
            return
        self._paused = on
        if not on:
            self._captured_still = False
        self._client.freeze(on)
        self.changed.emit()

    @Slot(bool)
    def setPauseOnHome(self, on):
        session = self._session()
        if not session or self._overlay_only:
            return
        self._pause_on_home = bool(on)
        self._client.set(str(session.get("id") or ""), "launch.pause_on_home", "true" if on else "false")
        if (self._open or self._flipped) and not self._loading:
            self._set_paused(bool(on))
        self.changed.emit()

    @Slot()
    def screenshot(self):
        grabbed = []

        def on_grab():
            grabbed.append(True)
            self._shot_grabbed()

        self._client.runAsync(lambda: self._client.screenshot(on_grab), lambda path: self._shot_taken(str(path or ""), bool(grabbed)))

    def _pad_grabbed(self):
        self._pad_cued += 1
        self._shot_grabbed()

    def _pad_taken(self, path):
        cued = self._pad_cued > 0
        self._pad_cued -= cued
        self._shot_taken(path, cued)

    def _shot_grabbed(self):
        if self._shutter is not None:
            self._shutter.play()
        self._lift(CUE_MS)
        self.screenshotGrabbed.emit()

    def _shot_taken(self, path, cued):
        if cued and not path:
            self._lift(LOST_MS)
            self.screenshotLost.emit()
        self.screenshotTaken.emit(path)

    def _unlocked(self, item):
        self._waiting.append(item)
        self._next_banner()

    # Without an overlay no card comes to say it left: everything goes out at once.
    def _next_banner(self):
        while self._waiting and (self._overlay is None or self._banners < BANNERS):
            item = self._waiting.popleft()
            self._banners += 1
            self._lift(BANNER_MS)
            self.achievementUnlocked.emit(item)
        self.bannersWaitingChanged.emit()

    @Slot()
    def bannerDone(self):
        self._banners = max(0, self._banners - 1)
        self._next_banner()

    # Painted over the game for `ms`, its input left alone; a longer cue already running stands.
    def _lift(self, ms):
        if self._open or self._closing or self._ask_active or self._shown != "game":
            return
        self._overlay_state(False, OPAQUE)
        self._cue.start(max(ms, self._cue.remainingTime()))

    def _cue_done(self):
        self._release_overlay()

    # A pad's volume macro: the open dock prints the level in its own row, else the overlay shows it for a moment.
    def _volume_reported(self, level):
        self._land_volume(level)
        if not self._client.nested or self._open or self._closing or self._client.desktopDrawsVolume:
            return
        self._overlay_state(self._ask_active, OPAQUE)
        self._osd_timer.start()
        if not self._osd:
            self._osd = True
            self.osdChanged.emit()

    def _osd_done(self):
        self._osd = False
        self.osdChanged.emit()
        self._release_overlay()

    # Something of ours shows over the game, with the dock or the panel closed.
    def _painted(self):
        return self._shown == "game" and (self._asking or self._cue.isActive() or self._osd_timer.isActive())

    def _release_overlay(self):
        if not (self._open or self._closing or self._ask_active):
            self._overlay_state(False, OPAQUE if self._painted() else 0)

    # Loaded up front: a first shot would otherwise wait on the wav's decode.
    def _load_shutter(self):
        try:
            from PySide6.QtMultimedia import QSoundEffect
        except ImportError:
            return None
        shutter = QSoundEffect(self)
        shutter.setSource(QUrl.fromLocalFile(SHUTTER))
        return shutter

    @Slot(str, result="QVariantList")
    def launchChoices(self, key):
        for spec in self._client.launchKeys("both", self._screen_mode()):
            if spec.get("key") == key:
                return [str(c) for c in spec.get("choices") or []]
        return []

    # The running game's HUD, frame rate limit and filter as HOME left them: its settings stay as they are.
    @Slot(result="QVariantMap")
    def runtime(self):
        return self._client.runtime() if self._session() else {}

    @Slot(str, str)
    def setRuntime(self, key, value):
        if not self._session():
            return
        if key == "mangohud":
            self._client.setMangohud(value == "true")
        elif key == "fps_limit":
            self._client.setFpsLimit(value)
        elif key in ("gamescope_filter", "gamescope_sharpness") and self._client.nested:
            now = self._client.runtime()
            filter = value if key == "gamescope_filter" else str(now.get("gamescope_filter") or "")
            sharpness = value if key == "gamescope_sharpness" else now.get("gamescope_sharpness")
            self._client.nestFilter(filter, None if sharpness in (None, "") else int(sharpness))
        self.changed.emit()

    # The running game's value of a launch key made every game's default: the game follows it, games with their own keep
    # theirs. The game's value does not change, so nothing is applied live.
    @Slot(str, str, result=bool)
    def setLaunchValueAll(self, key, value):
        session = self._session()
        if not session:
            return False
        return bool(self._client.setFieldAll("game", str(session.get("id") or ""), "launch." + key, value))

    @Slot(result=int)
    def screenRefresh(self):
        return int(self._screen_mode().get("refresh") or 0)

    def _land_volume(self, level):
        level = dict(level or {})
        if level != self._volume:
            self._volume = level
            self.volumeChanged.emit()

    @Slot(str, int)
    def volume(self, change, value=0):
        self._client.volumeAsync(change, int(value), self._land_volume)

    # A key script's stand-in for a pad's volume macro: the level lands as the controller reports one.
    def volumeMacro(self, change):
        self._client.volumeAsync(change, 0, self._volume_reported)

    def _land_outputs(self, outputs, always=False):
        outputs = [dict(o) for o in outputs or []]
        if always or outputs != self._outputs:
            self._outputs = outputs
            self.outputsChanged.emit()

    @Slot()
    def loadOutputs(self):
        self._client.outputsAsync(self._land_outputs)

    # The new sink has a level of its own: the reply is it. A failed switch reloads too, so a pick shown ahead of it goes back.
    @Slot(str)
    def setOutput(self, ident):
        def landed(level):
            self._land_volume(level)
            self.loadOutputs()

        def failed(e):
            self._client.error.emit(e.kind, e.message)
            self._client.outputsAsync(lambda outputs: self._land_outputs(outputs, always=True))

        self._client.setOutputAsync(ident, landed, failed)

    shown = Property(str, lambda self: self._shown, notify=changed)
    # The game is on screen over the launcher, which happens inside gamescope alone; on the desktop the launcher is a window of its own.
    underGame = Property(bool, lambda self: self._shown == "game" and self._client.nested, notify=changed)
    # The game on screen has the pad to itself; the dock over it takes the presses back.
    padCovered = Property(bool, lambda self: self._shown == "game" and self._client.nested and not (self._open or self._ask_active), notify=changed)
    open = Property(bool, lambda self: self._open, notify=changed)
    # The session this client launched has no window up yet: the poster holds, the dock over it is reduced to Home and Quit.
    loading = Property(bool, lambda self: self._loading, notify=changed)
    # `{id, title}` of the launch the core has not made a session of yet, else null.
    pending = Property(QVARIANT, lambda self: self._pending, notify=changed)
    paused = Property(bool, lambda self: self._paused, notify=changed)
    # Quit was asked and the session has not ended yet.
    quitting = Property(bool, lambda self: self._stopping, notify=changed)
    pauseOnHome = Property(bool, lambda self: self._pause_on_home, notify=changed)
    # Pause on HOME is on offer: not in the overlay alone, whose gamescope the freeze would stop too.
    pausable = Property(bool, lambda self: not self._overlay_only, constant=True)
    # No launcher under the game: HOME's dock is all there is, and Home raises the app that launched it.
    overlayOnly = Property(bool, lambda self: self._overlay_only, constant=True)
    flipped = Property(bool, lambda self: self._flipped, notify=changed)
    frame = Property(str, lambda self: self._frame, notify=changed)
    # The frame the last Guide press took, for the theme to decode before a flip asks for it.
    nextFrame = Property(str, lambda self: self._next_frame, notify=nextFrameChanged)
    volumePercent = Property(int, lambda self: int(self._volume.get("percent") or 0), notify=volumeChanged)
    muted = Property(bool, lambda self: bool(self._volume.get("muted")), notify=volumeChanged)
    volumeOutput = Property(str, lambda self: str(self._volume.get("output") or ""), notify=volumeChanged)
    osd = Property(bool, lambda self: self._osd, notify=osdChanged)
    bannersWaiting = Property(int, lambda self: len(self._waiting), notify=bannersWaitingChanged)
    bannerMs = Property(int, lambda self: BANNER_MS, constant=True)
    outputs = Property(list, lambda self: list(self._outputs), notify=outputsChanged)
