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

    @staticmethod
    def by_design(finding):
        """The name bubble over the row above it, the keyboard's mode mark in the empty descent of its caption, and the frame of an album tile beside the length of the one above."""
        text = " | ".join(finding.items)
        return (
            (finding.kind == "text-over-text" and "IconBubble" in text)
            or (finding.kind == "on-the-rule" and any(f'Label "{caption}"' in text for caption in ("ABC", "#+=")))
            or (finding.kind == "cut-by-frame" and text.startswith("Loader/Item/Rectangle/Label") and "focusOutline" in text)
        )

    def keys_to_look(self, page, ident):
        yield Qt.Key.Key_Down
        until(lambda: page.property("zone") == "rows", "Down from the carousel reaches the rows")
        rows = page.findChild(QObject, "settingsRows")
        for _ in range(20):
            if theme_rows(page)[read(rows, "index")].get("theme") == ident:
                return
            yield Qt.Key.Key_Down
        raise AssertionError(f"no key reaches {ident}")
