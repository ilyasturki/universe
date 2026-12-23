from PySide6.QtCore import Qt
from PySide6.QtGui import QFont
from uitest import until

from . import OWN_CONTROLS, OWN_PAGE, Look, invoke, read


class Adapter(Look):
    """The PS5 look: a list's groups are sub-sections, the quick settings a Control Center."""

    NAMES = {"achievementsPage": "achievements"}
    PANEL = "controlCenter"
    SCOPE = "ccScope"
    BESIDE_THE_CARD = [(0, 100, 270, 650), (1010, 100, 1280, 650)]
    STRENGTHENED = ["textSecondary", "textDisabled", "hairline"]
    ARTLESS_TILE = "TileArt"
    ABSENT = {"settings:performance": OWN_CONTROLS, "settings:controllers": OWN_PAGE, "settings:storage": OWN_PAGE}
    # Light, with DemiBold or Bold for emphasis.
    WEIGHTS = {QFont.Weight.Light.value, QFont.Weight.DemiBold.value, QFont.Weight.Bold.value}

    @classmethod
    def by_design(cls, finding):
        """The hub cards of the next row and a tile of the rail cut by the screen's edge, a store card the floating hint pill covers where the page scrolls, a gallery slide parked off to the side, a focused icon's ring just above its caption in the top bar, and the ring around the library rail's focused icon."""
        text = " | ".join(finding.items)
        cut = finding.kind in ("off-screen", "text-cut")
        return (
            (cut and ("HubCard" in text or text.startswith("tileTitle")))
            or (finding.kind == "overshoot" and text.startswith("GalleryViewer/Item/Item/Image"))
            or (finding.kind == "overshoot" and text.startswith("libraryPage/LibraryRail/Item/Rectangle"))
            or (finding.kind == "cut-by-frame" and text.startswith("Item/TopBar/Item/Label"))
            or (finding.kind == "occluded" and text.startswith("Item/StoreTile/") and "installPage/Rectangle" in text)
        )

    def to_row(self, page, **want):
        parts = read(page, "parts")
        at = next(i for i, part in enumerate(parts) if any(all(r.get(k) == v for k, v in want.items()) for r in part["rows"]))
        self.press(Qt.Key.Key_Down, at - page.property("part"))
        until(lambda: page.property("part") == at, "the part under the cursor opens")
        self.press(Qt.Key.Key_Right)
        super().to_row(page, **want)

    def install_titles(self, page):
        rows = self.api.screens.sources.rows
        return sorted({rows[int(i)]["title"] for c in read(page, "collections") or [] for i in c["items"]})

    def adopt_menu(self, page, rows, at):
        menu = self.menu()
        invoke(page, "openCard", rows[at])
        until(lambda: [i["act"] for i in read(page, "cardActions")] == ["adopt", "more"], "add it, or more")
        page.setProperty("cardIndex", 1)
        self.press(Qt.Key.Key_Return)
        until(lambda: menu.property("open") is True and self.acts(menu) == ["trash"], "more: delete its files")
        return menu

    @classmethod
    def quick_group(cls, panel, group):
        panel.setProperty("icon", [i["id"] for i in read(panel, "icons")].index(group))
        panel.setProperty("zone", "panel")

    def quick_row(self, overlay, panel, group, row):
        self.quick_group(panel, group)
        panel.setProperty("row", self.quick_rows(panel).index(row))

    @classmethod
    def quick_rows(cls, panel):
        return [r["id"] for r in read(panel, "panelRows")]

    @classmethod
    def quick_home(cls, panel):
        invoke(panel, "act", "home")
