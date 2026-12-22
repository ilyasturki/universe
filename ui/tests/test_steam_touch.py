import pytest
from looks import Look, settle
from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QMetaObject, QPointF, Qt
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest
from uitest import until

from universe_ui import gamepad


@pytest.fixture
def deck(api):
    shown = Look(api, "steam", height=800)
    yield shown.window, shown.root
    shown.close()


def centre(item, dx=0.5, dy=0.5):
    p = item.mapToScene(QPointF(item.width() * dx, item.height() * dy))
    return p.x(), p.y()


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


def test_the_menu_hint_opens_the_menu_and_a_tap_beside_it_closes_it(deck):
    window, root = deck
    settle(window)
    gamepad.touch(window, [(60, window.height() - 18)])
    until(lambda: root.property("drawer") == "menu", "the Menu hint is a button")
    settle(window)
    gamepad.touch(window, [(window.width() - 40, window.height() / 2)])
    until(lambda: root.property("drawer") == "", "a tap on the dimmed page closes the menu")


def test_a_right_click_on_a_capsule_opens_its_options(deck):
    window, root = deck
    settle(window)
    QTest.mouseClick(window, Qt.MouseButton.RightButton, Qt.KeyboardModifier.NoModifier, QPointF(*centre(capsule(root, 1))).toPoint())
    home = root.findChild(QQuickItem, "homePage")
    until(lambda: home.property("index") == 1, "a right click picks the capsule")
    until(lambda: not home.property("activeFocus"), "and opens its options")
