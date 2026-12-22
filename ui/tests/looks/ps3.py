from PySide6.QtCore import Qt
from PySide6.QtGui import QFont
from PySide6.QtTest import QTest
from uitest import until

from . import OWN_CONTROLS, OWN_PAGE, Look, focus_names, invoke, read


class Adapter(Look):
    """The PS3 look: everything is a column of the cross, the quick settings the cross over the game."""

    NAMES = {"achievementsPage": "achievements"}
    NEXT_GAME = Qt.Key.Key_Down
    OFF_KEYPAD = ("All Games", "Statistics")
    PANEL = "inGameXmb"
    SCOPE = "xmbScope"
    PAUSE_GROUP = "settings"
    PANEL_CURSOR = "cursor"
    # Below these the wave's crests cross the screen.
    BESIDE_THE_CARD = [(0, 100, 150, 340), (1130, 100, 1280, 340)]
    STRENGTHENED = ["textSecondary", "textDisabled", "hairline"]
    ABSENT = {"settings:performance": OWN_CONTROLS, "settings:controllers": OWN_PAGE, "settings:storage": OWN_PAGE}
    # Light, DemiBold and Bold are the shared lock screen's, pad art's and look picker's.
    WEIGHTS = {QFont.Weight.Light.value, QFont.Weight.Normal.value, QFont.Weight.Medium.value, QFont.Weight.DemiBold.value, QFont.Weight.Bold.value}

    def home(self):
        page = super().home()
        column = page.property("currentColumn")
        if column is not None:
            until(lambda: column.property("pos") == column.property("index"), "the cross comes to rest")
        return page

    def row_here(self, page):
        # The row itself has no size: its touch area is what a finger hits.
        row = super().row_here(page)
        return next(c for c in row.childItems() if c.objectName() == "rowHit")

    def find_setting(self, query):
        search = self.api.screens.search
        self.open("pages/SettingsPage.qml")
        page = self.open("pages/SettingsSearchPage.qml")
        until(lambda: search.ready)
        search.query = query
        return self._at_the_hits(page)

    def adopt_menu(self, page, rows, at):
        menu = self.menu()
        invoke(page, "openCard", rows[at])
        until(lambda: [i["act"] for i in read(page, "cardActions")] == ["adopt", "more"], "add it, or more")
        until(lambda: "installScreen" in focus_names(self.window), "the card takes the pad")
        page.setProperty("cardIndex", 1)
        self.press(Qt.Key.Key_Return)
        until(lambda: menu.property("open") is True and self.acts(menu) == ["trash"], "more: delete its files")
        return menu

    @classmethod
    def quick_group(cls, panel, group):
        # Every group is the one Settings column here.
        invoke(panel, "goTo", "settings")
        invoke(panel, "focusColumn")

    def quick_row(self, overlay, panel, group, row):
        self.quick_group(panel, group)
        until(lambda: row in self.quick_rows(panel), f"no {row} row")
        panel.setProperty("cursor", self.quick_rows(panel).index(row))
        entry = read(panel, "entries")["settings"][panel.property("cursor")]
        if entry.get("steps"):
            QTest.keyClick(overlay, Qt.Key.Key_Return)

    @classmethod
    def quick_rows(cls, panel):
        return [e["key"] for e in read(panel, "entries")["settings"]]

    @classmethod
    def quick_home(cls, panel):
        invoke(panel, "activate", {"key": "home"})
