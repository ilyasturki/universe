import re
import time
from urllib.parse import urlsplit

from PySide6.QtCore import QObject, QTimer, QUrl, Signal, Slot

from .qt import QVARIANT, Property

# A press let go before this is a tap, not words.
TAP_MS = 300
# A question's first pieces are read at a glance: longer than this, the bubble would hide the game.
BUBBLE_CHARS = 340
LIFE_MS, LIFE_PER_CHAR_MS = 2200, 55
LIFE_MIN_MS, BUBBLE_MAX_MS, PANEL_MAX_MS = 4000, 20000, 60000
HINT_MS = 2600
# Past this, whether a provider answers is left to say itself later: the save looked for alongside can take 3 s.
TURN_ON_MS = 1200
# Shown no shorter, so the line does not flash by.
TURNING_MS = 500
ERROR_MS = 9000
REVEAL_MS = 40
# The text on screen catches up with what arrived in about this long.
CATCH_UP_S = 0.5
LONG_WAIT_S = 8
MORE = "Tell me more, in the same language as your last answer."
MORE_SHOWN = "Tell me more"
BLOCK = re.compile(r"(?m)^\s*(?:[-*+] |\d+[.)] |#{1,6} |\|)")

OFFERS = {
    "off": "turn_on",
    "no_model": "download",
    "no_download": "redownload",
    "no_provider": "choose",
    "setup": "settings",
    "signed_out": "settings",
    "no_microphone": "type",
    "microphone_lost": "type",
    "microphone": "type",
    "missing": "type",
    "silence": "type",
}
ERRORS = {
    "off": "The assistant is off.",
    "no_provider": "No model is chosen to answer.",
    "setup": "The assistant needs a key or a sign-in.",
    "signed_out": "{provider} is signed out.",
    "quota": "{provider} has reached its limit.",
    "network": "No network.",
    "timeout": "The answer took too long.",
    "stopped": "Stopped.",
    "failed": "The answer did not come through.",
    "no_model": "The voice model is not here yet.",
    "no_download": "The voice model did not download.",
    "no_microphone": "No microphone found.",
    "microphone_lost": "The microphone was unplugged.",
    "silence": "Nothing was heard.",
    "microphone": "The microphone did not record.",
    "missing": "Voice questions cannot run on this system yet.",
}
# The chosen one can be gone while others are there.
NOT_CONNECTED = "The chosen microphone is not connected."
PROVIDERS = {"codex": "Codex", "claude": "Claude", "openai": "The provider", "ollama": "Ollama"}
LINKS = r"(?:\[[^\]]*\]\([^)\s]*\)[,;]?[ \t]*)+"
# A page cited in brackets or after a sentence, whole or still coming in.
CITED = re.compile(
    rf"\s*\({LINKS}\)|(?<=[^\s\d][.!?*])[ \t]*{LINKS}(?=\n|$)|\s*\(\[[^\]]*(?:\]\(?[^)\s]*\)?)?$|(?<=[^\s\d][.!?*])\s+\[[^\]]*(?:\]\(?[^)\s]*)?$"
)


# The pages are drawn under the answer: it does not name them twice.
def uncited(text):
    return CITED.sub("", text)


def domain(url):
    host = urlsplit(str(url or "")).hostname or ""
    return host.removeprefix("www.")


def needs_room(text):
    return len(text) > BUBBLE_CHARS or bool(BLOCK.search(text))


