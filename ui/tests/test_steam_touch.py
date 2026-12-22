import threading
import time

import pytest
from looks import Look, current_row, items, settle
from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QMetaObject, QPointF, Qt
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest
from test_addons import get_more
from uitest import descendant, record, until

from universe_ui import gamepad


@pytest.fixture
def deck(api):
    shown = Look(api, "steam", height=800)
    yield shown.window, shown.root
    shown.close()


def centre(item, dx=0.5, dy=0.5):
    p = item.mapToScene(QPointF(item.width() * dx, item.height() * dy))
    return p.x(), p.y()


def arrived(item):
    while item is not None:
        if item.opacity() < 1 or item.scale() < 1:
            return False
        item = item.parentItem()
    return True


def capsule(root, i):
    row = root.findChild(QQuickItem, "homeRow")
    cell = QMetaObject.invokeMethod(row, "itemAtIndex", Q_RETURN_ARG("QQuickItem*"), Q_ARG(int, i))
    return cell


def tap_row(window, view, find):
    """Taps the row `find()` reads, None until `view` has built it, once `view` is scrolled to it and it lies whole inside, at rest."""
    asked, seen = [None], [None, 0.0]

    def there():
        row = find()
        if row is None or not arrived(row):
            return None
        box = row.mapRectToItem(view, row.boundingRect())
        over = box.top() if box.top() < 0 else max(0.0, box.bottom() - view.height())
        if abs(over) > 1:
            if (target := round(view.property("contentY") + over)) != asked[0]:
                asked[0] = target
                view.setProperty("contentY", target)
            return None
        if box != seen[0]:
            seen[:] = box, time.monotonic()
        return row if time.monotonic() - seen[1] > 0.1 else None

    row = until(there, "the list has brought the row into view")
    gamepad.touch(window, [centre(row)])


def test_a_tap_picks_a_capsule_and_the_next_one_opens_it(deck):
    window, root = deck
    home = root.findChild(QQuickItem, "homePage")
    settle(window)
    row = root.findChild(QQuickItem, "homeRow")
    tap_row(window, row, lambda: capsule(root, 1))
    until(lambda: home.property("index") == 1, "the first tap moves the cursor only")
    assert root.property("depth") == 0
    until(lambda: (c := capsule(root, 1)) and c.property("focused") is True, "the cursor has arrived")
    tap_row(window, row, lambda: capsule(root, 1))
    until(lambda: root.property("depth") == 1 or root.property("launching") is True, "a tap on the capsule under the cursor is A")


def test_the_play_button_cancels_the_launch_it_started(deck, api, fake, monkeypatch):
    window, root = deck
    making = threading.Event()
    real = fake.core.prepare_launch
    monkeypatch.setattr(fake.core, "prepare_launch", lambda ident: (making.wait(5), real(ident)))
    settle(window)
    tap_row(window, root.findChild(QQuickItem, "homeRow"), lambda: capsule(root, 0))
    until(lambda: root.property("depth") == 1, "the game's page")
    play = descendant(window.contentItem(), "playButton")
    until(lambda: arrived(play), "the page has faded in")
    gamepad.touch(window, [centre(play)])
    until(lambda: root.property("launching") is True, "A on Play launches")
    gamepad.touch(window, [centre(play)])
    until(lambda: root.property("launching") is False, "Play became Cancel")
    making.set()
    until(lambda: api.home.pending is None and api.universe.currentSession is None, "and no session is made")


