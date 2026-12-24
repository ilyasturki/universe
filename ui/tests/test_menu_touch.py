import pytest
from looks import LOOKS, Look, activate, content_rows, settle
from PySide6.QtCore import QObject, QPointF, Slot
from PySide6.QtQml import QQmlEngine, QQmlExpression
from uitest import descendants, pump, until

from universe_ui import gamepad, themes


class Heard(QObject):
    def __init__(self):
        super().__init__()
        self.answers = []

    @Slot("QVariant")
    def hear(self, answer):
        self.answers.append(answer)


def run(item, script):
    expression = QQmlExpression(QQmlEngine.contextForObject(item), item, script)
    expression.evaluate()
    assert not expression.hasError(), expression.error().toString()


def tap_row(look, menu, name, at):
    """The row's place on screen once the menu has come to rest: a tap lands where the finger saw it."""

    def place():
        row = next((r for r in descendants(menu, name) if r.parentItem().isVisible() and QQmlEngine.contextForObject(r).contextProperty("index") == at), None)
        return row and row.mapToScene(QPointF(row.width() / 2, row.height() / 2))

    seen = []

    def still():
        settle(look.window)
        seen.append(place())
        return seen[-1] and len(seen) > 5 and seen[-5:] == [seen[-1]] * 5

    until(still, f"row {at} never came to rest")
    gamepad.touch(look.window, [(seen[-1].x(), seen[-1].y())])
    until(lambda: menu.property("open") is False, f"the tap on row {at} never closed the menu")
    until(lambda: not any(r.isVisible() for r in descendants(menu, name)), "the menu never faded out")


@pytest.mark.slow
@pytest.mark.parametrize("name", LOOKS)
def test_a_tap_runs_the_very_row_it_lands_on(api, name):
    look = Look(api, name)
    heard = Heard()
    look.engine.rootContext().setContextProperty("heard", heard)
    try:
        acts = ["first", "second", "third", "fourth"]
        items = ", ".join(f'{{label: "{a}", act: "{a}", action: "{a}"}}' for a in acts)
        for at in range(len(acts)):
            if look.stacked:
                run(look.root, f'menu("Options", [{items}], act => heard.hear(act))')
            else:
                run(look.menu(), f'show([{items}], null, Qt.rect(0, 0, 0, 0), "Options", act => heard.hear(act), 0)')
            tap_row(look, look.menu(), "menuRow", at)
        until(lambda: len(heard.answers) == len(acts))
        assert heard.answers == acts

        heard.answers.clear()
        for at in range(2):
            if look.stacked:
                run(look.root, 'dialogAsk({message: "Remove it?", buttons: ["Cancel", "Remove"], index: 0}, at => heard.hear(at))')
            else:
                run(look.dialog(), 'ask({message: "Remove it?", yes: "Remove", index: 0}, yes => heard.hear(yes ? 1 : 0))')
            tap_row(look, look.dialog(), "dialogButton" if look.stacked else "menuRow", at)
        until(lambda: len(heard.answers) == 2)
        assert heard.answers == [0, 1]

        if look.stacked:
            heard.answers.clear()
            for at in range(3):
                run(look.root, 'pick({title: "Language", choices: ["English", "Français", "Deutsch"], index: 0}, at => heard.hear(at))')
                tap_row(look, look.menu(), "menuRow", at)
            until(lambda: len(heard.answers) == 3)
            assert heard.answers == [0, 1, 2]
            return
        page = look.settings("accessibility")
        sizes = list(themes.TEXT_SIZES)
        # The size in use last, so that every tap changes it.
        for size in [s for s in sizes if s != api.theme.textSize] + [api.theme.textSize]:
            activate(page, content_rows(page), key="text_size")
            menu = look.value_menu(page)
            until(lambda menu=menu: menu.property("open") is True, "the size choices open")
            tap_row(look, menu, "menuRow", sizes.index(size))
            until(lambda size=size: api.theme.textSize == size, f"the tap on {size} set another size")
    finally:
        look.close()


