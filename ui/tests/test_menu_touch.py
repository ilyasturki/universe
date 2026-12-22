import pytest
from looks import Look, invoke, read
from PySide6.QtCore import QPointF
from uitest import descendants, until

from universe_ui import gamepad


@pytest.mark.parametrize("name", ["reprise", "ps5", "switch2", "wiiu", "steam"])
def test_a_tap_on_a_pop_up_menus_row_acts_on_that_row(api, name):
    look = Look(api, name)
    try:
        if name in ("switch2", "wiiu", "steam"):
            spec = {"title": "Language", "choices": ["English", "Français", "Deutsch"], "index": 0}
            invoke(look.root, "pick", spec, None)
            menu = look.menu()
            keys = spec["choices"]
        else:
            look.game_page("the-technomancer")
            look.open_game_menu()
            menu = look.menu()
            keys = [i.get("act") for i in read(menu, "items")]
        other = (menu.property("index") + 1) % len(keys)

        def shown():
            pills = descendants(menu, "menuRow")
            rows = [pill.parentItem() if name in ("switch2", "wiiu", "steam") else pill for pill in pills]
            rows = sorted({row for row in rows if row.isVisible()}, key=lambda row: row.mapToScene(QPointF(0, 0)).y())
            return rows if len(rows) == len(keys) else None

        row = until(shown, "the menu's rows")[other]
        at = row.mapToScene(QPointF(row.width() / 2, row.height() / 2))
        gamepad.touch(look.window, [(at.x(), at.y())])
        until(lambda: menu.property("open") is False or menu.property("index") == other, "the tap lands")
        assert menu.property("index") == other, keys
    finally:
        look.close()