def test_the_menu_hint_opens_the_menu_and_a_tap_beside_it_closes_it(deck):
    window, root = deck
    settle(window)
    assert "guide" in [g.property("slot") for g in items(window.contentItem()) if g.objectName() == "hintGlyph"]
    gamepad.touch(window, [(60, window.height() - 18)])
    until(lambda: root.property("drawer") == "menu", "the Menu hint is a button")
    until(lambda: root.findChild(QQuickItem, "mainMenu").property("slide") == 1, "the menu is in")
    settle(window)
    gamepad.touch(window, [(window.width() - 40, window.height() / 2)])
    until(lambda: root.property("drawer") == "", "a tap on the dimmed page closes the menu")
    settle(window)
    gamepad.touch(window, [(60, window.height() - 18)])
    until(lambda: root.findChild(QQuickItem, "mainMenu").property("slide") == 1, "the menu is back")
    settle(window)
    gamepad.touch(window, [centre(descendant(window.contentItem(), "menuEntry-library"))])
    until(lambda: root.property("depth") == 1, "a tap on an entry goes to its place")


def test_a_right_click_on_a_capsule_opens_its_options(deck):
    window, root = deck
    settle(window)
    at = QPointF(*centre(until(lambda: capsule(root, 1), "the second capsule"))).toPoint()
    QTest.mouseClick(window, Qt.MouseButton.RightButton, Qt.KeyboardModifier.NoModifier, at)
    home = root.findChild(QQuickItem, "homePage")
    until(lambda: home.property("index") == 1, "a right click picks the capsule")
    until(lambda: not home.property("activeFocus"), "and opens its options")


def test_the_librarys_first_row_keeps_its_focus_outline_whole(api):
    look = Look(api, "steam", 1920, 1080)
    try:
        look.push("pages/AllSoftwarePage.qml", {})
        grid = until(lambda: descendant(look.window.contentItem(), "grid"), "the library's grid")
        settle(look.window)
        outlines = lambda: [o for o in items(grid) if o.objectName() == "focusOutline" and o.property("shown") and o.property("spread") == 0]
        outline = until(lambda: next(iter(outlines()), None), "the first capsule's outline has arrived")
        view = next(o for o in items(grid) if o.clip() and o.width() >= grid.width())
        until(lambda: arrived(outline), "the page has faded in")
        assert outline.mapRectToItem(view, outline.boundingRect()).top() >= 0
    finally:
        look.close()


def test_one_down_from_the_row_brings_the_tabs_under_the_status_bar(deck):
    window, root = deck
    settle(window)
    cards = root.findChild(QQuickItem, "homeCards")
    QTest.keyClick(window, Qt.Key.Key_Down)
    until(lambda: cards.mapToScene(QPointF(0, 0)).y() < window.height() / 4, "the tabs are at the top, the cards under them")


def test_the_menu_marks_the_page_it_was_opened_over(deck):
    window, root = deck
    settle(window)
    root.menuPick("library")
    until(lambda: root.property("depth") == 1, "the library")
    root.openDrawer("menu")
    menu = root.findChild(QQuickItem, "mainMenu")
    until(lambda: menu.property("slide") == 1, "the menu is in")
    marked = [o.parentItem().parentItem().objectName() for o in items(menu) if o.objectName() == "menuHere" and o.property("visible")]
    assert marked == ["menuEntry-library"]


def back_home(window, root):
    picker = root.findChild(QQuickItem, "picker")
    dialog = root.findChild(QQuickItem, "dialog")
    for _ in range(4):
        if root.property("depth") == 0 and not root.property("launching") and not picker.property("open") and not dialog.property("open"):
            return
        QTest.keyClick(window, Qt.Key.Key_Escape)
        settle(window)
    raise AssertionError("B does not get back home")


def choice(choices, i):
    cell = QMetaObject.invokeMethod(choices, "itemAtIndex", Q_RETURN_ARG("QQuickItem*"), Q_ARG(int, i))
    if cell is None:
        QMetaObject.invokeMethod(choices, "positionViewAtIndex", Q_ARG(int, i), Q_ARG(int, 4))  # ListView.Contain
    return cell


