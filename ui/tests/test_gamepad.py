import os
import struct
from types import SimpleNamespace

import pytest
from looks import CONSOLES
from PySide6.QtCore import QCoreApplication, QEvent, QObject, Qt
from PySide6.QtGui import QGuiApplication, QWindow
from uitest import record, until

from universe_ui import gamepad
from universe_ui.gamepad import Mapper


class Clock:
    def __init__(self):
        self.now = 100.0

    def __call__(self):
        return self.now


def test_buttons_map_to_theme_keys():
    m = Mapper(Clock())
    assert m.button(gamepad.BTN_A, True) == [(Qt.Key.Key_Return, True, False)]
    assert m.button(gamepad.BTN_A, True) == []
    assert m.button(gamepad.BTN_A, False) == [(Qt.Key.Key_Return, False, False)]
    assert m.button(gamepad.BTN_A, False) == []
    assert m.button(gamepad.BTN_BACK, True) == []


def test_axis_hysteresis():
    m = Mapper(Clock())
    assert m.axis(gamepad.AXIS_LEFTX, 32767) == [(Qt.Key.Key_Right, True, False)]
    assert m.axis(gamepad.AXIS_LEFTX, 12000) == []
    assert m.axis(gamepad.AXIS_LEFTX, 5000) == [(Qt.Key.Key_Right, False, False)]
    assert m.axis(gamepad.AXIS_LEFTX, -32767) == [(Qt.Key.Key_Left, True, False)]
    assert m.axis(gamepad.AXIS_LEFTX, 32767) == [(Qt.Key.Key_Left, False, False), (Qt.Key.Key_Right, True, False)]
    assert m.axis(gamepad.AXIS_LEFTY, -30000) == [(Qt.Key.Key_Up, True, False)]
    assert m.axis(gamepad.AXIS_TRIGGERRIGHT, 30000) == [(Qt.Key.Key_PageDown, True, False)]
    assert m.axis(gamepad.AXIS_TRIGGERLEFT, 30000) == [(Qt.Key.Key_PageUp, True, False)]
    assert m.axis(gamepad.AXIS_TRIGGERRIGHT, 0) == [(Qt.Key.Key_PageDown, False, False)]
    assert m.axis(gamepad.AXIS_RIGHTX, 32767) == []


def test_right_stick_vertical_pages_and_repeats():
    clock = Clock()
    m = Mapper(clock)
    assert m.axis(gamepad.AXIS_RIGHTY, 30000) == [(Qt.Key.Key_BracketRight, True, False)]
    assert m.axis(gamepad.AXIS_RIGHTY, 12000) == []
    clock.now += gamepad.REPEAT_DELAY + 0.01
    assert m.tick() == [(Qt.Key.Key_BracketRight, True, True)]
    assert m.axis(gamepad.AXIS_RIGHTY, 0) == [(Qt.Key.Key_BracketRight, False, False)]
    assert m.axis(gamepad.AXIS_RIGHTY, -30000) == [(Qt.Key.Key_BracketLeft, True, False)]
    assert m.stick(gamepad.AXIS_RIGHTY, -30000) is None


def test_right_stick_is_analog_past_the_deadzone():
    m = Mapper(Clock())
    assert m.stick(gamepad.AXIS_LEFTX, 32767) is None
    assert m.stick(gamepad.AXIS_RIGHTX, 3000) is None
    assert m.stick(gamepad.AXIS_RIGHTX, 32767) == ("rightX", 1.0)
    assert m.stick(gamepad.AXIS_RIGHTX, 32767) is None
    name, value = m.stick(gamepad.AXIS_RIGHTX, -16384)
    assert name == "rightX" and -0.40 < value < -0.38
    assert m.stick(gamepad.AXIS_RIGHTX, 1000) == ("rightX", 0.0)
    assert m.axis(gamepad.AXIS_RIGHTX, 32767) == []


def test_autorepeat_only_for_arrows():
    clock = Clock()
    m = Mapper(clock)
    m.button(gamepad.BTN_DPAD_RIGHT, True)
    m.button(gamepad.BTN_A, True)
    assert m.tick() == []
    clock.now += gamepad.REPEAT_DELAY + 0.01
    assert m.tick() == [(Qt.Key.Key_Right, True, True)]
    assert m.tick() == []
    clock.now += gamepad.REPEAT_INTERVAL + 0.01
    assert m.tick() == [(Qt.Key.Key_Right, True, True)]
    m.button(gamepad.BTN_DPAD_RIGHT, False)
    clock.now += 1
    assert m.tick() == []