@pytest.mark.slow
@pytest.mark.parametrize("name", ["switch2", "wiiu", "steam"])
def test_install_is_run_by_touch_alone(name, api, fake):
    library = fake.core._data["source_library"]["gog"]
    library.extend([{**library[0], "id": f"more-{i}", "title": f"More {i:02}", "installed": False, "game_id": ""} for i in range(40)])
    look = Look(api, name, 1280, 720)
    try:
        page = look.install()
        sources = api.screens.sources
        until(lambda: len(sources.rows) > 40)
        settle(look.window)

        def shown(item_name):
            """The items of the page a finger can reach, in reading order."""
            out = []
            for item in descendants(page, item_name):
                at = item.mapToScene(QPointF(item.width() / 2, item.height() / 2))
                if item.isVisible() and 120 < at.y() < look.window.height() - 100:
                    out.append((round(at.y()), round(at.x()), item))
            return [(item, x, y) for y, x, item in sorted(out, key=lambda o: o[:2])]

        def tap(x, y):
            settle(look.window)
            gamepad.touch(look.window, [(x, y)])

        grid = page.findChild(QObject, "installGrid")
        x = look.window.width() / 2
        for _ in range(4):
            gamepad.touch(look.window, [(x, 600 - k * 50) for k in range(9)])
        until(lambda: grid.property("contentY") > 800, "a drag scrolls the store far down")
        settle(look.window)
        assert not look.dialog().property("open"), "a drag is no tap"

        before = page.property("index")
        gamepad.post_wheel(look.window, x, 360, -1)
        until(lambda: page.property("index") > before, "a notch of the wheel moves down the store")
        settle(look.window)
        pump(400)

        tile, tx, ty = shown("installTile")[1]
        at = tile.property("at")
        tap(tx, ty)
        until(lambda: page.property("index") == at, "the first tap picks the game")
        assert not look.dialog().property("open")
        tap(tx, ty)
        tap_row(look, look.dialog(), "dialogButton", 1)
        until(lambda: sources.job is not None, "the install starts")

        bumper = descendants(page, "tabBumper")[-1]
        at_bumper = bumper.mapToScene(QPointF(bumper.width() / 2, bumper.height() / 2))
        tap(at_bumper.x(), at_bumper.y())
        until(lambda: page.property("tab") == 1)
        until(lambda: len(shown("installLine")) > 0)
        line, lx, ly = shown("installLine")[0]
        # Read before the tap: the job's progress rebuilds the row under it
        at = line.property("at")
        tap(lx, ly)
        until(lambda: page.property("rowIndex") == at, "a tap picks the row")
        if not look.menu().property("open") and not look.dialog().property("open"):
            tap(lx, ly)
        until(lambda: look.menu().property("open") or look.dialog().property("open"), "the row opens")
        over = look.menu() if look.menu().property("open") else look.dialog()
        until(lambda: over.property("activeFocus"))
        gamepad.post_wheel(look.window, 200, 360, -1)
        pump(100)
        assert over.property("activeFocus"), "the wheel leaves the pad with what is open"
        pump(400)
        tap(6, look.window.height() / 2)
        until(lambda: not look.menu().property("open") and not look.dialog().property("open"))

        pump(400)
        b = next(i for i in descendants(look.window.contentItem(), "hintB") if i.isVisible())
        at_b = b.mapToScene(QPointF(b.width() / 2, b.height() / 2))
        tap(at_b.x(), at_b.y())
        until(lambda: look.root.property("onHome"), "B's hint leaves the page")
    finally:
        look.close()


@pytest.mark.slow
@pytest.mark.parametrize("name", ["switch2", "wiiu", "steam"])
def test_the_wheel_moves_down_the_library(name, api, fake):
    games = fake.core._data["games"]
    games.extend([{**games[0], "id": f"more-{i}", "title": f"More {i:02}"} for i in range(40)])
    fake.libraryChanged.emit([f"more-{i}" for i in range(40)])
    look = Look(api, name, 1280, 720)
    try:
        page = look.library()
        grid = page.findChild(QObject, "grid")
        until(lambda: grid.property("activeFocus") and grid.property("count") > 40)
        settle(look.window)
        pump(400)
        gamepad.post_wheel(look.window, look.window.width() / 2, 360, -1)
        until(lambda: grid.property("index") > 0, "a notch of the wheel moves down the grid")
        at = grid.property("index")

        run(look.root, 'menu("Options", [{label: "One", act: "one"}], act => {})')
        menu = look.menu()
        until(lambda: menu.property("open") and menu.property("activeFocus"))
        pump(400)
        gamepad.post_wheel(look.window, 200, 360, -1)
        pump(100)
        assert menu.property("activeFocus") and grid.property("index") == at, "the wheel leaves the pad with what is open"
    finally:
        look.close()
