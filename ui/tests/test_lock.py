import pytest
from looks import call, content_rows, focus_names, invoke, read, settle
from PySide6.QtCore import QCoreApplication, QEvent, QPoint, QPointF, Qt
from PySide6.QtGui import QAccessible, QKeyEvent
from PySide6.QtTest import QTest
from test_render import POWER_MENU
from uitest import descendants, pump, record, until

from universe_ui import gamepad, home

PIN = "123456"
in_session = pytest.mark.parametrize("universe_session", [True], ids=["session"], indirect=True)


@pytest.fixture
def pin(fake):
    """A PIN set before the launcher starts: asked for before `api`."""
    fake.core.set_lock_pin(None, PIN)


def type_in(window, digits):
    for digit in digits:
        QTest.keyClick(window, digit)


def lock_key(look, key):
    return next(k for k in descendants(look.find("lockScreen"), "lockKey") if k.property("key") == key and k.isVisible())


def unlock(look, api):
    type_in(look.window, PIN)
    until(lambda: not api.lock.locked, "the right PIN unlocks")


def power_lock(look):
    menu = look.find(POWER_MENU[look.name])
    invoke(look.root, "askPower")
    until(lambda: menu.property("open") is True)
    keys = [i.get("action", i.get("act")) for i in call(look.root, "powerItems")]
    return menu, keys


def test_the_lock_comes_up_in_the_session_alone_and_holds_every_key_until_the_right_pin(universe_session, pin, look, api, fake):
    home_page = look.home()
    game, focus = home_page.property("currentGame"), focus_names(look.window)
    until(lambda: api.system.actions)
    keys = [i.get("action", i.get("act")) for i in call(look.root, "powerItems")]
    if not universe_session:
        assert not api.lock.locked and not look.find("lockScreen").isVisible() and "lock" not in keys, "a desktop window locks with the desktop"
        return
    assert api.lock.locked and look.find("lockScreen").isVisible(), "the session starts locked"
    assert "lock" in keys and keys[0] != "lock", keys
    pressed, held = record(api.home.pressed), record(api.keys.cancelHeld)
    QTest.keyPress(look.window, Qt.Key.Key_Escape)
    api.home.guide(True)
    pump(home.HOLD_MS + 50)
    api.home.guide(False)
    QTest.keyRelease(look.window, Qt.Key.Key_Escape)
    for key in (Qt.Key.Key_F1, Qt.Key.Key_Right, Qt.Key.Key_Down, Qt.Key.Key_Left, Qt.Key.Key_Up):
        look.press(key)
    assert (pressed, held) == ([], []), "HOME and the B hold reach nothing under the lock"
    assert focus_names(look.window) == focus and home_page.property("currentGame") == game, "Menu and the arrows move nothing underneath"
    type_in(look.window, "654321")
    until(lambda: api.lock.message != "", "a wrong PIN says so")
    assert api.lock.locked and api.lock.entered == 0
    unlock(look, api)
    assert not look.find("lockScreen").isVisible()
    assert focus_names(look.window) == focus and home_page.property("currentGame") == game, "the screen under it is as it was"


@in_session
def test_wrong_pins_make_the_lock_wait_and_refuse_what_is_typed_meanwhile(universe_session, pin, look, api, fake):
    for _ in range(5):
        type_in(look.window, "000000")
    assert api.lock.waitS > 0 and str(api.lock.waitS) in api.lock.message, "the fifth wrong PIN starts the core's wait, shown"
    type_in(look.window, PIN[:3])
    assert api.lock.entered == 0 and api.lock.locked, "digits are refused while it waits"
    assert fake.core.check_lock_pin(PIN)["wait_s"] > 0, "nothing reached the core to be counted"


@in_session
def test_the_pin_types_from_the_pad_and_by_touch(universe_session, pin, look, api):
    def pad(key):
        entered, cursor = api.lock.entered, api.lock.cursor
        for pressed in (True, False):
            gamepad.post_key(key, pressed, window=look.window, source="pad")
        until(lambda: (api.lock.entered, api.lock.cursor) != (entered, cursor) or not api.lock.locked, f"{key.name} reached the keypad")

    R, L, U, D, A = Qt.Key.Key_Right, Qt.Key.Key_Left, Qt.Key.Key_Up, Qt.Key.Key_Down, Qt.Key.Key_Return
    for key in (U, L, A, R, A, R, A, D, L, L, A, R, A, R, A):
        pad(key)
    assert not api.lock.locked, "arrows and A on the keypad type the PIN"
    api.lock.lock()
    touch = QTest.createTouchDevice()
    for digit in PIN:
        key = lock_key(look, digit)
        at = key.mapToScene(QPointF(key.width() / 2, key.height() / 2)).toPoint()
        QTest.touchEvent(look.window, touch).press(0, at).commit()
        QTest.touchEvent(look.window, touch).release(0, at).commit()
    until(lambda: not api.lock.locked, "a tap on each key types it")


