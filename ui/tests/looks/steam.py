from PySide6.QtCore import Qt
from uitest import until

from . import Look, invoke, read
from .switch2 import Adapter as Switch2


class Adapter(Switch2):
    """The Steam look: a game has a page of its own, its menu a picker; over a game the quick settings are a drawer."""

    GAME_PAGE = "pages/GamePage.qml"
    PANEL = "quickSettings"
    SCOPE = "quickScope"
    PAUSE_GROUP = "game"
    PANEL_CURSOR = "index"
    START_ON_HOME_OPENS_A_MENU = True
    EMPTY_HOME_ADDS = True
    LAUNCHED_FROM = "gamePage"
    LOCK_TARGETS = ("Mini Metro", "Search")

    def play(self):
        self.press(Qt.Key.Key_Return)
        until(lambda: self.page("gamePage").property("activeFocus"), "A on a capsule opens the game's page, on Play")
        self.press(Qt.Key.Key_Return)

    def play_another(self):
        self.press(Qt.Key.Key_Return)

    open_game_menu = Look.open_game_menu
    game_actions = Look.game_actions
    game_action = Look.game_action

    @classmethod
    def quick_group(cls, panel, group):
        group = {"perf": "game", "system": "game"}.get(group, group)
        panel.setProperty("side", "quick")
        panel.setProperty("group", group)
        panel.setProperty("zone", "panel")

    def quick_row(self, overlay, panel, group, row):
        self.quick_group(panel, group)
        panel.setProperty("index", self.quick_rows(panel).index(row))

    @classmethod
    def quick_rows(cls, panel):
        return [r["id"] for r in read(panel, "rows")]

    @classmethod
    def quick_home(cls, panel):
        invoke(panel, "act", "home")
