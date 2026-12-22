from PySide6.QtCore import QObject, Qt
from PySide6.QtQml import QQmlEngine
from PySide6.QtTest import QTest
from uitest import descendant, descendants, until

from . import Look, activate, content_rows, invoke, loaded, read

TABS = {"homePage", "mediaPage", "statsPage", "settingsPage", "libraryPage"}


class Adapter(Look):
    """The Universe look: pages open over its tabs, and each page carries its own menus and questions."""

    stacked = False
    DIALOG = "confirm"
    DIALOG_TEXT = "title"
    MENU = "gameMenu"
    POWER_MENU = "confirm"
    # Enter under its keyboard mode, where F types an f.
    SUBMIT = Qt.Key.Key_Return
    REVEAL = Qt.Key.Key_F1
    GIVE_UP = Qt.Key.Key_Escape
    HIDE_JOB = Qt.Key.Key_F
    SECOND = Qt.Key.Key_Down
    PANEL = "dock"
    SCOPE = "dockScope"
    PAUSE_GROUP = "perf"
    PANEL_CURSOR = "sub"
    BESIDE_THE_CARD = [(0, 100, 225, 720), (1055, 100, 1280, 720)]
    STRENGTHENED = ["textSecondary", "textMuted"]
    SECTIONS = "ui/Sections.js"
    ABSENT = {"settings:system": "Settings hides this section until the system offers a control, which only a Steam Deck outside Steam does"}
    SPARED = {"touching"}
    # The First-run setup row's page: its file only emits, the shell names the page.
    SIGNALLED = {"settingsPage": {"onboardingPage"}}

    def page(self, name):
        root = self.root
        if name not in TABS:
            return until(lambda: loaded(root.findChild(QObject, name)), f"{name} is not shown")
        return until(lambda: (p := root.property("activePage")) is not None and p.objectName() == name and p, f"{name} is not shown")

    def push(self, source, args=None):
        invoke(self.root, "openSub", source, args or {})

    def shown_home(self):
        return self.page("homePage")

    def launch(self, game_id):
        invoke(self.root, "launchGame", self.api.allGames.byId(game_id))

    def game(self, game_id):
        return {"game": self.api.allGames.byId(game_id)}

    def game_page(self, game_id):
        root = self.root
        invoke(root, "openDetail", self.api.allGames.byId(game_id))
        return until(
            lambda: (
                (p := root.findChild(QObject, "detailPage")) is not None
                and (g := p.property("game")) is not None
                and g.property("id") == game_id
                and p.property("activeFocus")
                and p
            ),
            f"{game_id}'s page",
        )

    def acts(self, menu):
        return [i.get("action") for i in read(menu, "items")]

    def _manage(self, menu):
        top = self.acts(menu)
        self.press(Qt.Key.Key_Down, top.index("manage") - menu.property("index"))
        self.press(Qt.Key.Key_Right)
        until(lambda: len(read(menu, "stack")) == 1, "the Manage list")
        return top, self.acts(menu)

    def game_actions(self, page):
        menu = self.options()
        top, manage = self._manage(menu)
        self.press(Qt.Key.Key_Escape, 2)
        until(lambda: menu.property("open") is False)
        return read(page, "pills") + top + manage

    def game_action(self, page, key):
        if key in read(page, "pills"):
            self.press(Qt.Key.Key_Right, read(page, "pills").index(key) - page.property("actionIndex"))
            self.press(Qt.Key.Key_Return)
            return
        menu = self.options()
        items = self.acts(menu)
        if key not in items:
            _, items = self._manage(menu)
        self.press(Qt.Key.Key_Down, items.index(key) - menu.property("index"))
        self.press(Qt.Key.Key_Return)

    def update_mark(self, page):
        return read(page, "updateMark") if descendant(page, "updateMark").isVisible() else ""

    def settings(self, section):
        root = self.root
        root.goToTab(root.property("settingsTab"))
        page = self.page("settingsPage")
        invoke(page, "land", section)
        return page

    def find_setting(self, query):
        self.root.openSearch()
        overlay = self.find("searchOverlay")
        for ch in query:
            QTest.keyClick(self.window, ch)
        until(lambda: overlay.property("hasSettings") is True)
        for _ in range(8):
            if overlay.property("zone") == "settings":
                break
            self.press(Qt.Key.Key_Up)
        until(lambda: overlay.property("zone") == "settings", "Up from the keys reaches the hits")
        return "searchOverlay"

    def keys_to_look(self, page, ident):
        activate(page, content_rows(page), key="theme")
        menu = self.settings_menu(page)
        until(lambda: menu.property("open") is True, "the looks open")
        for _ in range(20):
            if self.acts(menu)[menu.property("index")] == ident:
                return
            yield Qt.Key.Key_Down
        raise AssertionError(f"no key reaches {ident}")

    def row_here(self, page):
        menu = self.settings_menu(page)
        return next(r for r in descendants(menu, "menuRow") if QQmlEngine.contextForObject(r).contextProperty("index") == menu.property("index"))

    def settings_menu(self, page):
        return page.findChild(QObject, "settingsMenu")

    def form_menu(self, page):
        return page.findChild(QObject, "menu")

    def value_menu(self, page):
        return page.findChild(QObject, "valueEditor")

    def question(self, page):
        return page.findChild(QObject, "dialog")

    def setup_question(self):
        return self.page("onboardingPage").findChild(QObject, "setupConfirm")

    def library(self):
        self.root.goToTab(self.root.property("libraryTab"))
        return self.page("libraryPage")

    def media(self):
        self.root.goToTab(self.root.property("mediaTab"))
        return self.page("mediaPage")

    def stats(self):
        self.home()
        self.press(Qt.Key.Key_E, self.root.property("statsTab"))
        return self.page("statsPage")

    def controllers(self):
        return self.settings("controller")

    def controller_rows(self, page):
        return content_rows(page)

    def install(self):
        return self.settings("install")

    def install_titles(self, page):
        content = read(page, "content")
        return [r["label"] for r in content["rows"] if r.get("key") == "game"] if content else []

    def adopt_menu(self, page, rows, at):
        menu = self.settings_menu(page)
        until(lambda: any(r.get("key") == "game" and r["row"] == at for r in content_rows(page)))
        until(lambda: any("/media/banner.png" in a.property("source").toString() for a in descendants(page, "rowArt")), "a library game's row draws its banner")
        activate(page, content_rows(page), key="game", row=at)
        until(lambda: menu.property("open") is True and self.acts(menu) == ["adopt", "trash"], "add it, or delete its files")
        return menu

    @classmethod
    def quick_group(cls, panel, group):
        panel.setProperty("index", [b["id"] for b in read(panel, "buttons")].index(group))

    def quick_row(self, overlay, panel, group, row):
        self.quick_group(panel, group)
        QTest.keyClick(overlay, Qt.Key.Key_Return)
        until(lambda: panel.property("opened") is True)
        panel.setProperty("sub", [c["id"] for c in read(panel, "current")["children"]].index(row))

    @classmethod
    def quick_rows(cls, panel):
        return next([c["id"] for c in b.get("children") or []] for b in read(panel, "buttons") if b["id"] == cls.PAUSE_GROUP)

    @classmethod
    def quick_home(cls, panel):
        invoke(panel, "act", {"id": "home"})
