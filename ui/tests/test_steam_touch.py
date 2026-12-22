import threading

import pytest
from looks import Look, items, settle
from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QMetaObject, QPointF, Qt
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest
from uitest import descendant, until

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


def test_a_tap_picks_a_capsule_and_the_next_one_opens_it(deck):
    window, root = deck
    home = root.findChild(QQuickItem, "homePage")
    settle(window)
    gamepad.touch(window, [centre(capsule(root, 1))])
    until(lambda: home.property("index") == 1, "the first tap moves the cursor only")
    assert root.property("depth") == 0
    until(lambda: capsule(root, 1).property("focused") is True, "the cursor has arrived")
    settle(window)
    gamepad.touch(window, [centre(capsule(root, 1))])
    until(lambda: root.property("depth") == 1 or root.property("launching") is True, "a tap on the capsule under the cursor is A")


def test_the_play_button_cancels_the_launch_it_started(deck, api, fake, monkeypatch):
    window, root = deck
    making = threading.Event()
    real = fake.core.prepare_launch
    monkeypatch.setattr(fake.core, "prepare_launch", lambda ident: (making.wait(5), real(ident)))
    settle(window)
    gamepad.touch(window, [centre(capsule(root, 0))])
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
    QTest.mouseClick(window, Qt.MouseButton.RightButton, Qt.KeyboardModifier.NoModifier, QPointF(*centre(capsule(root, 1))).toPoint())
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
