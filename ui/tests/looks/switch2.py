from PySide6.QtCore import QObject, Qt
from uitest import until

from . import OWN_CONTROLS, Look, activate, content_rows, invoke, read


class Adapter(Look):
    """The Switch 2 look: its choices are a picker of labels, and a game's options are a page."""

    MENU = POWER_MENU = "picker"
    GAME_PAGE = "pages/SoftwareOptionsPage.qml"
    LIBRARY = "pages/AllSoftwarePage.qml"
    STATS = "pages/UserPage.qml"
    ALBUM = ("pages/AlbumPage.qml", "albumPage", "albumGrid", "albumPicture")
    JOURNAL_ROWS = "articles"
    JOURNAL_REMOVAL = "remove-recording"
    INSTALL_MENU = Qt.Key.Key_Return
    START_ON_HOME_OPENS_A_MENU = False
    EMPTY_HOME_ADDS = False
    MEDIA_RETRIES = False
    BESIDE_THE_CARD = [(0, 0, 185, 720), (1095, 0, 1280, 720)]
    STRENGTHENED = ["textSecondary", "textMuted", "textDisabled", "hairline"]
    FOCUS_BAND = "ringLine"
    ARTLESS_TILE = "Tile"
    ABSENT = {"settings:performance": OWN_CONTROLS}
    SPARED = {"touching"}
    # An add-on's line stops at its row's width, as the eShop cuts a listing: its page has it whole.
    KNOWN = frozenset({("truncated", "kestrel · Installs the games of the game jams you follow.")})

    def acts(self, menu):
        return read(menu, "acts")

    def labels(self, menu):
        return [c.partition(" · ")[0] for c in read(menu, "choices")]

    def open_game_menu(self):
        pass

    def game_actions(self, page):
        return [e["key"] for e in read(page, "entries")]

    def game_action(self, page, key):
        activate(page, read(page, "entries"), key=key)

    def update_mark(self, page):
        return read(page, "updateMark")

    def find_setting(self, query):
        search = self.api.screens.search
        self.open("pages/SettingsPage.qml")
        page = self.open("pages/SettingsSearchPage.qml")
        until(lambda: search.ready)
        search.query = query
        return self._at_the_hits(page)

    def pick_text_size(self, page, size):
        activate(page, content_rows(page), size=size)

    def journal_cursor(self, page):
        return page.findChild(QObject, "newsGrid")

    def journal_acts(self, page, menu):
        return [a["act"] for a in read(page, "actions")]

    def album_removal(self, menu):
        return len(read(menu, "choices")) - 1

    def ask_removal(self):
        self.press(Qt.Key.Key_F1)

    def install_titles(self, page):
        return [c["game"]["title"] for c in read(page, "cells") or [] if not c.get("heading")]

    def adopt_menu(self, page, rows, at):
        menu = self.menu()
        invoke(page, "activate", rows[at], at)
        until(lambda: menu.property("open") is True and len(read(menu, "choices")) == 2, "add it, or delete its files")
        return menu

    @classmethod
    def sections_text(cls, folder):
        text = (folder / "pages" / "SettingsPage.qml").read_text()
        return text[text.index("readonly property var sections") : text.index("readonly property string sectionId")]