@in_session
def test_log_out_on_the_lock_quits_the_launcher(universe_session, pin, look, api):
    look.engine.quit.disconnect()
    quits = record(look.engine.quit)
    look.press(Qt.Key.Key_Escape, 2)
    assert api.lock.locked and quits == [], "B on the lock leaves nothing"
    look.press(Qt.Key.Key_Down, 4)
    assert api.lock.cursor == "logout"
    look.press(Qt.Key.Key_Return)
    until(lambda: quits, "Log out quits, which ends the session")


@in_session
def test_the_power_menu_s_lock_locks_without_suspending(universe_session, pin, look, api, fake):
    unlock(look, api)
    until(lambda: api.system.actions)
    menu, keys = power_lock(look)
    look.press(Qt.Key.Key_Down, keys.index("lock") - menu.property("index"))
    look.press(Qt.Key.Key_Return)
    until(lambda: api.lock.locked and look.find("lockScreen").isVisible(), "Lock locks")
    assert fake.core.powered == [], "and asks logind for nothing"


@in_session
def test_a_sleep_is_acked_once_the_lock_is_drawn_and_a_wake_locks_again(universe_session, pin, look, api, fake):
    drawn, acks = [], []

    class Acks(list):
        def append(self, command):
            acks.append((command, list(drawn)))

    fake.core.lock_commands = Acks()
    look.window.frameSwapped.connect(lambda: drawn.append(api.lock.locked))
    unlock(look, api)
    until(lambda: fake.core.lock_watches, "the session watches logind's sleep")
    before = len(drawn)
    fake.core.sleeping()
    command, frames = until(lambda: acks and acks[0], "the sleep is acked")
    assert command == {"cmd": "locked"} and True in frames[before:], "the ack waits on a frame drawn with the lock up"
    unlock(look, api)
    fake.core.woke()
    until(lambda: api.lock.locked, "a wake locks again")
    assert len(acks) == 1


class Overlay:
    def winId(self):
        return 7

    def show(self):
        pass


@in_session
def test_the_lock_over_a_game_brings_the_launcher_over_it_frozen(universe_session, pin, api, fake, monkeypatch):
    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    hub = api.home
    hub.attachOverlay(Overlay())
    for digit in PIN:
        api.lock.tap(digit)
    assert not api.lock.locked
    fake.launch("mirrors-edge", "")
    until(lambda: hub.shown == "game")
    hub.setPauseOnHome(False)
    hub.openDock()
    assert hub.open and fake.core.frozen is False
    api.lock.lock()
    assert hub.shown == "launcher" and not hub.open and fake.core.game_shown is False, "the launcher comes over the game, the dock goes"
    until(lambda: fake.core.frozen is True, "frozen, pause on HOME off or not")
    hub.dockClosed()
    hub.openDock()
    assert not hub.open and fake.core.frozen is True, "the dock stays shut under the lock and thaws nothing"
    for digit in PIN:
        api.lock.tap(digit)
    assert not api.lock.locked and hub.shown == "launcher" and fake.core.frozen is True, "unlocked onto the launcher, the game still paused"
    hub.toGame()
    until(lambda: fake.core.frozen is False and hub.shown == "game", "back to the game thaws it")
    api.universe.stop(api.universe.currentSession["session_id"])
    until(lambda: api.universe.currentSession is None)


