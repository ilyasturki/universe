import pytest
from looks import LOOKS, Look, activate, content_rows, settle
from PySide6.QtCore import QObject, QPointF, Slot
from PySide6.QtQml import QQmlEngine, QQmlExpression
from uitest import descendants, until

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
