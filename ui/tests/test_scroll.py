import pytest
from looks import focus_names, invoke, read
from PySide6.QtCore import QCoreApplication, QEvent, QObject, QPointF, Qt, QUrl
from PySide6.QtQuick import QQuickItem, QQuickView
from PySide6.QtTest import QTest
from uitest import descendant, descendants, pump, settle, until

from universe_ui import host

LIST = """
import QtQuick
import "UI_DIR"

Item {
    width: 400
    height: 600
    property alias index: list.currentIndex
    property alias rows: list.model

    ListView {
        id: list
        objectName: "list"
        anchors.fill: parent
        model: 60
        interactive: false
        highlightFollowsCurrentItem: false
        delegate: Item {
            width: 400
            height: 100
        }

        Scroller {}
    }
}
"""

SCRUB = """
import QtQuick
import "UI_DIR"

Item {
    property alias pos: scrub.scrubPos

    QtObject {
        id: player
        property real position: 0
        property int playbackState: 0
    }

    Scrubber {
        id: scrub
        objectName: "scrub"
        player: player
        duration: 3600000
        active: true
    }
}
"""


@pytest.fixture
def load(api, tmp_path):
    views = []

    def load(scene):
        path = tmp_path / f"scene{len(views)}.qml"
        path.write_text(scene.replace("UI_DIR", (host.QML_DIR / "ui").as_uri()))
        view = QQuickView()
        view.rootContext().setContextProperty("api", api)
        view.setSource(QUrl.fromLocalFile(str(path)))
        assert view.status() == QQuickView.Status.Ready, view.errors()
        view.show()
        until(view.isExposed)
        views.append((view, api))
        return view.rootObject(), api

    yield load
    for view, _ in views:
        view.close()
        view.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)


def shown(root, index):
    """Where row `index` sits in the view: 0 at its top edge, 500 at its bottom one."""
    return index * 100 - root.findChild(QObject, "list").property("contentY")


def test_a_row_past_the_edge_slides_in_and_rests_on_it(load):
    root, _ = load(LIST)
    root.setProperty("index", 8)
    pump(40)
    assert 0 < shown(root, 8) - 500 < 199, "on its way, not there at once"
    until(lambda: abs(shown(root, 8) - 500) < 0.5, "the row's bottom on the view's", 1000)


def test_steps_faster_than_the_slide_keep_the_row_in_view(load):
    root, _ = load(LIST)
    worst = 0
    for i in range(1, 13):
        root.setProperty("index", i)
        pump(90)
        worst = max(worst, shown(root, i) - 500)
    assert worst < 100, f"the row ran {worst:.0f} px past the edge: the view fell behind the cursor"


def test_the_last_row_far_off_screen_is_reached(load):
    root, _ = load(LIST)
    root.setProperty("index", 59)
    until(lambda: abs(shown(root, 59) - 500) < 0.5, "a row with no delegate yet is found and shown", 1000)


def test_a_cursor_moved_with_the_model_lands_at_once(load):
    root, _ = load(LIST)
    root.setProperty("rows", 80)
    root.setProperty("index", 50)
    pump(20)
    assert 0 <= shown(root, 50) <= 500, "placed in the same frame, no slide across fifty rows"


def test_a_held_d_pad_scrubs_further_the_longer_it_is_held(load):
    root, _ = load(SCRUB)
    scrub = root.findChild(QObject, "scrub")
    invoke(scrub, "stepBy", 1, False)
    assert root.property("pos") == 10000
    pump(500)
    invoke(scrub, "stepBy", 1, True)
    assert root.property("pos") - 10000 > 13000, "half a second in, the step has grown by about 2^0.5"
    invoke(scrub, "stepBy", -1, False)
    assert root.property("pos") - 10000 > 13000 - 10000 - 1, "a fresh press starts again at one step"


def test_the_stick_held_at_full_tilt_scrubs_faster_and_faster(load):
    root, api = load(SCRUB)
    api.pad.set("rightX", 1.0)
    pump(300)
    first = root.property("pos")
    pump(300)
    second = root.property("pos") - first
    api.pad.set("rightX", 0.0)
    assert second > first * 1.1, f"{first:.0f} ms in the first 300 ms, {second:.0f} in the next: no faster"


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_a_card_of_hundreds_of_rows_keeps_a_screens_worth_and_its_last_row_is_drawn(api, fake, look):
    library = fake.core._data["source_library"]["gog"]
    library += [{**library[-1], "id": f"extra-{n}", "title": f"Extra {n:03}"} for n in range(400)]
    page = look.install()
    until(lambda: len(look.install_titles(page)) > 400)
    settle(api.screens.sources)
    cards = descendant(page, "settingsCards")
    until(lambda: "settingsCards" in focus_names(look.window) and cards.property("index") >= 0)
    look.press(Qt.Key.Key_End)
    last = read(page, "content")["groups"][-1]["rows"][-1]
    until(lambda: cards.property("index") == last)

    def drawn():
        rows = [c for c in descendants(cards, "settingsRow") if c.isVisible()]
        at = next((c for c in rows if c.property("focused")), None)
        return at and 0 <= at.mapToScene(QPointF(0, at.height())).y() <= look.window.height() and rows

    shown = until(drawn, "the last row, lit, is on the screen")
    assert len(shown) < 100
    look.press(Qt.Key.Key_Home)
    until(lambda: cards.property("index") != last and drawn())


