import json
import logging

from PySide6.QtCore import QObject, QTimer, Signal, Slot

from ..gamepad import mapping_fields
from ..qt import QVARIANT, Property
from .settings import AdvancedRows, _add, _dig, _group, _row, _to_bus
from .stream import Stream

log = logging.getLogger("universe.controller")

TRIGGERS = ("press", "hold")
HOME_SLOT = "guide"
LIGHT_COLOR_KEY = "controller.light.color"
LIGHT_BRIGHTNESS_KEY = "controller.light.brightness"
LIGHT_LOCKED = "Universe may not change the light: see universe doctor"
LIGHT_STEAM = "While Steam Input holds the pad, Steam sets the light and this colour gives way"
HOME_TEXT = "HOME · press for the menu, hold to go home"
AXES = ("lx", "ly", "rx", "ry", "lt", "rt")
PASSIVE_TEXT = "Macros are running in the game session"
PASSIVE_DETAIL = "Live presses and learning resume when it ends"
RESTART_MS = 2000
RESTART_MAX_MS = 30000

# The walk through a pad's buttons: each in turn, then the sticks' four throws; a step nobody answers within WALK_STEP_MS is skipped.
WALK_STEP_MS = 8000
WALK_ORDER = (
    "south",
    "east",
    "west",
    "north",
    "lb",
    "rb",
    "lt",
    "rt",
    "select",
    "start",
    "guide",
    "ls",
    "rs",
    "dpad_up",
    "dpad_down",
    "dpad_left",
    "dpad_right",
)
WALK_AXES = (("lx", "ls", "left stick right"), ("ly", "ls", "left stick down"), ("rx", "rs", "right stick right"), ("ry", "rs", "right stick down"))
WALK_VERBS = {"lt": "Pull", "rt": "Pull", "ls": "Click", "rs": "Click"}

# [controller] keys behind the page's Advanced row: (key, label, choices, detail).
TIMING_ROWS = [
    ("controller.hold_ms", "Hold length (ms)", ("400", "600", "800", "1000"), "A press this long is a hold; a macro on hold fires then."),
    ("controller.volume_step", "Volume step (%)", ("1", "2", "5", "10"), "How much a volume macro moves the default sink per press, 1 to 100."),
]
TIMING_DEFAULTS = {"controller.hold_ms": 600, "controller.volume_step": 2}
HOME_SUMMONS = ("controller.home_summons", "HOME opens Universe", "HOME pressed in another app brings Universe to the front; off, it does nothing there.")
# [controller.layout] per model: empty follows the print, which the core names per device.
LAYOUT_LABEL = "Nintendo games"
LAYOUT_VALUES = ("", "positional", "xbox")
LAYOUT_CHOICES = ("As printed", "A on the right", "A at the bottom")
LAYOUT_PRINTED = {"positional": "on the right", "xbox": "at the bottom"}
LAYOUT_DETAIL = "Where A sits in Nintendo games on every {name}. As printed, A is {printed}."
# Long enough to feel; the watcher's stop cue is 180 ms.
RUMBLE_TEST_MS = 500
# What a reconnect came to, by the core's outcome.
RECONNECTED = {
    "back": "{name} is back",
    "asleep": "{name} switched itself off: press its PS or HOME button",
    "cable": "{name} is on a cable: pull it out and plug it back in",
    "failed": "{name} could not be reconnected",
}


class Watcher(Stream):
    def __init__(self, parent=None):
        super().__init__(("controller", "watch", "--json", "--wait"), parent)

    # `--keys`' Press, Unpress and Axis: a line as if the child had read it.
    def press(self, slot, down=True):
        self.received.emit({"event": "button", "id": "script", "slot": slot, "code": "", "pressed": bool(down)})

    def axis(self, name, value):
        self.received.emit({"event": "axis", "id": "script", "axis": name, "value": float(value)})


FAKE_COLORS = {"blue": "0000ff", "red": "ff0000", "pink": "ff0080", "off": "000000"}


# The spare button the core gives the assistant on a pad that has one; HOME held on the others.
FAKE_ASK = {"dualsense-edge": "fn_left", "xbox-elite": "paddle_p3", "xbox": "share", "switch-pro": "capture", "steam-deck": "quick"}


