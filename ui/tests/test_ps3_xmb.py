import os

import layout_screens
import pytest
from looks import Look, read, settle
from PySide6.QtCore import QObject, Qt
from PySide6.QtTest import QTest
from uitest import descendants, until

from universe_ui import host


@pytest.fixture
def ps3(api):
    shown = Look(api, "ps3", activate=False)
    overlay = host.create_overlay(shown.engine, shown.window.size())
    api.home.attachOverlay(overlay)
    overlay.show()
    settle(overlay)
    yield shown, overlay
    api.home.stop()
    until(lambda: api.universe.currentSession is None)
    overlay.close()
    shown.close()


def open_xmb(api, fake, overlay, game):
    fake.launch(game, "")
    until(lambda: api.home.shown == "game")
    api.home.openDock()
    overlay.requestActivate()
    until(overlay.isActive)
    xmb = overlay.findChild(QObject, "inGameXmb")
    until(lambda: xmb.property("open") is True)
    until(lambda: current(xmb) is not None)
    settle(overlay)
    return xmb


def current(xmb):
    column = xmb.property("column")
    return current_of(column) if column else None


def current_of(column):
    entry = column.property("current")
    if entry is None:
        return None
    return entry.toVariant() if hasattr(entry, "toVariant") else entry


def key(overlay, k):
    QTest.keyClick(overlay, k)
    settle(overlay)


def to(overlay, xmb, wanted):
    categories = [c["key"] for c in read(xmb, "categories")]
    steps = categories.index(wanted) - xmb.property("cat")
    for _ in range(abs(steps)):
        key(overlay, Qt.Key.Key_Right if steps > 0 else Qt.Key.Key_Left)


def shot(overlay, name):
    if where := os.environ.get("UNIVERSE_TEST_SHOTS"):
        QTest.qWait(700)
        overlay.grabWindow().save(os.path.join(where, name + ".png"))


@pytest.mark.slow
def test_the_cross_over_a_game_opens_on_it_and_asks_before_quitting(api, fake, ps3):
    _shown, overlay = ps3
    xmb = open_xmb(api, fake, overlay, "mirrors-edge")
    assert current(xmb)["key"] == "resume"
    shot(overlay, "ingame-game")
    key(overlay, Qt.Key.Key_F)
    until(lambda: xmb.property("menuUp") is True)
    shot(overlay, "ingame-options")
    key(overlay, Qt.Key.Key_Backspace)
    key(overlay, Qt.Key.Key_Down)
    assert current(xmb)["key"] == "quit"
    key(overlay, Qt.Key.Key_Return)
    shot(overlay, "ingame-quit")
    key(overlay, Qt.Key.Key_Return)
    assert api.universe.currentSession is not None, "No is the answer under the cursor"
    key(overlay, Qt.Key.Key_Return)
    key(overlay, Qt.Key.Key_Right)
    key(overlay, Qt.Key.Key_Return)
    until(lambda: api.universe.currentSession is None)


@pytest.mark.slow
def test_left_and_right_change_the_volume_while_it_is_picked_up(api, fake, ps3):
    _shown, overlay = ps3
    xmb = open_xmb(api, fake, overlay, "mirrors-edge")
    to(overlay, xmb, "settings")
    assert current(xmb)["key"] == "vol"
    was = api.home.volumePercent
    key(overlay, Qt.Key.Key_Return)
    key(overlay, Qt.Key.Key_Left)
    until(lambda: api.home.volumePercent < was)
    assert xmb.property("cat") == 1
    shot(overlay, "ingame-volume")
    key(overlay, Qt.Key.Key_Backspace)
    assert api.home.open
    key(overlay, Qt.Key.Key_Right)
    until(lambda: xmb.property("cat") == 2)
    key(overlay, Qt.Key.Key_Backspace)
    until(lambda: not api.home.open)


@pytest.mark.slow
def test_setup_is_left_below_its_last_row_for_the_answers(api):
    look = Look(api, "ps3")
    try:
        page = layout_screens._setup(look, "games")
        nav, rows = page.findChild(QObject, "setupNav"), page.findChild(QObject, "setupRows")
        look.press(Qt.Key.Key_Up)
        until(lambda: rows.property("activeFocus") is True)
        look.press(Qt.Key.Key_Down, len(read(rows, "model")))
        until(lambda: nav.property("activeFocus") is True)
    finally:
        look.close()


@pytest.mark.slow
def test_a_recording_picked_on_the_cross_opens_the_gallery_on_it(api):
    look = Look(api, "ps3")
    try:
        home = until(look.shown_home)
        keys = [c["key"] for c in read(home, "categories")]
        steps = keys.index("video") - home.property("cat")
        look.press(Qt.Key.Key_Right if steps > 0 else Qt.Key.Key_Left, abs(steps))
        here = lambda: read(home, "currentEntry") or {}
        until(lambda: here().get("key") == "all")
        look.press(Qt.Key.Key_Down)
        picked = here()
        look.press(Qt.Key.Key_Return)
        page = look.page("mediaGalleryPage")
        grid = page.findChild(QObject, "galleryGrid")
        until(lambda: (current_of(grid) or {}).get("key") == picked["key"], "the gallery lands on the recording")
    finally:
        look.close()


@pytest.mark.slow
def test_an_unlock_is_announced_by_the_consoles_own_banner(api, fake, ps3):
    _, overlay = ps3
    fake.launch("the-technomancer", "")
    until(lambda: api.home.shown == "game")
    api.home._unlocked({"name": "First Steps", "description": "", "icon": "", "rarityText": "", "grade": "gold"})
    name = until(lambda: descendants(overlay.contentItem(), "unlockName"))[0]
    assert name.property("text") == "First Steps"
