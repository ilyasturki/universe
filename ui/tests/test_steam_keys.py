import pytest
from looks import Look, settle
from PySide6.QtCore import Qt
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest
from uitest import descendant, until

from universe_ui import gamepad


@pytest.fixture
def deck(api):
    shown = Look(api, "steam", height=800)
    settle(shown.window)
    yield shown.window, shown.root
    shown.close()


def hold(window, key, repeats):
    gamepad.post_key(key, True, window=window, now=True)
    for _ in range(repeats):
        gamepad.post_key(key, True, True, window=window, now=True)
    gamepad.post_key(key, False, window=window, now=True)


def test_a_held_direction_walks_the_row_the_grid_and_the_menu(deck):
    window, root = deck
    home = root.findChild(QQuickItem, "homePage")
    hold(window, Qt.Key.Key_Right, 4)
    assert home.property("index") == 5
    hold(window, Qt.Key.Key_Left, 2)
    assert home.property("index") == 2

    root.menuPick("library")
    until(lambda: root.property("depth") == 1, "the library")
    grid = until(lambda: descendant(window.contentItem(), "grid"), "the library grid")
    until(lambda: grid.property("activeFocus"), "the grid has the cursor")
    settle(window)
    hold(window, Qt.Key.Key_Right, 3)
    assert grid.property("index") == 4
    hold(window, Qt.Key.Key_Left, 2)
    assert grid.property("index") == 1

    root.openDrawer("menu")
    menu = root.findChild(QQuickItem, "mainMenu")
    until(lambda: menu.property("slide") == 1, "the menu is in")
    before = menu.property("index")
    hold(window, Qt.Key.Key_Down, 3)
    assert menu.property("index") == before + 4


@pytest.mark.slow
@pytest.mark.parametrize("place", ["home", "library", "install", "journal", "media", "downloads", "stats", "controllers", "settings", "power", "quick"])
def test_accept_on_a_places_controls_raises_nothing(deck, place):
    window, root = deck
    for down in range(4):
        root.setProperty("drawer", "")
        root.goHome()
        root.menuPick(place)
        QTest.qWait(50)
        settle(window)
        for _ in range(down):
            QTest.keyClick(window, Qt.Key.Key_Down)
        QTest.keyClick(window, Qt.Key.Key_Return)
        QTest.qWait(50)
        settle(window)
        for _ in range(3):
            QTest.keyClick(window, Qt.Key.Key_Escape)
