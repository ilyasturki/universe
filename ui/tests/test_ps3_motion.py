from itertools import pairwise

import pytest
from looks import FocusTrace, Look, settle
from PySide6.QtCore import QPointF, Qt
from uitest import descendants, pump, until

pytestmark = pytest.mark.slow
IN = Qt.Key.Key_Return
OUT = Qt.Key.Key_Escape


@pytest.fixture
def ps3(api):
    look = Look(api, "ps3")
    look.home()
    yield look
    look.close()


def painted(item):
    opacity = 1.0
    while item is not None:
        if not item.isVisible():
            return 0.0
        opacity *= item.opacity()
        item = item.parentItem()
    return opacity


def level(column):
    """How far across its icons stand, how opaque its titles are, and whether it says that it is empty."""
    x = column.mapToScene(QPointF(column.property("anchorX"), 0)).x()
    said = any(painted(label) > 0.01 for label in descendants(column, "emptyLabel"))
    return x, painted(column) * column.property("wording"), said


def at_rest(watch):
    was = [None]

    def still():
        was.append(watch())
        pump(200)
        return was[-1] == was[-2]

    until(still, "it never comes to rest")


def move(look, key, watch, turn=None):
    """Every frame from `key` to rest; `turn`, a second key pressed once the outer level is about half way."""
    settle(look.window)
    rest = watch()[0]
    trace = FocusTrace(look.window, watch=watch)
    look.send(key)
    at = None
    if turn is not None:
        until(lambda: trace.seen and abs(trace.seen[-1][0] - rest) > 0.3 * look.window.width() * 298 / 1920)
        at = len(trace.seen)
        look.send(turn)
    at_rest(watch)
    return trace.stop(), at


def held(frames):
    assert not [f for f in frames if f[2] or f[5]], "a level says that it is empty on the way"
    assert not [f for f in frames if min(f[1], f[4]) > 0.4], "both levels' titles are read at once"


def glides(xs, way):
    assert all((b - a) * way >= -0.5 for a, b in pairwise(xs)), f"it goes back on its way: {xs}"


def traced_folder(look, watch, enter, leave):
    aside = look.window.width() * 200 / 1920
    trace, _ = move(look, enter, watch)
    held(trace.seen)
    glides([f[0] for f in trace.seen], -1)
    glides([f[3] for f in trace.seen if f[4] > 0.01], 1)
    assert trace.seen[0][0] - trace.seen[-1][0] > aside
    assert (trace.seen[-1][1], trace.seen[-1][4]) == (0, 1)

    trace, _ = move(look, leave, watch)
    held(trace.seen)
    glides([f[0] for f in trace.seen], 1)
    left = [f[3] for f in trace.seen if f[4] > 0.01]
    glides(left, -1)
    assert left[-1] < left[0], "the level left is gone at once"
    assert trace.seen[-1][0] - trace.seen[0][0] > aside
    assert (trace.seen[-1][1], trace.seen[-1][4]) == (1, 0)

    trace, at = move(look, enter, watch, turn=leave)
    held(trace.seen)
    xs = [f[0] for f in trace.seen]
    far = xs.index(min(xs))
    assert at - 1 <= far <= at + 3, "it turns where it is"
    glides(xs[: far + 1], -1)
    glides(xs[far:], 1)
    assert xs[-1] == pytest.approx(xs[0], abs=0.5)
    assert trace.seen[-1][1] == 1


def test_a_folder_of_the_home_slides_in_and_back_and_turns_half_way(ps3):
    home = ps3.home()
    column = home.property("currentColumn")
    entries = column.property("entries").toVariant()
    column.setProperty("index", next(i for i, e in enumerate(entries) if e.get("act") == "library" or e["title"] == "All Games"))
    until(lambda: column.property("pos") == column.property("index"))

    def watch():
        pages = [level(c) for c in descendants(ps3.window.contentItem(), "grid")]
        return level(column) + (max(pages, key=lambda p: p[1]) if pages else (0, 0, False))

    traced_folder(ps3, watch, IN, OUT)


def test_a_folder_of_all_games_slides_in_and_back_and_turns_half_way(ps3, api):
    api.memory.set("ps3LibraryGroup", 2)
    page = ps3.library()
    grid = until(lambda: descendants(page, "grid"))[0]
    until(lambda: grid.property("count") > 0 and painted(grid) == 1)
    outer = [e["title"] for e in grid.property("entries").toVariant()]

    def watch():
        columns = [grid, *descendants(page, "gridLeft")]

        def shows_outer(c):
            return [e["title"] for e in c.property("entries").toVariant()] == outer

        over = [level(c) for c in columns if shows_outer(c)]
        under = [level(c) for c in columns if not shows_outer(c) and c.property("count") > 0]
        gone = (ps3.window.width() * (267 / 1920), 0, False)
        return (over[0] if over else gone) + (under[0] if under else (0, 0, False))

    traced_folder(ps3, watch, IN, OUT)


def test_closing_information_flies_the_icon_back_to_its_place(ps3):
    home = ps3.home()
    column = home.property("currentColumn")
    settle(ps3.window)

    def head():
        icons = [i for i in descendants(ps3.window.contentItem(), "infoIcon") if painted(i) > 0.5]
        return [i.mapToScene(QPointF(i.width() / 2, i.height() / 2)).x() for i in icons]

    start = level(column)[0]
    trace = FocusTrace(ps3.window, watch=head)
    ps3.send(Qt.Key.Key_I)
    until(head)
    at_rest(head)
    rest = trace.stop().seen[-1][0]
    glides([f[0] for f in trace.seen if f], 1)
    assert rest > start + 60

    trace = FocusTrace(ps3.window, watch=lambda: (head(), column.property("lifted")))
    ps3.send(OUT)
    until(lambda: trace.seen and not trace.seen[-1][0])
    flown = [f[0] for f, _ in trace.stop().seen if f]
    glides(flown, -1)
    assert flown[-1] == pytest.approx(start, abs=12), "it lands where the cross has it"
    assert all(lifted for f, lifted in trace.seen if f), "the icon is drawn twice"
    until(lambda: column.property("lifted") is False)
