import layout_screens
import pytest
from looks import LOOKS, Look, adapter, read, settle
from PySide6.QtCore import QObject, QPointF, Qt, Slot
from PySide6.QtMultimedia import QMediaPlayer
from PySide6.QtQml import QQmlEngine, QQmlExpression
from PySide6.QtTest import QTest
from uitest import descendants, pump, until

from universe_ui import gamepad

pytestmark = [pytest.mark.slow, pytest.mark.qt_log_ignore("Could not open media")]

# Left with the PIN alone, or opened over a game.
NOT_LEFT = ("home", "home:", "window:", "overlay:lock")
# The Settings page is one page whatever its section, the add-on's one page whatever its picture.
SAME_PAGE = ("settings:", "addons:nolink", "addons:nopicture", "addons:tall")


def left_by_touch(name):
    screens = [s for s in layout_screens.catalog(name) if s.id not in adapter(name).ABSENT and s.id not in NOT_LEFT]
    return [s for s in screens if not s.id.startswith(("home:", "window:", *SAME_PAGE))]


def taps(look, name):
    found = [i for i in descendants(look.window.contentItem(), name) if i.isVisible() and i.isEnabled() and i.width() > 0]
    return [i.mapToScene(QPointF(i.width() / 2, i.height() / 2)) for i in found]


def locked(look):
    return look.window.findChild(QObject, "lockScreen").isVisible()


def on_home(look):
    if locked(look):
        return False
    if look.stacked:
        return look.root.property("onHome") and not look.root.property("modal") and not look.menu().property("open")
    open_ = [look.root.property(p) for p in ("detailOpen", "subOpen", "searchOpen", "menuOpen")]
    return not any(open_) and not any(look.root.findChild(QObject, n).property("open") for n in ("confirm", "whatsNew"))


def way_out(look):
    if nav := next((i for i in descendants(look.window.contentItem(), "setupNav") if i.isVisible()), None):
        return nav.mapToScene(QPointF(nav.width() * 0.8, nav.height() / 2))
    if locked(look):
        return taps(look, "lockKey")[-1]
    if look.stacked and look.menu().property("open"):
        return QPointF(6, look.window.height() / 2)
    writing = taps(look, "hintX") if look.stacked and look.root.property("modal") else []
    ways = taps(look, "dialogButton")[-1:] + writing + taps(look, "hintB") + taps(look, "trailBack")
    return ways[0] if ways else None


@pytest.mark.parametrize(("name", "screen"), [pytest.param(n, s, id=f"{n}-{s}") for n in LOOKS for s in left_by_touch(n)])
def test_every_page_and_overlay_is_left_by_touch_alone(api, name, screen):
    look = Look(api, name)
    try:
        layout_screens.show(look, screen)
        for _ in range(12):
            pump(400)
            if on_home(look):
                return
            # A tap on nothing brings up what a finger is given: a player's controls, the pad's hints.
            way = way_out(look) or QPointF(look.window.width() / 2, 6)
            gamepad.touch(look.window, [(way.x(), way.y())])
        raise AssertionError(f"{name} {screen} has no way out by touch: top {look.root.property('topPage')}, way {way_out(look)}")
    finally:
        layout_screens.close(look)


GAME, SESSION = "the-technomancer", "20260909-213045"


@pytest.mark.parametrize("name", LOOKS)
def test_the_player_is_worked_and_left_by_touch_alone(api, name):
    look = Look(api, name)

    def tap(at):
        gamepad.touch(look.window, [(at.x(), at.y())])

    def tap_on(what, across=0.5):
        settle(look.window)
        item = until(lambda: next((i for i in descendants(look.window.contentItem(), what) if i.isVisible() and i.isEnabled()), None), f"no {what} to tap")
        tap(item.mapToScene(QPointF(item.width() * across, item.height() / 2)))

    def state(what):
        return player.playbackState() == getattr(QMediaPlayer.PlaybackState, what)

    def toggle():
        if name == "reprise":
            tap(picture)
        elif name == "ps3":
            if not look.find("playerPanel").property("open"):
                tap(picture)
                pump(300)
            tap_on("panel-play")
        elif taps(look, "playTouch"):
            tap_on("playTouch")
        else:
            tap_on({"ps5": "hintA"}.get(name, "hintY"))

    def awake():
        return bool(taps(look, "barTouch"))

    try:
        if look.stacked:
            page = look.open("pages/PlayerPage.qml", {"gameId": GAME, "session": SESSION})
        else:
            page = look.open("pages/RecordingsPage.qml", {"game": api.allGames.byId(GAME), "session": SESSION})
            until(lambda: page.property("currentSession") == SESSION)
            for _ in range(2):
                tap(QPointF(look.window.width() * 0.6, look.window.height() * 0.3))
                pump(500)
        layout_screens.arrived(look, page)
        until(lambda: (p := page.property("player")) is not None and p.position() > 0, "the recording never played")
        player = page.property("player")
        picture = QPointF(look.window.width() * 0.6, look.window.height() * 0.3)

        # These keep them up until a first input.
        if name in ("steam", "switch2", "wiiu"):
            tap(picture)
        until(lambda: not awake(), "the controls stay up", 6000)
        tap(picture)
        until(awake, "a tap on the picture shows no controls")
        assert state("PlayingState")

        tap_on("barTouch", 0.75)
        until(lambda: player.position() > player.duration() * 0.7, "a tap on the bar goes nowhere")

        toggle()
        until(lambda: state("PausedState"), "no tap pauses")
        toggle()
        until(lambda: state("PlayingState"), "no tap plays on")

        for _ in range(6):
            if on_home(look):
                return
            if not taps(look, "hintB"):
                tap(picture)
            tap_on("hintB")
            pump(500)
        assert on_home(look), "no tap leaves the player"
    finally:
        look.close()


class Heard(QObject):
    def __init__(self):
        super().__init__()
        self.answers = []

    @Slot("QVariant")
    def hear(self, answer):
        self.answers.append(answer)


@pytest.mark.parametrize("name", [n for n in LOOKS if adapter(n).stacked])
@pytest.mark.parametrize("by", ["touch", "mouse"])
def test_a_text_is_given_up_by_a_tap_on_cancel(api, name, by):
    look = Look(api, name)
    heard = Heard()
    look.engine.rootContext().setContextProperty("heard", heard)

    def tap(at):
        if by == "touch":
            gamepad.touch(look.window, [(at.x(), at.y())])
        else:
            QTest.mouseMove(look.window, at.toPoint())
            pump(100)
            QTest.mouseClick(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, at.toPoint())

    try:
        expression = QQmlExpression(
            QQmlEngine.contextForObject(look.root),
            look.root,
            'prompt({title: "Name", value: "Kept", max: 40}, text => heard.hear(text === undefined ? null : text))',
        )
        expression.evaluate()
        sheet = look.find("textSheet")
        until(lambda: sheet.property("open") is True)
        tap(QPointF(look.window.width() / 2, 6))
        pump(500)
        cancel = next(h["glyph"] for h in read(sheet, "hints") if h["label"] == "Cancel")
        tap(taps(look, "hint" + cancel)[0])
        until(lambda: sheet.property("open") is False, "a tap on Cancel leaves the sheet up")
        assert "Kept" not in heard.answers
    finally:
        look.close()
