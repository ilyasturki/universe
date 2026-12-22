"""The Steam look's transitions, held frame by frame."""

import pytest
from looks import FocusTrace, Look, items, settle
from PySide6.QtCore import QPointF, QRectF, Qt
from uitest import descendant, until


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


def drawn(views):
    """Each of `views` that is on screen: its name, how opaque, how far across, and what it lists."""
    found = []
    for view in views:
        opacity = painted(view)
        if opacity > 0.01:
            model = view.property("model")
            listed = tuple(card["title"] for card in model.toVariant()) if hasattr(model, "toVariant") else ()
            found.append((view.objectName(), round(opacity, 3), round(view.mapToScene(QPointF(0, 0)).x(), 1), listed))
    return found


def traced_change(deck, views, key, way):
    """What `views` drew before `key`, and every frame on the way to the tab it picks."""
    window = deck.window
    [before] = drawn(views)
    rest = before[2]
    trace = Frames(window, lambda: drawn(views))
    deck.press(key)

    def arrived():
        now = trace.seen[-1] if trace.seen else []
        return any(len(f) == 1 and (f[0][2] - rest) * way > 0 for f in trace.seen) and len(now) == 1 and now[0][1:3] == (1.0, rest)

    until(arrived, "the new tab has slid in")
    frames = trace.stop()
    assert all(len(f) <= 1 for f in frames), "both tabs drawn at once"
    return before, [f[0] for f in frames if f and f[0][2] != rest]


def tab_change(deck, views, key, way):
    """Presses `key` and holds every frame to the console's change: the old content leaves away from the tab picked, then
    the new one comes in from its side, one of the two on screen at a time."""
    back = Qt.Key.Key_Q if key == Qt.Key.Key_E else Qt.Key.Key_E
    for _ in range(5):
        before, moving = traced_change(deck, views, key, way)
        rest = before[2]
        leaving = [f for f in moving if (f[2] - rest) * way < 0]
        if leaving:
            break
        # A loaded machine can draw no frame in the 80 ms the old tab takes to leave.
        traced_change(deck, views, back, -way)
    coming = [f for f in moving if (f[2] - rest) * way > 0]
    assert leaving and coming and moving == leaving + coming
    assert all(f[0] == before[0] and f[3] == before[3] and f[1] < 1 for f in leaving), "what leaves is the old tab"
    assert [abs(f[2] - rest) for f in coming] == sorted((abs(f[2] - rest) for f in coming), reverse=True)


def test_a_tab_of_the_library_slides_in_from_its_side(deck):
    deck.root.menuPick("library")
    page = deck.page("allSoftwarePage")
    at_rest(page)
    views = [descendant(page, "grid"), descendant(page, "groupGrid")]
    settle(deck.window)
    focus = FocusTrace(deck.window)

    tab_change(deck, views, Qt.Key.Key_E, 1)
    tab_change(deck, views, Qt.Key.Key_Q, -1)

    assert focus.stop().foreign("grid", "groupGrid") == []


@pytest.mark.parametrize("where", ["home", "game"])
def test_the_tabs_of_home_and_of_a_game_slide_and_keep_up_with_fast_presses(deck, where):
    if where == "home":
        page = deck.home()
        deck.press(Qt.Key.Key_Down)
        view = descendant(page, "homeCards")
    else:
        deck.press(Qt.Key.Key_Return)
        page = deck.page("gamePage")
        at_rest(page)
        deck.press(Qt.Key.Key_Down)
        view = descendant(page, "gameCards")
    settle(deck.window)
    focus = FocusTrace(deck.window)
    [(_, _, rest, _)] = drawn([view])

    tab_change(deck, [view], Qt.Key.Key_E, 1)
    tab_change(deck, [view], Qt.Key.Key_Q, -1)
    for _ in range(3):
        deck.send(Qt.Key.Key_E)
    last = 3 if where == "home" else 2
    until(lambda: page.property("tab") == last, "the presses all count")
    settle(deck.window)
    deck.send(Qt.Key.Key_Q)
    settle(deck.window)

    assert page.property("tab") == last - 1
    until(lambda: [f[1:3] for f in drawn([view])] == [(1.0, rest)], "the last tab comes to rest")
    assert focus.stop().foreign(page.objectName()) == []
