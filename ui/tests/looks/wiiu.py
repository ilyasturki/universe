from PySide6.QtCore import QObject, Qt
from uitest import until

from . import read, theme_rows
from .switch2 import Adapter as Switch2


class Adapter(Switch2):
    """The Wii U look: its pages and pickers are the Switch 2 look's, its menu is its own."""

    EMPTY_HOME_ADDS = True
    ARTLESS_TILE = "Icon"
    CURSORS = {"homePage": ("homeGrid", "plaza")}
    # Its Power icon stands mid-screen, under the keypad's 0.
    OFF_KEYPAD = ("Mini Metro", "All Software")

    def keys_to_look(self, page, ident):
        yield Qt.Key.Key_Down
        until(lambda: page.property("zone") == "rows", "Down from the carousel reaches the rows")
        rows = page.findChild(QObject, "settingsRows")
        for _ in range(20):
            if theme_rows(page)[read(rows, "index")].get("theme") == ident:
                return
            yield Qt.Key.Key_Down
        raise AssertionError(f"no key reaches {ident}")