class FakeWatcher(QObject):
    received = Signal(object)

    # `still`: the families that read with no rumble, as an 8BitDo in D-input mode does.
    def __init__(self, family="dualsense-edge", unbound=(), still=(), unwritable=(), parent=None):
        super().__init__(parent)
        self._unwritable = set(unwritable)
        self._lights = {}
        self._family = family
        self._unbound = set(unbound)
        self._still = set(still)
        self._families = {}
        self.ident = "event30"
        self.commands = []
        self.started = False

    # `family` may name several, comma-separated: one pad each, event30 up.
    def start(self, families=None):
        self._families = dict(families or {})
        self.started = True
        self.emit({"event": "ready"})
        for n, family in enumerate(f for f in self._family.split(",") if f and f != "none"):
            self.emit(self.device(f"event{30 + n}", family))
        return True

    def device(self, ident="event30", family=None, bus="bluetooth"):
        family = family or self._family.split(",")[0]
        spec = self._families.get(family) or {"name": family, "slots": []}
        slots = {}
        for slot in spec.get("slots") or []:
            codes = [] if slot["id"] in self._unbound else (slot.get("codes") or [])
            slots[slot["id"]] = {"code": codes[0] if codes else None, "bound": bool(codes)}
        east = next((s.get("label") for s in spec.get("slots") or [] if s.get("id") == "east"), "")
        return {
            "event": "device",
            "id": ident,
            "name": spec.get("name") or family,
            "family": family,
            "bus": bus,
            "slots": slots,
            "printed_layout": "positional" if east == "A" else "xbox",
            "rumble": family not in self._still,
            "light": self._light(ident, family),
            "ask": {"slot": FAKE_ASK.get(family, "guide"), "trigger": "press" if family in FAKE_ASK else "hold", "chosen": False},
        }

    # A DualSense or DualShock 4 has a lightbar, at the pad's own blue until a colour is sent.
    def _light(self, ident, family):
        if not family.startswith(("dualsense", "dualshock")):
            return None
        color, brightness = self._lights.get(ident, ("0000ff", 100))
        return {"writable": family not in self._unwritable, "saved": ident in self._lights, "can_save": True, "color": color, "brightness": brightness}

    # A rescan closes every pad and opens it again, as the watcher does.
    def send(self, command):
        self.commands.append(dict(command))
        if command.get("cmd") == "light" and self.started:
            self._lights[command["id"]] = (FAKE_COLORS.get(command["color"], command["color"]), command["brightness"])
            pads = [f for f in self._family.split(",") if f and f != "none"]
            n = int(command["id"].removeprefix("event")) - 30
            self.emit(self.device(command["id"], pads[n]))
        if command.get("cmd") == "rescan" and self.started:
            pads = [f for f in self._family.split(",") if f and f != "none"]
            for n, family in enumerate(pads):
                self.emit({"event": "gone", "id": f"event{30 + n}"})
                self.emit(self.device(f"event{30 + n}", family))
            self.emit({"event": "rescanned", "devices": len(pads), "skipped": []})
        return True

    def emit(self, line):
        self.received.emit(dict(line))

    def press(self, slot, down=True):
        self.emit({"event": "button", "id": self.ident, "slot": slot, "code": "", "pressed": bool(down)})

    def ask(self, down=True):
        slot = FAKE_ASK.get(self._family.split(",")[0], "guide")
        self.emit({"event": "ask", "id": self.ident, "slot": slot, "down": bool(down)})

    def axis(self, name, value):
        self.emit({"event": "axis", "id": self.ident, "axis": name, "value": float(value)})

    def exit(self, code=1):
        self.started = False
        self.emit({"event": "off", "code": code})

    def stop(self):
        self.started = False


# The SDL mapper reads the pad as the watcher does, lettered buttons by their letters: (vendor, product, fields), or None.
def pad_mapping(entry, families):
    if not entry["vendor"] or not entry["sdl"]:
        return None
    family = families.get(entry["family"]) or {}
    labels = {s["id"]: str(s.get("label") or "") for s in family.get("slots") or [] if s.get("id")}
    fields = mapping_fields(entry["sdl"], entry["sdl_axes"], labels)
    return (entry["vendor"], entry["product"], fields) if fields else None