# Without labels a pad goes by position.
def test_mapping_fields_follow_the_letters_and_the_positions():
    digital = {"south": "b0", "east": "b1", "lt": "b8"}
    assert gamepad.mapping_fields(digital, {"lx": "a0"}, {}) == "a:b0,b:b1,lefttrigger:b8,leftx:a0"
    assert gamepad.mapping_fields({}, {}, {}) == ""


def test_covering_releases_what_was_held():
    m = Mapper(Clock())
    m.button(gamepad.BTN_A, True)
    m.axis(gamepad.AXIS_LEFTX, 32767)
    assert m.release_all() == [(Qt.Key.Key_Return, False, False), (Qt.Key.Key_Right, False, False)]
    assert m.held == {} and m.release_all() == []
    assert m.axis(gamepad.AXIS_LEFTX, 32767) == [(Qt.Key.Key_Right, True, False)], "the axis is forgotten: the next push presses again"


def test_covering_centers_a_stick_held_off_centre():
    m = Mapper(Clock())
    m.stick(gamepad.AXIS_RIGHTX, 32767)
    assert m.center_sticks() == [("rightX", 0.0)], "a scrub held as the pad is taken away stops"
    assert m.center_sticks() == []
    assert m.stick(gamepad.AXIS_RIGHTX, 32767) == ("rightX", 1.0)


class KeyLog(QObject):
    def __init__(self):
        super().__init__()
        self.keys = []

    def eventFilter(self, obj, event):
        if event.type() in (QEvent.Type.KeyPress, QEvent.Type.KeyRelease):
            self.keys.append((Qt.Key(event.key()), event.type() == QEvent.Type.KeyPress))
        return False


@pytest.fixture
def received(app):
    window = QWindow()
    window.resize(64, 64)
    window.show()
    window.requestActivate()
    until(lambda: QGuiApplication.focusWindow() is window, "the window never took the focus")
    log = KeyLog()
    window.installEventFilter(log)

    def keys():
        QCoreApplication.sendPostedEvents()
        return log.keys

    yield keys
    window.removeEventFilter(log)
    window.close()


# Another app took the focus: a press is dropped with its release, the release of a key pressed before still goes out.
def test_a_covered_pad_drops_a_press_with_its_release(received):
    thread = gamepad.GamepadThread()
    thread._post(int(Qt.Key.Key_Return), True, False)
    thread.setCovered(True)
    thread._post(int(Qt.Key.Key_Escape), True, False)
    thread._post(int(Qt.Key.Key_Return), False, False)
    thread._post(int(Qt.Key.Key_Down), True, True)
    thread.setCovered(False)
    thread._post(int(Qt.Key.Key_Escape), False, False)
    thread._post(int(Qt.Key.Key_Down), False, False)
    assert received() == [(Qt.Key.Key_Return, True), (Qt.Key.Key_Return, False), (Qt.Key.Key_Down, False)], "a dropped repeat does not take its key's release"


EVENT_TYPES = {
    "down": gamepad.EVENT_GAMEPAD_BUTTON_DOWN,
    "up": gamepad.EVENT_GAMEPAD_BUTTON_UP,
    "axis": gamepad.EVENT_GAMEPAD_AXIS_MOTION,
    "added": gamepad.EVENT_GAMEPAD_ADDED,
    "removed": gamepad.EVENT_GAMEPAD_REMOVED,
}


@pytest.fixture
def pad(received):
    thread = gamepad.GamepadThread()
    sdl = SimpleNamespace(mappings=[], closed=[])
    sdl.__dict__.update(
        SDL_GetJoystickVendorForID=lambda which: 0x0F0D,
        SDL_GetJoystickProductForID=lambda which: 0x0186,
        SDL_GetJoystickGUIDForID=lambda which: SimpleNamespace(data=bytes.fromhex("030000000d0f00008601000011010000")),
        SDL_GetJoystickNameForID=lambda which: b"Pro 3, D-input",
        SDL_AddGamepadMapping=lambda line: sdl.mappings.append(line.decode()) or 1,
        SDL_OpenGamepad=lambda which: f"pad{which}",
        SDL_GetGamepadName=lambda controller: b"Pro 3",
        SDL_CloseGamepad=sdl.closed.append,
    )
    controllers, moved = {}, record(thread.stick)

    # SDL_Event as SDL 3 lays it out; a device event's `which` is the joystick id.
    def feed(*specs):
        for kind, *fields in specs:
            event = bytearray(gamepad.EVENT_SIZE)
            which, part, value = (fields[0], 0, 0) if kind in ("added", "removed") else (7, fields[0], fields[1] if kind == "axis" else 0)
            struct.pack_into("<I12xIB3xh", event, 0, EVENT_TYPES[kind], which, part, value)
            thread._handle(sdl, event, controllers)
        QCoreApplication.sendPostedEvents(thread)

    return SimpleNamespace(thread=thread, sdl=sdl, controllers=controllers, received=received, moved=moved, feed=feed)


