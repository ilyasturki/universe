"""The Steam look's transitions, held frame by frame."""

import pytest
from looks import Look, items, settle
from PySide6.QtCore import QRectF, Qt
from PySide6.QtQuick import QQuickItem
from uitest import until


@pytest.fixture
def deck(api):
    shown = Look(api, "steam", height=800)
    shown.home()
    settle(shown.window)
    yield shown
    shown.close()


def painted(item):
    """How opaque `item` reaches the screen."""
    opacity = 1.0
    while item is not None:
        if not item.isVisible():
            return 0.0
        opacity *= item.opacity()
        item = item.parentItem()
    return opacity


class Frames:
    """`sample()` at every frame the window draws while it runs."""

    def __init__(self, window, sample):
        self.window = window
        self.sample = sample
        self.seen = []
        window.frameSwapped.connect(self._frame)

    def _frame(self):
        self.seen.append(self.sample())

    def stop(self):
        self.window.frameSwapped.disconnect(self._frame)
        assert self.seen, "no frame drawn while traced"
        return self.seen


def headers(window):
    """The status bars drawn now: each one's opacity and place."""
    found = []
    for item in items(window.contentItem()):
        if item.metaObject().className().startswith("TopBar_"):
            opacity = painted(item)
            if opacity > 0.01:
                found.append((round(opacity, 2), item.mapRectToScene(QRectF(0, 0, item.width(), item.height())).getRect()))
    return found


def at_rest(item):
    def settled(item=item):
        while item is not None:
            if item.opacity() < 1 or item.scale() < 1:
                return False
            item = item.parentItem()
        return True

    until(settled, "the screen has arrived")


@pytest.mark.slow
def test_one_header_stays_still_from_home_to_a_page_and_back(deck):
    window = deck.window
    before = headers(window)
    assert len(before) == 1

    trace = Frames(window, lambda: headers(window))
    deck.press(Qt.Key.Key_Return)
    at_rest(deck.page("gamePage"))
    deck.press(Qt.Key.Key_Escape)
    at_rest(deck.home())
    until(lambda: deck.root.property("depth") == 0, "home again")
    settle(window)
    deck.root.menuPick("library")
    at_rest(deck.page("allSoftwarePage"))
    deck.press(Qt.Key.Key_Escape)
    at_rest(deck.home())

    frames = trace.stop()
    assert len(frames) > 10
    assert [f for f in frames if f != before] == []