class ControllerScreen(AdvancedRows, QObject):
    gated = True
    devicesChanged = Signal()
    currentChanged = Signal()
    stateChanged = Signal()
    rowsChanged = Signal()
    advancedChanged = Signal()
    statusChanged = Signal()
    testingChanged = Signal()
    buttonPressed = Signal(str, str, bool)
    axisMoved = Signal(str, str, float)
    unknownPressed = Signal(str, str)
    learned = Signal(str, str, str)
    macroNotice = Signal(str)
    screenshotGrabbed = Signal()
    screenshotTaken = Signal(str)
    volumeReported = Signal(object)
    # The assistant's button went down or up on a pad: (pad, slot, down).
    askPressed = Signal(str, str, bool)
    message = Signal(str)
    mapping = Signal(int, int, str)
    walkChanged = Signal()
    walkOffered = Signal(str, str)
    walkOffersPausedChanged = Signal()
    rescanRequested = Signal()

    def __init__(self, client, memory, power, parent=None):
        super().__init__(parent)
        self._client = client
        self._memory = memory
        self._power = power
        self._watcher = None
        self._devices = []
        self._current = ""
        self._state = {}
        self._init_rows()
        self._status = "off"
        self._learning = ""
        self._ask_down = None
        self._ask_shown = False
        self._testing = False
        self._suspended = False
        self._docked = False
        self._passive = False
        self._wanted = ""
        self.restart_ms = RESTART_MS
        self._restart_delay = RESTART_MS
        # A Deck's own controls may never reach the watcher: Steam hides them behind its virtual pad, SDL's hidraw driver takes them from hid-steam.
        self._last_family = str(memory.get("controllerFamily") or ("steam-deck" if getattr(client, "deck", "") else "xbox"))
        self._walk = None
        self._walk_seconds = 0
        self._offered = set()
        self._walk_offers_paused = False
        self._setup_due = None
        self._walk_timer = QTimer(self)
        self._walk_timer.setInterval(1000)
        self._walk_timer.timeout.connect(self._walk_tick)
        client.currentSessionChanged.connect(self._on_session)
        self._rebuild()

    def start(self, watcher):
        self.load()
        self._watcher = watcher
        watcher.received.connect(self._on_event)
        return self._launch()

    def _launch(self):
        if self._watcher is None:
            return False
        if not self._watcher.start(self._families()):
            self._watcher = None
            return False
        if self._suspended:
            self._watcher.send({"cmd": "suspend", "dock": self._docked})
        if self._ask_shown:
            self._watcher.send({"cmd": "ask", "shown": True})
        return True

    def _restart(self):
        if self._watcher is None or self._status != "off":
            return
        if not self._launch():
            self._rebuild()

    def shutdown(self):
        if self._watcher is not None:
            self._watcher.stop()
            self._watcher = None

    @Slot()
    def load(self):
        self._state = dict(self._client.controllerState())
        if self._passive:
            self._enumerate()
        self._rebuild()
        self.stateChanged.emit()

    def _enumerate(self):
        known = {d["id"]: d for d in self._devices}
        devices = [self._entry(p) for p in self._client.controllerPads() if p.get("id")]
        for gone in known.keys() - {d["id"] for d in devices}:
            self._power.forget(gone)
        self._devices = devices
        for device in self._devices:
            # A listing reads no charge: the last one the watcher read stands.
            if device["battery"] is None and device["id"] in known:
                device["battery"] = known[device["id"]]["battery"]
            self._map(device)
            self._power.pad(device["id"], device["name"], device["family"], device["battery"])
        if self._device() is None:
            self._current = self._devices[0]["id"] if self._devices else ""
            if self._devices:
                self._remember(self._devices[0]["family"])
            self.currentChanged.emit()
        self.devicesChanged.emit()

    @staticmethod
    def _entry(line):
        ident = str(line.get("id") or "")
        return {
            "id": ident,
            "name": str(line.get("name") or ident),
            "family": str(line.get("family") or "generic"),
            "bus": str(line.get("bus") or ""),
            "vendor": int(line.get("vendor") or 0),
            "product": int(line.get("product") or 0),
            "slots": dict(line.get("slots") or {}),
            "axes": dict(line.get("axes") or {}),
            "sdl": dict(line.get("sdl") or {}),
            "sdl_axes": dict(line.get("sdl_axes") or {}),
            "printed_layout": str(line.get("printed_layout") or "xbox"),
            "battery": dict(line["battery"]) if isinstance(line.get("battery"), dict) else None,
            "rumble": bool(line.get("rumble")),
            "light": dict(line["light"]) if isinstance(line.get("light"), dict) else None,
            "ask": dict(line["ask"]) if isinstance(line.get("ask"), dict) else None,
        }

    def _map(self, entry):
        mapped = pad_mapping(entry, self._families())
        if mapped:
            self.mapping.emit(*mapped)

    def _families(self):
        return {f["id"]: f for f in self._state.get("families") or [] if f.get("id")}

    def _presets(self):
        return {p["id"]: p for p in self._state.get("presets") or [] if p.get("id")}

    def _macro(self, family, slot, trigger):
        for m in self._state.get("macros") or []:
            if m.get("button") == slot and m.get("trigger") == trigger and m.get("family") in (family, "*"):
                return dict(m, label=self._label(m))
        return None

    def _device(self, ident=None):
        ident = self._current if ident is None else ident
        return next((d for d in self._devices if d["id"] == ident), None)

    def _remember(self, family):
        if not family:
            return
        self._last_family = family
        self._memory.set("controllerFamily", family)

    def _on_event(self, line):
        kind = line.get("event")
        ident = str(line.get("id") or "")
        if kind == "device":
            self._upsert(line)
        elif kind == "gone":
            self._remove(ident)
            if self._ask_down and self._ask_down[0] == ident:
                slot, self._ask_down = self._ask_down[1], None
                self.askPressed.emit(ident, slot, False)
        elif kind == "battery":
            device = self._device(ident)
            if device is not None:
                device["battery"] = {"percent": int(line.get("percent") or 0), "charging": bool(line.get("charging"))}
                self._power.report(ident, device["battery"])
        elif kind == "button":
            self.buttonPressed.emit(ident, str(line.get("slot") or ""), bool(line.get("pressed")))
        elif kind == "ask":
            self._ask_down = (ident, str(line.get("slot") or "")) if line.get("down") else None
            self.askPressed.emit(ident, str(line.get("slot") or ""), bool(line.get("down")))
        elif kind == "axis":
            axis = str(line.get("axis") or "")
            if axis in AXES:
                self.axisMoved.emit(ident, axis, float(line.get("value") or 0.0))
        elif kind == "unknown":
            self.unknownPressed.emit(ident, str(line.get("code") or ""))
        elif kind == "hud":
            self.macroNotice.emit(self._hud_notice(line))
        elif kind == "screenshot" and line.get("phase") == "grabbed":
            self.screenshotGrabbed.emit()
        elif kind == "screenshot":
            self.screenshotTaken.emit(str(line.get("path") or ""))
        elif kind == "volume":
            self.volumeReported.emit({"percent": int(line.get("percent") or 0), "muted": bool(line.get("muted")), "output": str(line.get("output") or "")})
        elif kind == "rescanned":
            found = int(line.get("devices") or 0)
            self.macroNotice.emit(f"{found} controller{'' if found == 1 else 's'} found" if found else "No controller found")
        elif kind == "learned":
            self._learned(line)
        elif kind == "learn_timeout":
            if self._walk is not None:
                self._walk_skip()
            elif self._stop_learning():
                self.message.emit("No button pressed: learning stopped")
        elif kind == "error":
            self._stop_learning()
            self._stop_walk()
            self.message.emit(str(line.get("message") or "Controller error"))
        elif kind in ("waiting", "ready", "off"):
            self._status = kind
            if kind == "waiting":
                self._passive = True
                self._stop_testing()
                self._enumerate()
            elif kind == "ready":
                self._restart_delay = self.restart_ms
                if self._passive:
                    self._passive = False
                    self._clear_devices()
            else:
                self._passive = False
                self._stop_learning()
                self._stop_walk()
                self._stop_testing()
                self._clear_devices()
            self._rebuild()
            self.statusChanged.emit()
            if kind == "off" and self._watcher is not None:
                QTimer.singleShot(self._restart_delay, self._restart)
                self._restart_delay = min(max(self._restart_delay, 1) * 2, RESTART_MAX_MS)

    @staticmethod
    def _hud_notice(line):
        shown = line.get("shown")
        if shown is None:
            return str(line.get("error") or "MangoHud: no game running")
        title = str(line.get("title") or "")
        return f"MangoHud {'shown' if shown else 'hidden'}" + (f" · {title}" if title else "")

    def _stop_learning(self):
        if not self._learning:
            return False
        self._learning = ""
        self.statusChanged.emit()
        return True

    def _stop_testing(self):
        if not self._testing:
            return False
        self._testing = False
        if self._watcher is not None:
            self._watcher.send({"cmd": "axes", "on": False})
        self.testingChanged.emit()
        return True

    def _clear_devices(self):
        for device in self._devices:
            self._power.forget(device["id"])
        self._devices = []
        self._current = ""
        self.currentChanged.emit()
        self.devicesChanged.emit()

    def _upsert(self, line):
        ident = str(line.get("id") or "")
        entry = self._entry(line)
        self._map(entry)
        self._power.pad(ident, entry["name"], entry["family"], entry["battery"])
        for i, d in enumerate(self._devices):
            if d["id"] == ident:
                self._devices[i] = entry
                break
        else:
            self._devices.append(entry)
        if self._device() is None or (self._wanted and entry["name"] == self._wanted):
            self._current = ident
            self._wanted = ""
            self.currentChanged.emit()
        if self._current == ident:
            self._remember(entry["family"])
        self._rebuild()
        self.devicesChanged.emit()
        self._offer(entry)

    def _set_walk_offers_paused(self, paused):
        if self._walk_offers_paused == paused:
            return
        self._walk_offers_paused = paused
        self.walkOffersPausedChanged.emit()
        if not paused:
            QTimer.singleShot(0, self._offer_connected)

    # The first-run setup holds every offer from the start, before a look has opened it: `due()` while it has still to run.
    def holdOffersForSetup(self, due):
        self._setup_due = due

    def releaseOffersForSetup(self):
        if self._setup_due is not None:
            self._setup_due = None
            QTimer.singleShot(0, self._offer_connected)

    def _playing(self):
        current = self._client.currentSession
        return bool(current and current.get("session_id"))

    def _on_session(self):
        if not self._playing():
            QTimer.singleShot(0, self._offer_connected)

    def _offer_connected(self):
        for entry in self._devices:
            self._offer(entry)

    # A family seen for the first time, with nothing learned for it yet, gets the walk offered once: accepted or declined, it is remembered.
    def _offer(self, entry):
        family = entry["family"]
        if (
            self._walk_offers_paused
            or self._playing()
            or (self._setup_due is not None and self._setup_due())
            or family in self._offered
            or self._status != "ready"
            or self._passive
            or self._walk is not None
            or family not in self._families()
        ):
            return
        self._offered.add(family)
        if family in (self._memory.get("controllerWalks") or {}) or _dig(self._client.config(), f"controller.buttons.{family}") not in (None, ""):
            return
        self.walkOffered.emit(family, entry["name"])

    def _remove(self, ident):
        gone = self._device(ident)
        if gone is None:
            return
        self._devices = [d for d in self._devices if d["id"] != ident]
        self._power.forget(ident)
        if self._walk is not None and self._walk["id"] == ident:
            self._stop_walk()
            self.message.emit("Controller gone: setup stopped")
        if self._current == ident:
            self._wanted = gone["name"] if self._devices else ""
            self._current = self._devices[0]["id"] if self._devices else ""
            if self._devices:
                self._remember(self._devices[0]["family"])
            else:
                self._stop_testing()
            self.currentChanged.emit()
        if not self._devices:
            self._stop_learning()
        self._rebuild()
        self.devicesChanged.emit()

    def _learned(self, line):
        family, slot, code = str(line.get("family") or ""), str(line.get("slot") or ""), str(line.get("code") or "")
        axis = str(line.get("axis") or "")
        previous = line.get("from")
        for device in self._devices:
            if device["family"] != family:
                continue
            if axis:
                device["axes"][axis] = code
                continue
            device["slots"][slot] = {"code": code, "bound": True}
            if previous and previous != slot:
                device["slots"][previous] = {"code": None, "bound": False}
        self._stop_learning()
        # The watcher wrote config.toml from its own process; this one's core rereads it first.
        self._client.reloadSettings()
        self.load()
        if self._walk is not None:
            self._walk_learned(self._walk, slot, axis, previous, code)
        elif not axis:
            self.learned.emit(family, slot, code)

    # The walk: one learn per step, the answer or the timeout moving it on; the tally goes out as a message at the end.
    def _walk_steps(self, device):
        family = self._families().get(device["family"]) or {}
        specs = {s["id"]: s for s in family.get("slots") or [] if s.get("id")}
        order = [s for s in WALK_ORDER if s in specs] + [s["id"] for s in family.get("slots") or [] if s.get("extra")]
        steps = []
        for slot in order:
            label = str(specs[slot].get("label") or slot)
            steps.append({"slot": slot, "axis": "", "art": slot, "label": label, "prompt": f"{WALK_VERBS.get(slot, 'Press')} {label}"})
        for role, stick, throw in WALK_AXES:
            if role in device["axes"]:
                steps.append({"slot": "", "axis": role, "art": stick, "label": throw, "prompt": f"Hold the {throw}"})
        return steps

    def _send(self, command):
        if self._watcher is not None:
            self._watcher.send(command)

    def _walk_send(self, walk):
        step = walk["steps"][walk["index"]]
        self._learning = step["art"]
        self._walk_seconds = WALK_STEP_MS // 1000
        # The axes this walk has placed do not answer the next: the stick just let go swings back through the threshold.
        target = {"axis": step["axis"], "except": walk["axes"]} if step["axis"] else {"slot": step["slot"]}
        self._send({"cmd": "learn", "id": walk["id"], **target})
        self._walk_timer.start()
        self.statusChanged.emit()
        self.walkChanged.emit()

    def _walk_tick(self):
        if self._walk is None:
            return
        self._walk_seconds -= 1
        if self._walk_seconds <= 0:
            self._send({"cmd": "cancel"})
            self._walk_skip()
        else:
            self.walkChanged.emit()

    def _walk_skip(self):
        walk = self._walk
        if walk is None:
            return
        step = walk["steps"][walk["index"]]
        walk["missed"].append(step["label"])
        walk["history"].append({"missed": step["label"]})
        self._walk_advance(walk)

    def _walk_learned(self, walk, slot, axis, previous, code):
        step = walk["steps"][walk["index"]]
        if (slot, axis) != (step["slot"], step["axis"]):
            return
        if axis:
            walk["axes"].append(code.rstrip("-"))
        found = walk["found"]
        stolen = None
        if previous and previous in found:
            stolen = next((s["label"] for s in walk["steps"] if s["slot"] == previous), previous)
            self.message.emit(f"That button was {stolen}: it is {step['label']} now")
            found.remove(previous)
            walk["missed"].append(stolen)
        found.append(slot or axis)
        walk["history"].append({"slot": slot, "axis": axis, "code": code, "from": previous, "stolen": stolen})
        self._walk_advance(walk)

    # Back one step: what the step took is given back — the code to the slot it came from, or unbound — and the step asked again.
    # An axis is not undone: the next answer replaces it.
    def _walk_undo(self, walk, record):
        if "missed" in record:
            walk["missed"].remove(record["missed"])
            return
        walk["found"].remove(record["slot"] or record["axis"])
        if record["axis"]:
            walk["axes"].pop()
            return
        if record["stolen"]:
            walk["missed"].remove(record["stolen"])
            walk["found"].append(record["from"])
        family, code = walk["family"], record["code"]
        self._client.controllerSetButton(family, record["slot"], [c for c in self._codes(family, record["slot"]) if c != code])
        if record["from"]:
            self._client.controllerSetButton(family, record["from"], [code] + [c for c in self._codes(family, record["from"]) if c != code])
        self.load()
        self.reload()

    def _codes(self, family, slot):
        spec = next((s for s in (self._families().get(family) or {}).get("slots") or [] if s.get("id") == slot), {})
        return [str(c) for c in spec.get("codes") or []]

    # Cancel: every slot back to the codes it had when the walk began, every stick learned again or forgotten.
    def _walk_restore(self, walk):
        family, before = walk["family"], walk["before"]
        changed = False
        for slot, codes in before["buttons"].items():
            if self._codes(family, slot) != codes:
                self._client.controllerSetButton(family, slot, codes)
                changed = True
        axes = _dig(self._client.config(), f"controller.axes.{family}") or {}
        for role in sorted(set(axes) | set(before["axes"])):
            if axes.get(role) != before["axes"].get(role):
                self._client.setConfig(f"controller.axes.{family}.{role}", str(before["axes"].get(role) or ""))
                changed = True
        if changed:
            self.load()
            self.reload()

    def _walk_advance(self, walk):
        self._walk_timer.stop()
        walk["index"] += 1
        if walk["index"] < len(walk["steps"]):
            self._walk_send(walk)
            return
        self._stop_walk()
        self._remember_walk(walk["family"], "done")
        missed = walk["missed"]
        tally = f"{len(walk['found'])} set up"
        if missed:
            tally += f", {len(missed)} skipped: " + ", ".join(missed)
        self.message.emit(f"{walk['name']}: {tally}")

    def _remember_walk(self, family, outcome):
        walks = dict(self._memory.get("controllerWalks") or {})
        walks[family] = outcome
        self._memory.set("controllerWalks", walks)

    def _stop_walk(self):
        if self._walk is None:
            return False
        self._walk_timer.stop()
        self._walk = None
        self._walk_seconds = 0
        self._stop_learning()
        self.walkChanged.emit()
        return True

    def _label(self, macro):
        action = str(macro.get("action") or "")
        if action == "keys":
            return str(macro.get("keys") or "Key combo")
        if action == "command":
            return "Command"
        return str(self._presets().get(action, {}).get("label") or action)

    def _display(self, bound, press, hold):
        if not bound:
            return "Unbound"
        parts = []
        if press:
            parts.append("Press · " + self._label(press))
        if hold:
            parts.append("Hold · " + self._label(hold))
        return " / ".join(parts) or "—"

    def _rebuild(self):
        rows, groups = [], []
        config = self._client.config()
        device = self._device()
        if device is None and self._status == "off" and self._watcher is not None:
            rows.append(_row("Controller", "", "Controller macros stopped", "info", False, detail="Restarting"))
            groups.append(_group("Controller", [0]))
        elif device is None:
            rows.append(_row("Controller", "", "No controller connected", "info", False))
            groups.append(_group("Controller", [0]))
        else:
            family = self._families().get(device["family"])
            if family is not None:
                slots = list(family.get("slots") or [])
                slots = [s for s in slots if s.get("extra")] + [s for s in slots if not s.get("extra")]
                name = str(family.get("name") or device["name"])
            else:
                slots = [{"id": s, "label": s.replace("_", " ").capitalize(), "codes": [], "extra": True} for s in device["slots"]]
                name = device["name"]
            if self._passive:
                rows.append(_row(name, "", PASSIVE_TEXT, "info", False))
            if len(self._devices) > 1:
                names = [d["name"] for d in self._devices]
                rows.append(_row(name, "device", "Controller", "enum", device["name"], choices=names))
            if self._status == "ready" and not self._passive:
                row = _row(name, "test", "Test the buttons", "action", "")
                row.update(display="", family=device["family"], icon="gamepad", action="Start")
                rows.append(row)
                row = _row(name, "walk", "Set up the buttons", "action", "Press each one in turn")
                row.update(display="", family=device["family"], icon="gamepad", action="Start")
                rows.append(row)
                if device["rumble"]:
                    row = _row(name, "rumble", "Test vibration", "action", "")
                    row.update(display="", family=device["family"], icon="gamepad", action="Start")
                    rows.append(row)
            rows.extend(self._light_rows(device, name))
            rows.append(self._layout_row(device, name, config))
            for slot in slots:
                binding = device["slots"].get(slot["id"]) or {}
                bound = bool(binding.get("bound"))
                home = slot["id"] == HOME_SLOT
                press = None if home else self._macro(device["family"], slot["id"], "press")
                hold = None if home else self._macro(device["family"], slot["id"], "hold")
                display = HOME_TEXT if home and bound else self._display(bound, press, hold)
                row = _row(name, slot["id"], str(slot.get("label") or slot["id"]), "action", display)
                row.update(
                    slot=slot["id"],
                    family=device["family"],
                    bound=bound,
                    code=str(binding.get("code") or ""),
                    extra=bool(slot.get("extra")),
                    press=press,
                    hold=hold,
                    home=home,
                    action="Configure",
                )
                rows.append(row)
            groups.append(_group(name, list(range(len(rows)))))
        for key, label, choices, detail in TIMING_ROWS:
            value = _dig(config, key)
            row = _row("Timing", key, label, "int", str(TIMING_DEFAULTS[key] if value in (None, "") else value), choices, detail=detail, advanced=True)
            _add(rows, groups, "Timing", row, caps=True)
        key, label, detail = HOME_SUMMONS
        _add(rows, groups, "HOME", _row("HOME", key, label, "bool", _dig(config, key) is not False, detail=detail, advanced=True), caps=True)
        self._set_rows(rows, groups)

    # The override is the model's: every pad of the family follows it.
    def _layout_row(self, device, name, config):
        family = device["family"]
        chosen = str(_dig(config, f"controller.layout.{family}") or "")
        value = LAYOUT_CHOICES[LAYOUT_VALUES.index(chosen)] if chosen in LAYOUT_VALUES else LAYOUT_CHOICES[0]
        printed = LAYOUT_PRINTED.get(device["printed_layout"], LAYOUT_PRINTED["xbox"])
        row = _row(name, f"controller.layout.{family}", LAYOUT_LABEL, "enum", value, LAYOUT_CHOICES, detail=LAYOUT_DETAIL.format(name=name, printed=printed))
        row.update(choiceValues=list(LAYOUT_VALUES), family=family)
        return row

    def _light_rows(self, device, name):
        light = device["light"]
        if light is None or self._passive or self._status != "ready":
            return []
        palette = [p for p in self._state.get("light_palette") or [] if p.get("id")]
        steps = [int(p) for p in self._state.get("light_brightness") or []]
        if not palette or not steps:
            return []
        color = str(light.get("color") or "")
        shown = next((p["label"] for p in palette if p.get("color") == color), "#" + color if color else "")
        percent = int(light.get("brightness") or 100)
        nearest = min(steps, key=lambda step: abs(step - percent))
        detail = LIGHT_LOCKED if not light.get("writable") else LIGHT_STEAM
        color_row = _row(name, LIGHT_COLOR_KEY, "Light colour", "enum", shown, [p["label"] for p in palette], detail=detail)
        color_row.update(choiceValues=[p["id"] for p in palette])
        bright_row = _row(name, LIGHT_BRIGHTNESS_KEY, "Light brightness", "enum", f"{nearest}%", [f"{step}%" for step in steps], detail=detail)
        bright_row.update(choiceValues=[str(step) for step in steps])
        return [color_row, bright_row]

    def _set_light(self, key, value):
        device = self._device()
        light = device["light"] if device else None
        if device is None or light is None or self._watcher is None or not light.get("writable"):
            self.message.emit(LIGHT_LOCKED)
            return False
        color = str(light.get("color") or "")
        percent = int(light.get("brightness") or 100)
        if key == LIGHT_COLOR_KEY:
            color = str(value)
        else:
            percent = int(value)
        return bool(self._watcher.send({"cmd": "light", "id": device["id"], "color": color, "brightness": percent}))

    @Slot(int, result="QVariant")
    def row(self, index):
        return self._row_at(index)

    @Slot(str, str, result=int)
    def reveal(self, key, module=""):
        return self._reveal(key, module)

    @Slot(int, "QVariant", result=bool)
    def setValue(self, index, value):
        row = self.row(index)
        if row.get("key") in (LIGHT_COLOR_KEY, LIGHT_BRIGHTNESS_KEY):
            return self._set_light(row["key"], _to_bus(row, value))
        if str(row.get("key") or "").startswith("controller."):
            if not self._client.setConfig(row["key"], _to_bus(row, value)):
                return False
            self.load()
            return True
        if row.get("key") != "device":
            return False
        device = next((d for d in self._devices if d["name"] == str(value)), None)
        if device is None:
            return False
        self.setCurrent(device["id"])
        return True

    @Slot(int)
    def toggle(self, index):
        row = self.row(index)
        if row.get("type") == "bool":
            self.setValue(index, not row.get("value"))

    # Find controllers: the watcher closes and opens every pad, nodes it passed over included, and the launcher's SDL lists them again.
    @Slot()
    def rescan(self):
        self._send({"cmd": "rescan"})
        self.rescanRequested.emit()

    # A Bluetooth pad dropped and brought back, a cable's told to be re-plugged; the outcome comes as a notice.
    @Slot(str, result=bool)
    def reconnect(self, ident):
        device = self._device(ident)
        if device is None:
            return False
        name = device["name"]
        self._client.controllerReconnectAsync(ident, lambda outcomes: self._reconnected(name, outcomes))
        return True

    def _reconnected(self, name, outcomes):
        outcome = str((outcomes[0] if outcomes else {}).get("outcome") or "failed")
        self.macroNotice.emit(RECONNECTED.get(outcome, RECONNECTED["failed"]).format(name=name))

    @Slot(str, str, str, str, str, result=bool)
    def bind(self, slot, trigger, action, keys, command):
        device = self._device()
        if device is None:
            self.message.emit("No controller connected")
            return False
        if trigger not in TRIGGERS or not action:
            return False
        if slot == HOME_SLOT:
            self.message.emit("Guide is HOME: a press opens the menu, a hold goes home")
            return False
        if self._presets().get(action, {}).get("hold_only") and trigger != "hold":
            self.message.emit(self._presets()[action].get("label", action) + " only fires on a hold")
            return False
        payload = {"family": device["family"], "button": slot, "trigger": trigger, "action": action, "keys": keys or "", "command": command or ""}
        if not self._client.controllerBind(json.dumps(payload)):
            return False
        self.load()
        self.reload()
        return True

    @Slot(str, str, result=bool)
    def unbind(self, slot, trigger):
        device = self._device()
        if device is None:
            return False
        if not self._client.controllerUnbind(device["family"], slot, trigger or ""):
            return False
        self.load()
        self.reload()
        return True

    @Slot(str, result=bool)
    def learn(self, slot):
        device = self._device()
        if device is None or self._watcher is None:
            self.message.emit("No controller connected")
            return False
        if self._passive or self._status != "ready":
            self.message.emit(PASSIVE_DETAIL if self._passive else "Controller macros are not running")
            return False
        self._learning = slot
        self.statusChanged.emit()
        return bool(self._watcher.send({"cmd": "learn", "id": device["id"], "slot": slot}))

    @Slot(result=bool)
    def rumble(self):
        device = self._device()
        if device is None or self._watcher is None or self._passive or self._status != "ready":
            self.message.emit(PASSIVE_DETAIL if self._passive else "No controller connected")
            return False
        return bool(self._watcher.send({"cmd": "rumble", "id": device["id"], "ms": RUMBLE_TEST_MS}))

    @Slot()
    def cancelLearn(self):
        if self._walk is not None:
            self.finishWalk()
        elif self._stop_learning() and self._watcher is not None:
            self._watcher.send({"cmd": "cancel"})

    @Slot(result=bool)
    def startWalk(self):
        device = self._device()
        if device is None or self._watcher is None:
            self.message.emit("No controller connected")
            return False
        if self._passive or self._status != "ready":
            self.message.emit(PASSIVE_DETAIL if self._passive else "Controller macros are not running")
            return False
        steps = self._walk_steps(device)
        if not steps:
            self.message.emit("Nothing to set up on this controller")
            return False
        self._stop_testing()
        self.cancelLearn()
        self._offered.add(device["family"])
        family = device["family"]
        before = {
            "buttons": {s["id"]: self._codes(family, s["id"]) for s in (self._families().get(family) or {}).get("slots") or [] if s.get("id")},
            "axes": dict(_dig(self._client.config(), f"controller.axes.{family}") or {}),
        }
        self._walk = {
            "id": device["id"],
            "family": family,
            "name": device["name"],
            "before": before,
            "steps": steps,
            "index": 0,
            "found": [],
            "missed": [],
            "axes": [],
            "history": [],
        }
        self._walk_send(self._walk)
        return True

    @Slot()
    def finishWalk(self):
        walk = self._walk
        if walk is None:
            return
        self._send({"cmd": "cancel"})
        self._stop_walk()
        found = len(walk["found"])
        self.message.emit(f"{walk['name']}: {found} set up, the rest as they were" if found else f"{walk['name']}: nothing set up")

    @Slot()
    def cancelWalk(self):
        walk = self._walk
        if walk is None:
            return
        self._send({"cmd": "cancel"})
        self._stop_walk()
        self._walk_restore(walk)
        self.message.emit("Setup canceled, nothing changed")

    @Slot()
    def skipStep(self):
        if self._walk is None:
            return
        self._send({"cmd": "cancel"})
        self._walk_skip()

    @Slot(result=bool)
    def backStep(self):
        walk = self._walk
        if walk is None or walk["index"] == 0:
            return False
        self._send({"cmd": "cancel"})
        self._walk_timer.stop()
        walk["index"] -= 1
        self._walk_undo(walk, walk["history"].pop())
        self._walk_send(walk)
        return True

    @Slot(str)
    def declineWalk(self, family):
        self._remember_walk(family, "declined")

    def _walk_step(self):
        if self._walk is None:
            return {}
        step = dict(self._walk["steps"][self._walk["index"]])
        step.update(index=self._walk["index"] + 1, count=len(self._walk["steps"]), seconds=self._walk_seconds, back=self._walk["index"] > 0)
        return step

    @Slot(bool, result=bool)
    def setTesting(self, on):
        if not on:
            return self._stop_testing()
        if self._testing:
            return True
        if self._device() is None or self._watcher is None or self._passive or self._status != "ready":
            self.message.emit(PASSIVE_DETAIL if self._passive else "No controller connected")
            return False
        self._testing = True
        self._watcher.send({"cmd": "axes", "on": True})
        self.testingChanged.emit()
        return True

    # `dock`: the presets marked docked (volume, mute, MangoHud) still fire.
    @Slot()
    def suspend(self, dock=False):
        self._suspended = True
        self._docked = bool(dock)
        if self._watcher is not None:
            self._watcher.send({"cmd": "suspend", "dock": self._docked})

    @Slot()
    def resume(self):
        self._suspended = False
        self.cancelLearn()
        self._stop_walk()
        self._stop_testing()
        if self._watcher is not None:
            self._watcher.send({"cmd": "resume"})

    # An answer is on screen: a tap of the assistant's button is the launcher's too.
    def askShown(self, shown):
        self._ask_shown = bool(shown)
        if self._watcher is not None:
            self._watcher.send({"cmd": "ask", "shown": bool(shown)})

    def _ask_of(self, ident=None):
        return (self._device(ident) or {}).get("ask") or {}

    def askTrigger(self, ident):
        return str(self._ask_of(ident).get("trigger") or "press")

    def askSlot(self):
        return str(self._ask_of().get("slot") or "")

    # What acts on a card over the game: its button, else HOME; "" with no pad.
    def askKey(self):
        return self.askSlot() or (HOME_SLOT if self._device() else "")

    # The buttons of the pad in hand that can ask: its extra ones, then the two no game holds.
    def askButtons(self):
        device = self._device()
        family = self._families().get(device["family"]) if device else None
        if not device or not family:
            return None
        slots = {s["id"]: str(s.get("label") or s["id"]) for s in family.get("slots") or [] if s.get("id")}
        extra = [s["id"] for s in family.get("slots") or [] if s.get("extra") and s.get("id")]
        ask = self._ask_of()
        return {
            "family": family["id"],
            "name": str(device.get("name") or family.get("name") or ""),
            "chosen": str((self._state.get("ask") or {}).get(family["id"]) or ""),
            "automatic": "" if ask.get("chosen") else slots.get(str(ask.get("slot") or ""), ""),
            "buttons": [{"id": s, "label": slots[s]} for s in (*extra, "select", "guide") if s in slots],
        }

    def asksWith(self, slot, chosen=False):
        ask = self._ask_of()
        return ask.get("slot") == slot and (bool(ask.get("chosen")) or (not chosen and bool(self._client.askReady().get("on"))))

    def focusLost(self):
        self.cancelLearn()
        self._stop_walk()
        self._stop_testing()

    @Slot(str, result=bool)
    def run(self, action, keys=""):
        if self._watcher is None or self._status != "ready":
            return False
        return bool(self._watcher.send({"cmd": "run", "action": action, "keys": keys}))

    def reload(self):
        if self._watcher is not None:
            self._watcher.send({"cmd": "reload"})

    @Slot(str, result=bool)
    def setFamily(self, family):
        if family not in self._families():
            return False
        self._remember(family)
        self._rebuild()
        self.devicesChanged.emit()
        return True

    def setCurrent(self, ident):
        device = self._device(ident)
        if device is None or ident == self._current:
            return
        self._current = ident
        self._wanted = ""
        self._remember(device["family"])
        self.cancelLearn()
        self._stop_walk()
        self._stop_testing()
        self._rebuild()
        self.currentChanged.emit()
        self.devicesChanged.emit()

    def _family(self):
        device = self._device()
        return device["family"] if device is not None else self._last_family

    def _unbound(self):
        return [r["slot"] for r in self._rows if "slot" in r and not r["bound"]]

    devices = Property(list, lambda self: [dict(d) for d in self._devices], notify=devicesChanged)
    current = Property(str, lambda self: self._current, setCurrent, notify=currentChanged)
    state = Property(QVARIANT, lambda self: dict(self._state), notify=stateChanged)
    presets = Property(list, lambda self: list(self._state.get("presets") or []), notify=stateChanged)
    rows = Property(list, lambda self: list(self._rows), notify=rowsChanged)
    groups = Property(list, AdvancedRows._shown_groups, notify=rowsChanged)
    showAdvanced = Property(bool, lambda self: self._show_advanced, AdvancedRows._set_show_advanced, notify=advancedChanged)
    count = Property(int, lambda self: len(self._rows), notify=rowsChanged)
    unboundSlots = Property(list, _unbound, notify=rowsChanged)
    family = Property(str, _family, notify=devicesChanged)
    # False while `family` is only the fallback, no pad ever seen: a look may show its own console's glyphs then.
    seen = Property(bool, lambda self: bool(self._devices or self._memory.get("controllerFamily") or getattr(self._client, "deck", "")), notify=devicesChanged)
    families = Property(
        "QVariantList", lambda self: [{"id": f["id"], "name": f.get("name") or f["id"]} for f in self._families().values()], notify=stateChanged
    )
    connected = Property(bool, lambda self: self._device() is not None, notify=devicesChanged)
    status = Property(str, lambda self: self._status, notify=statusChanged)
    passive = Property(bool, lambda self: self._passive, notify=statusChanged)
    learning = Property(str, lambda self: self._learning, notify=statusChanged)
    testing = Property(bool, lambda self: self._testing, notify=testingChanged)
    walking = Property(bool, lambda self: self._walk is not None, notify=walkChanged)
    walkStep = Property(QVARIANT, _walk_step, notify=walkChanged)
    walkOffersPaused = Property(bool, lambda self: self._walk_offers_paused, _set_walk_offers_paused, notify=walkOffersPausedChanged)