RETURN, DOWN, PAGE_UP = int(Qt.Key.Key_Return), int(Qt.Key.Key_Down), int(Qt.Key.Key_PageUp)


@pytest.mark.parametrize(
    ("events", "posted", "moved"),
    [
        ([("down", gamepad.BTN_A)], [(RETURN, True)], []),
        ([("down", gamepad.BTN_A), ("up", gamepad.BTN_A)], [(RETURN, True), (RETURN, False)], []),
        ([("down", gamepad.BTN_BACK)], [], []),
        ([("axis", gamepad.AXIS_LEFTY, 32767), ("axis", gamepad.AXIS_LEFTY, 0)], [(DOWN, True), (DOWN, False)], []),
        ([("axis", gamepad.AXIS_TRIGGERLEFT, 30000)], [(PAGE_UP, True)], []),
        ([("axis", gamepad.AXIS_RIGHTX, -32767)], [], [("rightX", -1.0)]),
    ],
    ids=["press", "press-release", "unmapped", "stick-push-and-back", "trigger", "right-stick-scrubs"],
)
def test_a_pad_event_posts_its_key(pad, events, posted, moved):
    pad.feed(*events)
    assert (pad.received(), pad.moved) == (posted, moved)


def test_a_covered_pad_reads_no_input_but_tracks_its_devices(pad):
    pad.thread.setMapping(0x0F0D, 0x0186, "a:b1,b:b0")
    pad.thread.setCovered(True)
    pad.feed(("added", 7), ("down", gamepad.BTN_A), ("axis", gamepad.AXIS_RIGHTX, 32767))
    assert (pad.received(), pad.moved) == ([], [])
    assert pad.controllers == {7: "pad7"}
    assert pad.sdl.mappings == ["030000000d0f00008601000011010000,Pro 3  D-input,a:b1,b:b0,"], "a comma would end the name in SDL's line"
    pad.feed(("removed", 7))
    assert pad.controllers == {} and pad.sdl.closed == ["pad7"]
    pad.thread.setCovered(False)
    pad.feed(("down", gamepad.BTN_A))
    assert pad.received() == [(RETURN, True)]


# No core on the failure page: the pads still get the mapping their controller setup saved, one plugged in later too.
def test_the_failure_page_maps_the_pads_as_their_controller_setup_saved_them(pad, fake):
    from universe_ui.failure import map_saved_pads

    line = {"id": "event7", "family": "xbox", "vendor": 0x0F0D, "product": 0x0186, "sdl": {"south": "b1", "east": "b0"}, "sdl_axes": {}}
    listed = {"state": fake.controllerState(), "pads": []}
    map_saved_pads(pad.thread, lambda: listed)
    listed["pads"] = [line]
    pad.feed(("added", 7))
    pad.thread._apply_mappings(pad.sdl, pad.controllers)
    assert pad.sdl.mappings == ["030000000d0f00008601000011010000,Pro 3  D-input,a:b1,b:b0,"]


def test_the_pad_thread_starts_on_sdl3_and_stops(app, caplog):
    thread = gamepad.GamepadThread()
    with caplog.at_level("WARNING", logger="universe.gamepad"):
        thread.start()
        thread.stop()
    assert caplog.messages == [], "every SDL 3 call it makes resolves and SDL_Init takes the gamepad subsystem"


def test_a_key_queued_before_stop_never_arrives(received):
    thread = gamepad.GamepadThread()
    thread.key.emit(int(Qt.Key.Key_Return), True, False)
    thread.stop()
    QCoreApplication.sendPostedEvents(thread)
    assert received() == []


def test_post_key_needs_a_focus_window(app):
    assert gamepad.post_key(Qt.Key.Key_Return, True) is False


# A press from before the mute still gets its release; a press dropped by it drops its release too, or a section would step on it.
def test_a_muted_pad_drops_a_press_with_its_release(received):
    from universe_ui.api import Pad

    pad = Pad()
    thread = gamepad.GamepadThread(pad=pad)
    thread._post(int(Qt.Key.Key_Return), True, False)
    pad.muted = True
    thread._post(int(Qt.Key.Key_PageUp), True, False)
    thread._post(int(Qt.Key.Key_Return), False, False)
    pad.muted = False
    thread._post(int(Qt.Key.Key_PageUp), False, False)
    thread._post(int(Qt.Key.Key_PageUp), True, False)
    thread._post(int(Qt.Key.Key_PageUp), False, False)
    assert received() == [(Qt.Key.Key_Return, True), (Qt.Key.Key_Return, False), (Qt.Key.Key_PageUp, True), (Qt.Key.Key_PageUp, False)]