@pytest.mark.parametrize("look", ["switch2", "wiiu", "steam"], indirect=True)
def test_a_long_section_makes_its_far_rows_after_it_opens_or_at_once_for_the_cursor(look):
    page = look.settings("runners")
    rows = until(lambda: descendant(page, "settingsRows"))
    until(lambda: len(read(rows, "model")) > 10)
    until(lambda: rows.property("filled") >= len(read(rows, "model")), "the rest follows by itself")
    long = [{"key": f"row-{n}", "label": f"Row {n}", "type": "action", "detail": "One line." if n % 9 == 0 else ""} for n in range(200)]
    rows.setProperty("model", long)
    made = rows.property("filled")
    assert made < 60
    rows.setProperty("index", 199)
    assert rows.property("filled") >= 200


def lit_game(grid, view_height):
    """The game of the tile the cursor lights, or "add" for the tile after the last, once it is drawn whole within the window."""
    pending = [grid]
    while pending:
        item = pending.pop()
        pending += item.childItems()
        lit = item.property("selected") or item.property("focused")
        game = item.property("game")
        ident = getattr(game, "id", None) or (isinstance(game, QObject) and game.property("id")) or (item.objectName() == "addCell" and "add")
        if lit and ident and item.isVisible():
            top = item.mapToScene(QPointF(0, 0)).y()
            if top >= 0 and top + item.height() <= view_height:
                return ident
    return None


# Qt's view cancels, by its old row, a tile it was still making ahead when the list shrank.
@pytest.mark.qt_log_ignore("DelegateModel::cancel: index out range", extend=True)
@pytest.mark.slow
@pytest.mark.parametrize("look", ["reprise", "ps5", "switch2", "wiiu", "steam"], indirect=True)
def test_a_library_narrowed_while_scrolled_far_draws_its_first_game_under_the_cursor(fake, look):
    games = fake.core._data["games"]
    template = next(g for g in games if not g.get("hidden"))
    copies = [{**template, "id": f"copy-{n}", "title": f"{'Amber' if n % 9 == 0 else 'Basalt'} {n:03}"} for n in range(500)]
    games += copies
    fake.libraryChanged.emit([])
    page = look.library()
    grid = page.findChild(QQuickItem, "grid") or next(i for i in page.findChildren(QQuickItem) if i.inherits("QQuickGridView"))
    cursor = "index" if grid.property("index") is not None else "currentIndex"
    whole = until(lambda: (n := grid.property("count")) and n > 500 and n)

    def rests_on(at):
        until(lambda: grid.property(cursor) == at)
        until(lambda: lit_game(grid, look.window.height()), f"row {at} is drawn under the cursor")

    def scroll_far():
        look.press(Qt.Key.Key_Down, 30)
        until(lambda: grid.property(cursor) > 100)
        rests_on(grid.property(cursor))

    def search(text):
        invoke(page, "act" if look.name == "steam" else "railAction", "search")
        sheet = look.find("textSheet")
        until(lambda: sheet.property("open"))
        look.press(Qt.Key.Key_Backspace, 8)
        for letter in text:
            QTest.keyClick(look.window, letter)
        look.press(Qt.Key.Key_Return)
        until(lambda: not sheet.property("open"))

    scroll_far()
    if look.name != "reprise":
        search("amber")
        until(lambda: grid.property("count") == 56)
        rests_on(0)
        assert lit_game(grid, look.window.height()).startswith("copy-")
        look.press(Qt.Key.Key_Down)
        rests_on(grid.property("columns"))
        search("")
        until(lambda: grid.property("count") == whole)
        pump(300)
        until(lambda: lit_game(grid, look.window.height()), "the cursor's tile is drawn in the whole library")
        scroll_far()
        page.setProperty("sortMode", 1)
        pump(300)
        until(lambda: lit_game(grid, look.window.height()), "the cursor's tile is drawn in another order")
        scroll_far()
    held = lit_game(grid, look.window.height())
    gone = [g["id"] for g in copies if g["id"] != held][:400]
    for ident in gone:
        fake.set(ident, "hidden", "true")
    fake.libraryChanged.emit(gone)
    until(lambda: grid.property("count") == whole - 400)
    pump(300)
    until(lambda: lit_game(grid, look.window.height()), "the cursor's tile is drawn once the games around it left")
    look.press(Qt.Key.Key_Up)
    until(lambda: lit_game(grid, look.window.height()))