@in_session
def test_a_game_whose_window_maps_under_the_lock_stays_under_it_frozen(universe_session, pin, api, fake, monkeypatch):
    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    hub = api.home
    hub.attachOverlay(Overlay())
    for digit in PIN:
        api.lock.tap(digit)
    fake.launch("mirrors-edge", "")
    api.lock.lock()
    until(lambda: fake.core.current() and fake.core.frozen is True, "the game that came up under the lock is frozen")
    pump(4 * home.POLL_MS)
    assert hub.shown == "launcher" and fake.core.game_shown is False, "gamescope shows the launcher, not the game, under the lock"
    for digit in PIN:
        api.lock.tap(digit)
    assert hub.shown == "launcher" and fake.core.frozen is True
    hub.toGame()
    until(lambda: fake.core.frozen is False and hub.shown == "game", "back to the game thaws it")
    api.universe.stop(api.universe.currentSession["session_id"])
    until(lambda: api.universe.currentSession is None)


@in_session
def test_a_launcher_restarted_over_a_running_game_comes_back_locked_with_the_game_frozen(universe_session, pin, fake, rendered_looks, tmp_path, monkeypatch):
    from universe_ui.api import Api
    from universe_ui.screens.network import FAKE as FAKE_NET
    from universe_ui.screens.power import FAKE

    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    fake.launch("mirrors-edge", "")
    until(lambda: fake.core.current() and fake.core.game_shown, "the game is on screen when the launcher dies")
    api = Api(fake, memory_path=str(tmp_path / "memory.json"), power_root=FAKE, net_root=FAKE_NET)
    try:
        api.home.attachOverlay(Overlay())
        assert api.lock.locked, "the relaunched launcher starts locked"
        until(lambda: fake.core.frozen is True and fake.core.game_shown is False, "the game goes under the launcher, frozen")
        assert api.home.shown == "launcher"
        for digit in PIN:
            api.lock.tap(digit)
        assert not api.lock.locked and fake.core.frozen is True
        api.home.toGame()
        until(lambda: fake.core.frozen is False and api.home.shown == "game", "back to the game thaws it")
        api.universe.stop(api.universe.currentSession["session_id"])
        until(lambda: api.universe.currentSession is None)
    finally:
        api.shutdown()


@pytest.mark.parametrize("universe_session", [False], ids=["desktop"], indirect=True)
def test_security_sets_changes_and_removes_the_pin_through_the_prompt(universe_session, look, api, fake):
    lock, window = api.lock, look.window
    page = look.settings("security")
    focus = focus_names(window)

    def rows():
        return content_rows(page)

    def pick(key):
        row = until(lambda: next((r for r in rows() if r["key"] == key), None), f"no {key} row")
        i = rows().index(row)
        invoke(page, "activate", i, {**row, "form": i})
        until(lambda: lock.asking and look.find("lockScreen").isVisible(), "the row asks for the PIN")

    assert not lock.locked and [r["key"] for r in rows()] == ["pin"]
    pick("pin")
    look.press(Qt.Key.Key_Escape)
    assert not lock.asking and focus_names(window) == focus, "B with nothing typed backs out to the row"
    pick("pin")
    type_in(window, PIN)
    type_in(window, "111111")
    assert lock.asking and lock.message and not fake.core.lock_pin_set(), "two PINs that differ set nothing"
    type_in(window, PIN + PIN)
    until(lambda: fake.core.lock_pin_set() and not lock.asking, "asked twice, the PIN is set")
    until(lambda: [r["key"] for r in rows()] == ["pin", "remove_pin"])
    pick("pin")
    type_in(window, "000000")
    assert lock.asking and lock.message, "a change asks the current PIN first"
    type_in(window, PIN + "222222" + "222222")
    until(lambda: not lock.asking)
    assert fake.core.check_lock_pin("222222")["ok"]
    pick("remove_pin")
    type_in(window, PIN)
    assert lock.asking and fake.core.lock_pin_set(), "removing asks the current PIN"
    type_in(window, "222222")
    until(lambda: not fake.core.lock_pin_set() and not lock.asking)
    until(lambda: [r["key"] for r in rows()] == ["pin"])
    assert not lock.locked and focus_names(window) == focus, "the prompt hands the row back"


@in_session
def test_a_pin_the_core_cannot_read_keeps_the_lock_up(universe_session, pin, api, fake):
    errors = record(api.universe.error)
    (fake.core._root / "state" / "lock-pin").write_text("garbage\n")
    for digit in PIN:
        api.lock.tap(digit)
    assert api.lock.locked and errors and errors[0][0] == "Io", "a check that fails is a refusal, said as the core's error"