def test_key_script_plays_a_fake_pad(app):
    from universe_ui.screens.controller import FakeWatcher

    watcher = FakeWatcher("xbox")
    lines = []
    watcher.received.connect(lines.append)
    script = gamepad.KeyScript("Press:south Axis:lx=-0.5 Unpress:south", 1, None, watcher=watcher)
    for _ in range(3):
        script._step()
    assert [(line["event"], line.get("slot") or line.get("axis"), line.get("pressed", line.get("value"))) for line in lines] == [
        ("button", "south", True),
        ("axis", "lx", -0.5),
        ("button", "south", False),
    ]


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_expect_quits_unless_return_would_launch_that_game(look, monkeypatch):
    exits = []
    monkeypatch.setattr(gamepad, "QCoreApplication", SimpleNamespace(exit=exits.append))
    look.home()
    shown = until(lambda: gamepad.launch_target(look.window), "no tile's game under Return")
    script = gamepad.KeyScript(f"Expect:{shown} Expect:another-game Right", 1, look.window)
    script._step()
    assert exits == [], "the game Return would launch"
    script._step()
    assert exits == [gamepad.EXPECT_FAILED] and script._queue == [], "nothing after it plays"
    look.press(Qt.Key.Key_End)
    until(lambda: gamepad.launch_target(look.window) == "", "the library tile launches nothing")
    look.press(Qt.Key.Key_Left)
    until(lambda: gamepad.launch_target(look.window), "no game left of the library tile")
    look.press(Qt.Key.Key_I)
    until(lambda: gamepad.launch_target(look.window) is None, "the detail page over the row takes Return")


@pytest.mark.parametrize("look", CONSOLES, indirect=True)
def test_expect_quits_on_a_look_that_does_not_say_what_return_launches(look, monkeypatch):
    exits = []
    monkeypatch.setattr(gamepad, "QCoreApplication", SimpleNamespace(exit=exits.append))
    look.home()
    gamepad.KeyScript("Expect:", 1, look.window)._step()
    assert exits == [gamepad.EXPECT_FAILED], "its Return may launch the tile it is on"


def test_reset_brings_a_look_back_to_its_first_screen(look):
    home = look.home()
    first = home.property("currentGame").property("id")
    look.press(Qt.Key.Key_Right)
    until(lambda: (game := home.property("currentGame")) is not None and game.property("id") != first, "Right left the first tile alone")
    gamepad.KeyScript("Reset", 1, look.window)._step()
    look._root = None
    until(lambda: (game := look.home().property("currentGame")) is not None and game.property("id") == first, "the reloaded look is not on its first tile")


def test_a_mark_logs_its_name_with_the_time(app, caplog, monkeypatch):
    monkeypatch.setattr(gamepad.time, "time", lambda: 1234.5)
    with caplog.at_level("INFO", logger="universe.gamepad"):
        gamepad.KeyScript("Mark:launch", 1, None)._step()
    assert "mark launch 1234.500" in caplog.messages


def test_a_game_key_goes_to_the_game_on_display_through_xdotool(app, tmp_path, monkeypatch, caplog):
    calls = tmp_path / "calls"
    shim = tmp_path / "xdotool"
    shim.write_text(f'#!/bin/sh\necho "$DISPLAY $*" >> {calls}\n')
    shim.chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}:{os.environ['PATH']}")
    monkeypatch.setenv("DISPLAY", ":7")
    script = gamepad.KeyScript("Game:Return GameHold:Left GameRelease:Left", 1, None)
    for done in range(1, 4):
        script._step()
        until(lambda done=done: calls.is_file() and len(calls.read_text().splitlines()) == done, "xdotool never ran")
    assert calls.read_text().splitlines() == [":7 keydown Return sleep 0.2 keyup Return", ":7 keydown Left", ":7 keyup Left"]
    monkeypatch.setenv("PATH", str(tmp_path / "nothing"))
    with caplog.at_level("WARNING", logger="universe.gamepad"):
        gamepad.KeyScript("Game:space", 1, None)._step()
    assert any(m.startswith("Game:space: ") for m in caplog.messages), "no xdotool is a warning, not an exception out of the slot"