@pytest.mark.slow
def test_a_tap_picks_every_entry_of_a_games_menu(deck):
    window, root = deck
    settle(window)
    picker = root.findChild(QQuickItem, "picker")
    QTest.keyClick(window, Qt.Key.Key_F1)
    until(lambda: picker.property("open") is True, "the Options menu")
    count = len(picker.property("choices").toVariant())
    QTest.keyClick(window, Qt.Key.Key_Escape)
    for i in reversed(range(count)):
        back_home(window, root)
        settle(window)
        QTest.keyClick(window, Qt.Key.Key_F1)
        until(lambda: picker.property("open") is True, "the Options menu")
        for _ in range(i):
            QTest.keyClick(window, Qt.Key.Key_Down)
        settle(window)
        title = picker.property("title")
        choices = descendant(picker, "choices")
        tap_row(window, choices, lambda i=i, choices=choices: choice(choices, i))
        until(lambda title=title: picker.property("open") is False or picker.property("title") != title, f"a tap picks entry {i}")
        assert picker.property("title") != title or picker.property("index") == i


def entry(line):
    e = line.property("entry")
    return e if isinstance(e, dict) else e.toVariant()


def lines(rows):
    """The list's rows in order, those the cursor stops on with their index."""
    built = [c for c in items(rows) if c.property("entry") is not None and c.property("focused") is not None]
    dead = ("info", "static")
    return [(i, c) for i, c in enumerate(built) if not (e := entry(c)).get("heading") and e.get("type") not in dead and not e.get("disabled")]


def sweep(window, root, rows, skip=lambda entry: False):
    """Every row of `rows` tapped: the first tap puts the cursor on it, the next one is A."""
    picked = record(rows.activated)
    depth = root.property("depth")
    stops = [i for i, c in lines(rows) if not skip(entry(c))]
    assert stops, "no row to tap"
    view = next(c for c in items(rows) if "Flickable" in c.metaObject().className())
    for i in stops:
        for _ in range(len(lines(rows))):
            if rows.property("index") >= i:
                break
            QTest.keyClick(window, Qt.Key.Key_Down)
        QTest.keyClick(window, Qt.Key.Key_Up)
        settle(window)
        line = lambda i=i: dict(lines(rows)).get(i)
        if rows.property("index") != i:
            tap_row(window, view, line)
            until(lambda i=i: rows.property("index") == i, f"a tap moves to row {i}")
        del picked[:]
        tap_row(window, view, line)
        until(lambda: picked, f"a tap on the row under the cursor, {i}, is A")
        assert picked[0][0] == i
        settle(window)
        back = lambda: root.property("depth") == depth and rows.property("activeFocus")
        for _ in range(3):
            if back():
                break
            QTest.keyClick(window, Qt.Key.Key_Escape)
            settle(window)
        assert back(), f"B comes back to the list from row {i}"


@pytest.mark.slow
def test_a_tap_reaches_every_row_of_the_addons_list_and_of_appearance(api):
    look = Look(api, "steam", height=800)
    try:
        get_more(look, "module")
        until(lambda: current_row(look.page("formPage")).get("key") == "addon", "the add-ons list lands")
        settle(look.window)
        sweep(look.window, look.root, descendant(look.page("formPage"), "settingsRows"))
        appearance = look.settings("themes")
        settle(look.window)
        QTest.keyClick(look.window, Qt.Key.Key_Right)
        until(lambda: descendant(appearance, "settingsRows").property("activeFocus"), "into Appearance's rows")
        sweep(look.window, look.root, descendant(appearance, "settingsRows"), skip=lambda e: e.get("action") == "theme")
        rows = descendant(appearance, "settingsRows")
        while rows.property("index") > 0:
            QTest.keyClick(look.window, Qt.Key.Key_Up)
        view = next(c for c in items(rows) if "Flickable" in c.metaObject().className())
        for _ in range(2):
            tap_row(look.window, view, lambda: dict(lines(rows)).get(1))
            settle(look.window)
        until(lambda: api.theme.current != "steam", "two taps on another look switch to it")
    finally:
        look.close()