def pointed_at(look, name):
    QAccessible.setActive(True)

    def nodes(iface):
        yield iface
        for i in range(iface.childCount()):
            if (child := iface.child(i)) is not None:
                yield from nodes(child)

    node = next(
        n
        for n in nodes(QAccessible.queryAccessibleInterface(look.window))
        if n.role() == QAccessible.Role.Button and n.text(QAccessible.Text.Name) == name and not n.state().invisible
    )
    p = look.window.mapFromGlobal(node.rect().center())
    return p.x(), p.y()


@in_session
@pytest.mark.parametrize("asking", [False, True], ids=["locked", "asking"])
def test_a_tap_or_a_click_anywhere_off_the_keypad_reaches_nothing_under_the_lock(universe_session, pin, look, api, fake, asking):
    home_page = look.home()
    targets = [pointed_at(look, "Mini Metro"), pointed_at(look, "Power")]
    if asking:
        unlock(look, api)
        api.lock.ask("Set PIN", "set")
    until(lambda: look.find("lockScreen").isVisible())
    settle(look.window)
    keys = [k for k in descendants(look.find("lockScreen"), "lockKey") if k.isVisible()]
    menu = look.find(POWER_MENU[look.name])

    def on_key(x, y):
        return any(k.contains(k.mapFromScene(QPointF(x, y))) for k in keys)

    def state():
        return (
            focus_names(look.window),
            home_page.property("currentGame"),
            fake.currentSession,
            read(look.root, "topPage" if look.stacked else "tabIndex"),
            menu.property("open"),
        )

    before = state()
    w, h = look.window.width(), look.window.height()
    points = [(w * (i + 0.5) / 8, h * (j + 0.5) / 6) for i in range(8) for j in range(6)]
    assert not any(on_key(*p) for p in targets), "the tile and the power button lie off the keypad"
    for x, y in targets + [p for p in points if not on_key(*p)]:
        gamepad.touch(look.window, [(x, y)])
        for button in (Qt.MouseButton.LeftButton, Qt.MouseButton.RightButton):
            QTest.mouseClick(look.window, button, Qt.KeyboardModifier.NoModifier, QPoint(round(x), round(y)))
    pump(300)
    assert state() == before and api.lock.entered == 0, "nothing under the lock took a tap or a click"
    if asking:
        look.press(Qt.Key.Key_Escape)
    else:
        unlock(look, api)
    until(lambda: not api.lock.covers() and focus_names(look.window) == before[0], "the focus under the lock is back")


@in_session
def test_the_input_log_keeps_no_pin(universe_session, pin, look, api, fake, monkeypatch, caplog):
    import logging

    monkeypatch.setenv("UNIVERSE_UI_INPUT_LOG", "1")
    caplog.set_level(logging.INFO, logger="universe.keys")
    look.press(Qt.Key.Key_Up)
    look.press(Qt.Key.Key_Return)
    for pressed in (True, False):
        gamepad.post_key(Qt.Key.Key_Down, pressed, window=look.window, source="pad")
    until(lambda: api.lock.cursor == "5" and api.lock.entered == 1)
    look.press(Qt.Key.Key_Backspace)
    QTest.keyPress(look.window, Qt.Key.Key_Left)
    type_in(look.window, PIN[:-1])
    while api.lock.cursor != PIN[-1]:
        look.press(Qt.Key.Key_Right)
    focus = focus_names(look.window)
    QTest.keyPress(look.window, Qt.Key.Key_Return)
    assert not api.lock.locked, "Accept on the last digit unlocks"
    for kind in (QEvent.Type.KeyRelease, QEvent.Type.KeyPress) * 3:
        QCoreApplication.sendEvent(look.window, QKeyEvent(kind, Qt.Key.Key_Return, Qt.KeyboardModifier.NoModifier, "\r", True))
    QTest.keyRelease(look.window, Qt.Key.Key_Return)
    pump(50)
    assert focus_names(look.window) == focus and fake.core.current() is None, "Accept held through the unlock opens nothing under it"
    logged = " ".join(r.getMessage() for r in caplog.records if r.name == "universe.keys")
    assert not any(d in logged for d in "0123456789") and "Key_Return" not in logged and "Key_Down" not in logged, logged
    caplog.clear()
    look.press(Qt.Key.Key_Left)
    assert "key Key_Left release" in caplog.text, "a key whose release the lock never saw is the look's again at its next press"
