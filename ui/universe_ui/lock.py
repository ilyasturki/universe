import contextlib

from PySide6.QtCore import QObject, Qt, QTimer, Signal, Slot

from .qt import Property
from .screens.stream import Streamed

DIGITS = 6
PAD = (("1", "2", "3"), ("4", "5", "6"), ("7", "8", "9"), (None, "0", "back"))
# The most the sleep waits on the lock's first frame before the ack goes anyway; the core gives up after 2 s.
ACK_MS = 1000
STEPS = {"set": ("new", "again"), "change": ("current", "new", "again"), "remove": ("current",)}
PROMPTS = {"current": "Enter your current PIN", "new": "Enter a new PIN", "again": "Enter the new PIN again"}
DONE = {"set": "PIN set", "change": "PIN changed", "remove": "PIN removed"}
ARROWS = {Qt.Key.Key_Up: (-1, 0), Qt.Key.Key_Down: (1, 0), Qt.Key.Key_Left: (0, -1), Qt.Key.Key_Right: (0, 1)}


class SleepWatch(Streamed):
    def __init__(self, client, on_line, parent=None):
        super().__init__(client, "lock", parent)
        self._on_line = on_line

    def on_line(self, line):
        self._on_line(line)


class Lock(QObject):
    """The Universe session's PIN lock, and the PIN prompt Settings asks through (`ask`): while either is up, every key is its own."""

    changed = Signal()
    engaged = Signal()
    loggingOut = Signal()
    finished = Signal(str)
    _drawn = Signal()

    def __init__(self, client, active=True, parent=None):
        super().__init__(parent)
        self._client = client
        self._session = bool(active and client.session)
        self._pin = client.lockPinSet()
        self._locked = self.available
        self._mode = ""
        self._steps = []
        self._title = ""
        self._typed = ""
        self._current = ""
        self._new = ""
        self._cursor = "5"
        self._wait = 0
        self._message = ""
        self._window = None
        self._watch = None
        self._acking = False
        self._synced = False
        self._tick = QTimer(self)
        self._tick.setInterval(1000)
        self._tick.timeout.connect(self._count)
        self._ack = QTimer(self)
        self._ack.setSingleShot(True)
        self._ack.setInterval(ACK_MS)
        self._ack.timeout.connect(self._send_ack)
        self._drawn.connect(self._send_ack, Qt.ConnectionType.QueuedConnection)

    def watch(self, window):
        self._window = window
        self._start_watch()

    def _start_watch(self):
        if self._watch is None and self.available and self._window is not None:
            self._watch = SleepWatch(self._client, self._line, self)
            self._watch.start()

    def shutdown(self):
        self._tick.stop()
        self._ack.stop()
        if self._acking:
            self._acking = False
            self._unhook()
        if self._watch is not None:
            self._watch.shutdown()

    def _line(self, line):
        event = line.get("event")
        if event == "sleeping":
            self._sleeping()
        elif event == "woke":
            self.lock()

    def _sleeping(self):
        self.lock()
        if not self._locked:
            self._send_now()
            return
        window = self._window
        if self._acking:
            return
        if window is None:
            self._send_now()
            return
        self._acking, self._synced = True, False
        window.beforeSynchronizing.connect(self._sync, Qt.ConnectionType.DirectConnection)
        window.frameSwapped.connect(self._swapped, Qt.ConnectionType.DirectConnection)
        self._ack.start()
        window.update()

    # Both on the render thread: the first sync after the lock went up, then the swap of that frame.
    def _sync(self):
        self._synced = self._acking

    def _swapped(self):
        if self._synced:
            self._synced = False
            self._drawn.emit()

    def _send_ack(self):
        if not self._acking:
            return
        self._acking = False
        self._ack.stop()
        self._unhook()
        self._send_now()

    def _send_now(self):
        if self._watch is not None:
            self._watch.send({"cmd": "locked"})

    def _unhook(self):
        if self._window is None:
            return
        for signal, slot in ((self._window.beforeSynchronizing, self._sync), (self._window.frameSwapped, self._swapped)):
            with contextlib.suppress(RuntimeError, TypeError):
                signal.disconnect(slot)

    @Slot()
    def lock(self):
        if not self.available:
            return
        engaging = not self._locked
        self._locked = True
        self._mode, self._steps = "", []
        self._typed = self._current = self._new = ""
        self._cursor = "5"
        if not self._wait:
            self._message = ""
        self.changed.emit()
        if engaging:
            self.engaged.emit()

    @Slot(str, str)
    def ask(self, title, mode):
        """Settings' PIN entry: `set` asks a new PIN twice, `change` the current one then a new one twice, `remove` the current one."""
        if self._locked or mode not in STEPS:
            return
        self._mode, self._title = mode, title
        self._steps = list(STEPS[mode] if self._pin or mode == "set" else STEPS["set"])
        self._typed = self._current = self._new = ""
        self._cursor = "5"
        if not self._wait:
            self._message = ""
        self.changed.emit()

    def covers(self):
        return self._locked or bool(self._mode)

    def key(self, key, text, repeat):
        """A key while `covers()`: digits type, arrows walk the keypad, Accept presses its key, Cancel takes a digit back."""
        if key in ARROWS:
            self._move(*ARROWS[key])
        elif repeat:
            return
        elif len(text) == 1 and text.isdigit() and text.isascii():
            self._digit(text)
        elif key in (Qt.Key.Key_Return, Qt.Key.Key_Enter):
            self.tap(self._cursor)
        elif key in (Qt.Key.Key_Escape, Qt.Key.Key_Backspace):
            if self._typed:
                self._back()
            elif self._mode:
                self._end("")

    def _keys(self):
        return [*PAD, ("cancel" if self._mode else "logout",)]

    def _move(self, dy, dx):
        rows = self._keys()
        y = next(i for i, row in enumerate(rows) if self._cursor in row)
        x = rows[y].index(self._cursor)
        ny = max(0, min(len(rows) - 1, y + dy))
        nx = 0 if len(rows[ny]) == 1 else 1 if len(rows[y]) == 1 else max(0, min(len(rows[ny]) - 1, x + dx))
        if rows[ny][nx] is None:
            nx = 1 if dy else x
        if rows[ny][nx] != self._cursor:
            self._cursor = rows[ny][nx]
            self.changed.emit()

    @Slot(str)
    def tap(self, key):
        if not self.covers():
            return
        if key == "back":
            self._back()
        elif key == "cancel":
            self._end("")
        elif key == "logout" and self._locked:
            self.loggingOut.emit()
        elif len(key) == 1 and key.isdigit():
            self._digit(key)

    def _back(self):
        self._typed = self._typed[:-1]
        self.changed.emit()

    def _digit(self, digit):
        if self._wait or len(self._typed) >= DIGITS:
            return
        self._typed += digit
        self._message = ""
        self.changed.emit()
        if len(self._typed) == DIGITS:
            self._submit(self._typed)

    def _submit(self, pin):
        self._typed = ""
        if self._locked:
            if self._checked(self._client.checkLockPin(pin)):
                self._locked = False
                self._message = ""
        elif self._steps[0] == "current":
            if self._checked(self._client.checkLockPin(pin)):
                self._current = pin
                self._steps.pop(0)
                if not self._steps:
                    self._save(None)
        elif self._steps[0] == "new":
            self._new = pin
            self._steps.pop(0)
            self._message = ""
        elif pin != self._new:
            self._steps = ["new", "again"]
            self._new = ""
            self._message = "The PINs didn't match. Enter a new PIN."
        else:
            self._save(pin)
        self.changed.emit()

    def _checked(self, reply):
        if reply.get("ok"):
            self._message = ""
            return True
        self._set_wait(int(reply.get("wait_s") or 0))
        if not self._wait:
            self._message = "Wrong PIN"
        return False

    def _save(self, pin):
        if self._checked(self._client.setLockPin(self._current or None, pin)):
            self._end(DONE[self._mode])

    def _end(self, done):
        self._mode, self._steps = "", []
        self._typed = self._current = self._new = ""
        self._message = "" if not self._wait else self._message
        was = self.available
        self._pin = self._client.lockPinSet()
        if self.available != was:
            self._start_watch()
        self.changed.emit()
        if done:
            self.finished.emit(done)

    def _set_wait(self, seconds):
        self._wait = max(0, seconds)
        if self._wait:
            self._message = f"Too many wrong PINs. Try again in {self._wait} s."
            self._tick.start()
        else:
            self._tick.stop()

    def _count(self):
        self._set_wait(self._wait - 1)
        if not self._wait:
            self._message = ""
        self.changed.emit()

    def _title_now(self):
        if self._locked:
            return "Enter your PIN"
        return self._title

    def _prompt(self):
        return PROMPTS[self._steps[0]] if self._mode and self._steps else ""

    locked = Property(bool, lambda self: self._locked, notify=changed)
    # Settings' PIN prompt is up.
    asking = Property(bool, lambda self: bool(self._mode), notify=changed)
    title = Property(str, _title_now, notify=changed)
    # What the asked PIN is for at this step.
    prompt = Property(str, _prompt, notify=changed)
    # How many digits are typed; the digits never leave this object.
    entered = Property(int, lambda self: len(self._typed), notify=changed)
    # The keypad key under the pad's cursor: "0".."9", "back", "logout" or "cancel".
    cursor = Property(str, lambda self: self._cursor, notify=changed)
    waitS = Property(int, lambda self: self._wait, notify=changed)
    message = Property(str, lambda self: self._message, notify=changed)
    pinSet = Property(bool, lambda self: self._pin, notify=changed)
    # The Universe session with a PIN set: the lock comes up at the start, before a sleep, and from the power menu's Lock.
    available = Property(bool, lambda self: self._session and self._pin, notify=changed)