class Ask(QObject):
    """A question about the running game, from the button to the answer: what the bubble and the panel draw."""

    changed = Signal()
    textChanged = Signal()
    levelChanged = Signal()
    turnsChanged = Signal()
    installChanged = Signal()
    typeRequested = Signal()
    slotChanged = Signal()

    def __init__(self, client, controller, home, parent=None):
        super().__init__(parent)
        self._client = client
        self._controller = controller
        self._home = home
        self._mode = ""
        self._active = False
        self._phase = "idle"
        self._question = ""
        self._put_text = ""
        self._raw = ""
        self._arrived = ""
        self._answer = ""
        self._done = False
        self._doing = ("", "")
        self._sources = []
        self._sent = []
        self._sees = True
        self._provider = ""
        self._error = ""
        self._said = ""
        self._retry_at = ""
        self._picture = None
        # What the core readies from the press on, its picture the next question's.
        self._prepared = False
        self._taken = None
        self._picture_seq = 0
        self._turns = []
        self._level = 0.0
        self._held = False
        self._failed_before = False
        self._follows = False
        # The failed question a press may turn out to reopen.
        self._left = None
        # The microphone records from the press; a tap throws it away.
        self._hearing = False
        self._early = None
        self._slot = ""
        self._asked_at = 0.0
        self._install = ""
        self._install_share = 0.0
        self._session_id = ""
        self._told = False
        self._tap = QTimer(self, singleShot=True, interval=TAP_MS)
        self._tap.timeout.connect(self._speak)
        self._life = QTimer(self, singleShot=True)
        self._life.timeout.connect(self.dismiss)
        self._reveal = QTimer(self, interval=REVEAL_MS)
        self._reveal.timeout.connect(self._step)
        self._wait = QTimer(self, singleShot=True, interval=LONG_WAIT_S * 1000)
        self._wait.timeout.connect(self.changed)
        self._lacks = ""
        self._turning = QTimer(self, singleShot=True)
        self._turning.timeout.connect(self._turned_on)
        home.askBack.connect(self.back)
        home.askTapped.connect(self._on_home_tap)
        home.changed.connect(self._on_home)
        client.askEvent.connect(self._on_ask)
        client.listenEvent.connect(self._on_listen)
        client.progress.connect(self._on_progress)
        client.jobFinished.connect(self._on_job)
        client.currentSessionChanged.connect(self._on_session)
        controller.askPressed.connect(self.button)
        controller.currentChanged.connect(self.slotChanged)
        controller.devicesChanged.connect(self.slotChanged)

    def shutdown(self):
        for timer in (self._tap, self._life, self._reveal, self._wait, self._turning):
            timer.stop()

    def _session(self):
        current = self._client.currentSession
        return current if current and current.get("session_id") else None

    def _on_session(self):
        session = self._session()
        ident = str(session["session_id"]) if session else ""
        if ident == self._session_id:
            return
        self._session_id = ident
        self._forget()
        self._turns = []
        self.turnsChanged.emit()
        self._locate()

    def _locate(self):
        session = self._session()
        if session and self._client.askReady().get("on"):
            self._client.locateAsk(str(session["id"]))

    def _forget(self):
        self._call_off()
        self._question = self._arrived = self._answer = self._error = ""
        self._sources, self._sent, self._picture = [], [], None
        self._show("", "idle", active=False)
        self.textChanged.emit()

    # The one door to a new state: the pad, the overlay and the watcher follow it.
    def _show(self, mode, phase, active=None):
        self._mode, self._phase = mode, phase
        if active is not None:
            self._active = active and mode == "panel"
        if mode != "panel":
            self._active = False
        self._tell()
        self.changed.emit()

    def _tell(self):
        shown = bool(self._mode) and self._home.shown == "game" and not self._home.open
        if (shown or self._active) != self._told:
            self._told = shown or self._active
            self._controller.askShown(self._told)
        self._home.asking(shown, self._active)

    def _call_off(self, prepared=True):
        if prepared:
            self._unprepare()
        for timer in (self._tap, self._life, self._reveal, self._wait, self._turning):
            timer.stop()
        self._held = self._follows = False
        self._deafen()
        if self._phase in ("thinking", "answering"):
            self._client.cancelAsk()

    def _deafen(self):
        self._early = None
        if self._hearing:
            self._hearing = False
            self._client.cancelListening()

    # Behind the dock or the launcher nobody reads: its time starts over once the game is back. Words still being said are not a question.
    def _on_home(self):
        if self._active or not (self._mode or self._held):
            return
        away = self._home.open or self._home.shown != "game"
        if away and (self._held or self._phase in ("listening", "reading")):
            self.dismiss()
            return
        self._tell()
        if away:
            self._life.stop()
        elif not self._life.isActive():
            self._rest()

    # ---- The button ----

    @Slot(str, str, bool)
    def button(self, ident, slot, down):
        if not down:
            self.letGo()
        elif self._home.shown == "game" and not self._home.open and (slot != "guide" or self._home.asksOnHome()):
            self._slot = slot
            self._press(self._told or self._controller.askTrigger(ident) == "press")

    # The panel's own talk key.
    @Slot()
    def hold(self):
        if self._active:
            self._slot = ""
            self._press(True)

    # `may_tap`: the press itself came, so it can still turn out a tap; else it was held long enough already.
    def _press(self, may_tap):
        session = self._session()
        if self._held or not session:
            return
        self._held = True
        self._failed_before = self._phase == "error"
        self._life.stop()
        self._early = None
        if self._client.askReady().get("on"):
            self._prepare()
            self._hearing = True
            self._client.listen(str(session["id"]))
        else:
            self._early = {"event": "error", "kind": "off"}
        if may_tap:
            self._tap.start()
        if self._mode == "" or not may_tap:
            self._speak()
        else:
            self.changed.emit()

    @Slot()
    def letGo(self):
        if not self._held:
            return
        self._held = False
        if self._tap.isActive():
            self._tap.stop()
            self._deafen()
            self._unprepare()
            self._tapped()
        elif self._phase == "listening":
            self._client.stopListening()
            self._show(self._mode, "reading")
        else:
            self._rest()
        self.changed.emit()

    def _tapped(self):
        if self._active:
            if self._slot == "guide":
                self.back()
            elif self._slot and self._phase == "answered":
                self.more()
        elif self._phase == "listening":
            self._mode, self._phase = "", "idle"
            if self._left:
                self._question, self._put_text, self._arrived, self._error, self._picture = self._left
                self._answer = self._arrived
                if self._arrived:
                    self._turns.pop()
                    self.turnsChanged.emit()
                self.textChanged.emit()
            if self._turns or self._question:
                self.openPanel()
            else:
                self._show("bubble", "hint")
                self._live(HINT_MS)
        elif self._phase == "error":
            # The press that brought the failure up only reads it.
            if self._failed_before:
                self.act()
            else:
                self._rest()
        elif self._mode == "bubble" and self._phase == "answered":
            self.more()
        elif self._phase in ("hint", "ready"):
            self.openPanel()
        else:
            self._show("panel", self._phase, active=True)

    # HOME, on a pad with no button that asks, does what the card offers.
    def _on_home_tap(self):
        if self._phase == "error":
            self.act()
        elif self._mode == "bubble" and self._phase == "answered":
            self.more()
        else:
            self.openPanel()

    # Held past a tap: what is said now is the question, over whatever was on screen.
    def _speak(self):
        if self._phase == "listening":
            return
        early, self._early = self._early, None
        if early is None and not self._hearing:
            return
        if self._phase in ("thinking", "answering"):
            self._client.cancelAsk()
        self._follows = self._mode == "panel" or bool(self._mode and self._arrived)
        self._reveal.stop()
        self._wait.stop()
        self._left = (self._question, self._put_text, self._arrived, self._error, self._picture) if self._phase == "idle" and self._error else None
        self._file()
        self._question = self._arrived = self._answer = self._error = ""
        self._sources, self._sent, self._picture = [], [], self._taken
        self.textChanged.emit()
        if early is not None:
            self._heard(early)
            return
        self._level = 0.0
        self._show(self._mode or "bubble", "listening")

    # ---- What goes with the question: gathered from the press, the picture before anything is drawn over the game ----

    def _prepare(self):
        session = self._session()
        if not session:
            return
        self._picture_seq += 1
        seq = self._picture_seq
        self._prepared, self._taken = True, None

        def landed(path):
            if seq != self._picture_seq:
                return
            self._taken = str(path or "")
            if self._phase in ("listening", "reading") or not self._prepared:
                self._picture = self._taken
                self.changed.emit()

        self._client.prepareAsk(str(session["id"]), landed)

    def _unprepare(self):
        if self._prepared:
            self._prepared, self._taken = False, None
            self._picture_seq += 1
            self._client.dropAsk()

    @Slot()
    def typing(self):
        if not self._prepared and self._client.askReady().get("on"):
            self._prepare()

    # ---- Listening ----

    def _on_listen(self, event):
        if not self._hearing:
            return
        kind = event.get("event")
        if kind in ("done", "error"):
            self._hearing = False
            if self._phase in ("listening", "reading"):
                self._heard(event)
            else:
                self._early = event
        elif kind == "level":
            self._level = float(event.get("level") or 0.0)
            self.levelChanged.emit()
        elif kind == "transcribing" and self._phase == "listening":
            self._show(self._mode, "reading")

    def _heard(self, event):
        if event["event"] == "done":
            text = str(event.get("text") or "").strip()
            self._put(text, text)
        else:
            why = str(event.get("kind") or "failed")
            if why == "cancelled":
                self.dismiss()
            else:
                self._fail("microphone" if why == "failed" else why, str(event.get("message") or "") if why == "missing" else "")

    # ---- The question ----

    @Slot(str)
    def askText(self, text):
        text = text.strip()
        if text and self._session():
            self._call_off(prepared=False)
            self._file()
            self._picture = self._taken
            self._put(text, text)

    @Slot()
    def more(self):
        self._file()
        self._picture = None
        self._mode, self._active = "panel", True
        self._put(MORE, MORE_SHOWN)

    @Slot()
    def retry(self):
        if self._question:
            self._put(self._put_text, self._question)

    # The question on screen joins the conversation above the next one, with as much of its answer as came; one that got none goes.
    def _file(self):
        if self._question and self._arrived:
            cut = "" if self._done else " …"
            self._turns.append({"question": self._question, "answer": self._arrived.rstrip() + cut, "sources": list(self._sources)})
            self.turnsChanged.emit()

    def _put(self, text, shown):
        session = self._session()
        if not session or not text:
            self._fail("silence")
            return
        self._put_text, self._question = text, shown
        self._raw = self._arrived = self._answer = self._error = ""
        self._done = False
        self._doing = ("", "")
        self._sources, self._sent, self._sees = [], [], True
        self._asked_at = time.monotonic()
        self._wait.start()
        self._life.stop()
        self.textChanged.emit()
        self._show("panel" if self._follows else self._mode or "bubble", "thinking")
        self._follows = self._prepared = False
        self._client.ask(str(session["id"]), text, self._picture)

    def _on_ask(self, event):
        if self._phase not in ("thinking", "answering"):
            return
        kind = event.get("event")
        if kind == "start":
            self._provider = str(event.get("provider") or "")
            self._sent = [str(s) for s in event.get("sent") or []]
            self._sees = bool(event.get("sees", True))
        elif kind == "status":
            self._doing = (str(event.get("doing") or ""), str(event.get("detail") or ""))
        elif kind == "delta":
            self._raw += str(event.get("text") or "")
            self._arrived = uncited(self._raw)
            self._wait.stop()
            if self._mode == "bubble" and needs_room(self._arrived):
                self._show("panel", "answering")
            if self._phase != "answering":
                self._show(self._mode, "answering")
            if not self._reveal.isActive():
                self._reveal.start()
            return
        elif kind == "sources":
            self._sources = [
                {"title": str(s.get("title") or ""), "url": str(s.get("url") or ""), "domain": domain(s.get("url"))} for s in event.get("sources") or []
            ]
        elif kind == "done":
            self._arrived = uncited(str(event.get("text") or self._raw)).strip()
            self._done = True
            # The core removes the picture with its answer.
            self._picture = None
            self._wait.stop()
            if not self._reveal.isActive():
                self._reveal.start()
        elif kind == "error":
            why = str(event.get("kind") or "failed")
            self._retry_at = str(event.get("retry_at") or "")
            if why != "cancelled":
                self._fail(why)
        self.changed.emit()

    # Word by word at the pace it comes in, so a burst does not jump: the backlog clears in CATCH_UP_S.
    def _step(self):
        left = len(self._arrived) - len(self._answer)
        if left > 0:
            end = len(self._answer) + max(2, int(left * REVEAL_MS / 1000 / CATCH_UP_S))
            space = self._arrived.find(" ", end)
            if end >= len(self._arrived):
                end = len(self._arrived)
            elif space >= 0:
                end = space
            elif not self._done:
                return
            else:
                end = len(self._arrived)
            self._answer = self._arrived[:end]
            self.textChanged.emit()
            return
        self._reveal.stop()
        if self._answer != self._arrived:
            self._answer = self._arrived
            self.textChanged.emit()
        if self._done and self._phase == "answering":
            self._show(self._mode, "answered")
            self._rest()

    # ---- Its life on screen ----

    # Read at about 18 characters a second, the time to look away from the game and back on top.
    def _reading_ms(self):
        most = PANEL_MAX_MS if self._mode == "panel" else BUBBLE_MAX_MS
        return max(LIFE_MIN_MS, min(most, LIFE_MS + LIFE_PER_CHAR_MS * len(self._arrived)))

    def _rest(self):
        if self._held or self._active:
            return
        if self._phase == "answered":
            self._live(self._reading_ms())
        elif self._phase == "error" and not self._install:
            self._live(ERROR_MS)
        elif self._phase in ("hint", "ready"):
            self._live(HINT_MS * 2)

    def _live(self, ms):
        self._life.start(ms)
        self.changed.emit()

    def _fail(self, why, said=""):
        if why == "no_model" and (missing := self._client.listenReady().get("missing")):
            why, said = "missing", missing
        elif why == "no_microphone" and self._client.listenInputs():
            said = NOT_CONNECTED
        self._said = said
        self._unprepare()
        self._reveal.stop()
        self._wait.stop()
        self._error = why if why in ERRORS else "failed"
        self._show(self._mode or "bubble", "error")
        # With no pad to answer the card, the panel takes the keys: a card over the game never gets them.
        if self._told and not self._active and self._offer() and self._client.nested and not self._controller.askKey():
            self.openPanel()
        self._rest()

    # What the error or the offer's button does.
    @Slot()
    def act(self):
        offer = self._offer()
        if offer == "turn_on":
            self.turnOn()
        elif offer in ("download", "redownload"):
            self.installVoice()
        elif offer in ("settings", "choose"):
            self.dismiss()
            self._home.toLauncher("assistant")
        elif offer == "type":
            self.openPanel()
            self.typeRequested.emit()
        elif offer == "retry":
            self.retry()
        else:
            self._show("panel", self._phase, active=True)

    def _offer(self):
        if self._error in OFFERS:
            return OFFERS[self._error]
        return "retry" if self._question else ""

    @Slot()
    def turnOn(self):
        module = str(self._client.askReady().get("module") or "assistant")
        if not self._client.enableModule(module, True):
            return
        self._locate()
        session = self._session()
        if not session:
            return
        self._life.stop()
        self._error = self._lacks = ""
        self._show(self._mode or "bubble", "turning")
        self._turning.start(TURN_ON_MS)
        self._asked_at = time.monotonic()
        self._client.tryAsk(str(session["id"]), self._tried)

    def _tried(self, why):
        if why == "cancelled":
            why = ""
        if self._phase == "turning":
            self._lacks = why
            self._turning.start(max(0, TURNING_MS - int((time.monotonic() - self._asked_at) * 1000)))
        elif why and not self._install and (self._phase == "hint" or self._error == "no_model"):
            self._fail(why)

    # On to the one step still missing, else to where a question is asked.
    def _turned_on(self):
        if self._phase != "turning":
            return
        if self._lacks:
            self._fail(self._lacks)
        elif self._question:
            self.retry()
        elif self._controller.askKey() and not self._client.listenReady().get("ready"):
            self._fail("no_model")
        elif self._active or not self._controller.askSlot():
            self._phase = "idle"
            self.openPanel()
        else:
            self._show("bubble", "hint")
            self._rest()

    @Slot()
    def installVoice(self):
        if not self._install:
            self._install_share = 0.0
            self._install = self._client.listenInstall()
            self._life.stop()
            if self._error == "no_download":
                self._error = "no_model"
                self.changed.emit()
            self.installChanged.emit()

    def _on_progress(self, job, done, total, _message):
        if job == self._install:
            self._install_share = done / total if total else 0.0
            self.installChanged.emit()

    def _on_job(self, job, ok, _message):
        if job != self._install:
            return
        self._install = ""
        self.installChanged.emit()
        if ok and self._error == "no_model":
            self._error = ""
            self._show(self._mode or "bubble", "ready")
        elif not ok and self._session() and (self._error == "no_model" or (not self._error and self._phase in ("idle", "hint"))):
            self._fail("no_download")
        self._rest()

    # ---- The panel ----

    @Slot()
    def openPanel(self):
        session = self._session()
        if not session:
            return
        if not self._turns and self._phase in ("idle", "hint", "ready"):
            self._turns = [{**t, "answer": uncited(str(t.get("answer") or ""))} for t in self._client.askHistory(str(session["id"]))]
            self.turnsChanged.emit()
        self._life.stop()
        if not self._client.askReady().get("on"):
            self._error = "off"
        elif self._error == "off":
            self._error = ""
        phase = "error" if self._error else ("idle" if self._phase in ("hint", "ready", "error") else self._phase)
        self._show("panel", phase, active=True)

    # Out of the panel, to the game: an answer still to come follows there.
    @Slot()
    def back(self):
        if self._phase in ("thinking", "answering"):
            room = self._mode == "panel" and needs_room(self._arrived)
            self._show("panel" if room else "bubble", self._phase, active=False)
        else:
            self.dismiss()

    # The question under way is called off and kept, to be asked again.
    @Slot()
    def cancel(self):
        if self._phase in ("listening", "reading"):
            if self._active:
                self._call_off()
                self._show("panel", "idle", active=True)
            else:
                self.dismiss()
        elif self._phase in ("thinking", "answering"):
            self._client.cancelAsk()
            self._fail("stopped")

    # A failed question stays at hand: the panel opens on it again.
    @Slot()
    def dismiss(self):
        self._call_off()
        if not self._mode:
            return
        self._mode = ""
        if self._phase != "error" or not self._question:
            self._file()
            self._question = self._error = ""
        self._show("", "idle")

    # ---- What the bubble says ----

    def _status(self):
        if self._phase == "turning":
            return "Turning on"
        if self._phase == "reading":
            return "Thinking"
        if self._phase != "thinking":
            return ""
        doing, detail = self._doing
        if doing == "searching":
            return "Searching the web"
        if doing == "reading" and domain(detail):
            return "Reading " + domain(detail)
        if time.monotonic() - self._asked_at >= LONG_WAIT_S:
            return "Still working on it"
        return "Thinking"

    def _message(self):
        if self._phase != "error" or not self._error:
            return ""
        said = self._said if self._said and self._error in ("missing", "no_microphone") else ERRORS[self._error]
        said = said.format(provider=PROVIDERS.get(self._provider, "The assistant"))
        return said

    def _note(self):
        if self._phase == "error":
            if self._error == "quota" and "T" in self._retry_at:
                return "It answers again at " + self._retry_at.split("T")[1][:5] + "."
            if self._error == "off":
                return "Each question sends a picture of the game and your journal to the provider you pick."
            if self._error == "no_model":
                size = round(int(self._client.listenReady().get("size") or 0) / 1024 / 1024)
                return f"It hears you on this machine, nothing is sent. {size} MB to download." if size else ""
            if self._error == "silence":
                return "Hold the button for as long as you speak."
            if self._question:
                return "Your question is kept." if not self._picture else "Your question and the picture are kept."
            return ""
        if not self._sees:
            return "Answered without the picture: this model does not take images."
        return ""

    overGame = Property(bool, lambda self: self._client.nested, constant=True)
    slot = Property(str, lambda self: self._controller.askSlot(), notify=slotChanged)
    key = Property(str, lambda self: self._controller.askKey(), notify=slotChanged)
    mode = Property(str, lambda self: self._mode, notify=changed)
    active = Property(bool, lambda self: self._active, notify=changed)
    phase = Property(str, lambda self: self._phase, notify=changed)
    held = Property(bool, lambda self: self._held, notify=changed)
    question = Property(str, lambda self: self._question, notify=textChanged)
    answer = Property(str, lambda self: self._answer, notify=textChanged)
    status = Property(str, _status, notify=changed)
    message = Property(str, _message, notify=changed)
    note = Property(str, _note, notify=changed)
    offer = Property(str, lambda self: self._offer() if self._phase == "error" else "", notify=changed)
    error = Property(str, lambda self: self._error, notify=changed)
    sources = Property(list, lambda self: list(self._sources), notify=changed)
    sent = Property(list, lambda self: list(self._sent), notify=changed)
    picture = Property(str, lambda self: QUrl.fromLocalFile(self._picture).toString() + f"?{self._picture_seq}" if self._picture else "", notify=changed)
    turns = Property(QVARIANT, lambda self: list(self._turns), notify=turnsChanged)
    level = Property(float, lambda self: self._level, notify=levelChanged)
    installing = Property(bool, lambda self: bool(self._install), notify=installChanged)
    installShare = Property(float, lambda self: self._install_share, notify=installChanged)
