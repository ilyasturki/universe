from pathlib import Path

from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QCoreApplication, QEvent, QMetaObject, QObject, Qt, QUrl
from PySide6.QtGui import QColor, QKeyEvent
from PySide6.QtQml import QQmlApplicationEngine, QQmlComponent, QQmlEngine
from PySide6.QtQuick import QQuickWindow  # noqa: F401  (rootObjects() down-cast, for grabWindow)
from PySide6.QtTest import QTest
from uitest import descendant, descendants, until

from universe_ui import host

LOOKS = ["reprise", "switch2", "ps5"]
# What each look calls its question and its list of choices.
DIALOG = {"reprise": "confirm", "switch2": "dialog", "ps5": "dialog"}
MENU = {"reprise": "gameMenu", "switch2": "picker", "ps5": "popup"}
# On the text sheet: the key that gives the text (Enter under Reprise's keyboard mode, where F types an f; + and Options on the
# consoles'), and the one that shows a password.
SUBMIT = {"reprise": Qt.Key.Key_Return, "switch2": Qt.Key.Key_F1, "ps5": Qt.Key.Key_F1}
REVEAL = {"reprise": Qt.Key.Key_F1, "switch2": Qt.Key.Key_E, "ps5": Qt.Key.Key_E}
TABS = {"homePage", "mediaPage", "statsPage", "settingsPage", "libraryPage"}


def lit_fraction(image, ground):
    small = image.scaled(96, 54)
    r, g, b = QColor(ground).getRgb()[:3]
    lit = 0
    for y in range(small.height()):
        for x in range(small.width()):
            c = small.pixelColor(x, y)
            if abs(c.red() - r) + abs(c.green() - g) + abs(c.blue() - b) > 60:
                lit += 1
    return lit / (small.width() * small.height())


def settle(window):
    """Until the window draws the scene as it stands; an animation may still be running."""
    drawn = []

    def swapped():
        drawn.append(True)

    window.frameSwapped.connect(swapped)
    window.update()
    until(lambda: drawn, "the window drew no frame")
    window.frameSwapped.disconnect(swapped)


def render(api, width=1280, height=720, activate=False, watch=None):
    """`watch(window)` runs before the first frame is drawn."""
    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("api", api)
    engine.load(QUrl.fromLocalFile(str(host.QML_DIR / "main.qml")))
    assert engine.rootObjects(), "main.qml failed to load"
    window = engine.rootObjects()[0]
    if watch is not None:
        watch(window)
    api.attachWindow(window)
    window.setWidth(width)
    window.setHeight(height)
    if activate:
        window.requestActivate()
    settle(window)
    return engine, window


def root_of(window):
    return until(lambda: window.findChild(QObject, "look").property("item"), "no look loaded")


def read(obj, name):
    value = obj.property(name)
    return value.toVariant() if hasattr(value, "toVariant") else value


def invoke(obj, method, *args):
    return QMetaObject.invokeMethod(obj, method, *(Q_ARG("QVariant", a) for a in args))


def call(obj, method, *args):
    value = QMetaObject.invokeMethod(obj, method, Qt.DirectConnection, Q_RETURN_ARG("QVariant"), *(Q_ARG("QVariant", a) for a in args))
    return value.toVariant() if hasattr(value, "toVariant") else value


def content_rows(page):
    """A Settings page's rows for its open section: Reprise's `content` holds them with its groups, the others' is the list."""
    content = read(page, "content")
    return content["rows"] if isinstance(content, dict) else content


def activate(page, rows, **want):
    """A on the first of `rows` whose keys hold `want`, through the page's own `activate(index, row)`."""
    i = next(i for i, r in enumerate(rows) if all(r.get(k) == v for k, v in want.items()))
    invoke(page, "activate", i, {**rows[i], "form": i})


def current_row(page):
    """The row under a form page's cursor: Reprise's pages call it `row`, the others' `currentRow`."""
    return read(page, "row") or read(page, "currentRow") or {}


def theme_rows(page):
    """The Themes section's rows as the look builds them: Reprise's `content` carries its cards beside them."""
    content = read(page, "content") or []
    return content.get("rows", []) if isinstance(content, dict) else content


def lit_rows(menu):
    """The rows of a menu drawn lit right now, mid-fade included: the cursor's alone once a list is swapped in."""
    rows = descendants(menu, "menuRow")
    # A ListView builds its current row first, so its children come in no model order: each row's own index says which it is.
    return sorted(QQmlEngine.contextForObject(row).contextProperty("index") for row in rows if QColor(row.property("color")).alpha() > 0)


def loaded(page):
    """`page` once its Loader has made it its item: an asynchronous Loader parents a page, and the page may take the focus,
    while it still incubates, before the Connections on the Loader's item reach it."""
    parent = page.parentItem() if page is not None else None
    if parent is not None and parent.inherits("QQuickLoader") and parent.property("item") != page:
        return None
    return page


def focus_names(window):
    """The objectNames around the item with the active focus, outermost first."""
    names, item = [], window.activeFocusItem()
    while item is not None:
        if item.objectName():
            names.append(item.objectName())
        item = item.parentItem()
    return names[::-1]


class FocusTrace:
    """Every frame the window draws while it runs: where the active focus sits, how many rows of `menu` are lit, and the row under `page`'s cursor."""

    def __init__(self, window, menu=None, page=None):
        self.window = window
        self.menu = menu
        self.page = page
        self.frames = []
        self.cursor = []
        window.frameSwapped.connect(self._frame)

    def _frame(self):
        self.frames.append((focus_names(self.window), len(lit_rows(self.menu)) if self.menu is not None else 0))
        if self.page is not None:
            self.cursor.append(current_row(self.page).get("key"))

    def stop(self):
        self.window.frameSwapped.disconnect(self._frame)
        assert self.frames, "no frame drawn while traced"
        return self

    def foreign(self, *names):
        """The frames whose focus sits in none of `names`: a transition that showed it elsewhere on the way."""
        return [focus for focus, _ in self.frames if not any(n in focus for n in names)]

    def most_lit(self):
        return max(lit for _, lit in self.frames)


def page_name(source):
    stem = source.rpartition("/")[2].removesuffix(".qml")
    return stem[0].lower() + stem[1:]


class Look:
    """A window on one look, and the steps that differ between them: Reprise opens its pages over its tabs, the others push them on a stack."""

    def __init__(self, api, name, width=1280, height=720, activate=True, watch=None):
        self.api = api
        self.name = name
        self._root = None
        self._homed = None
        api.theme.set(name)
        api.theme.takeLanding()
        self.engine, self.window = render(api, width, height, activate, watch)

    # Held: PySide invalidates what findChild returned once the wrapper it searched from is freed.
    @property
    def root(self):
        if self._root is None:
            self._root = root_of(self.window)
        return self._root

    @property
    def stacked(self):
        return self.name != "reprise"

    def find(self, name):
        return until(lambda: self.window.findChild(QObject, name), f"no {name}")

    def dialog(self):
        return self.find(DIALOG[self.name])

    def menu(self):
        return self.find(MENU[self.name])

    def page(self, name):
        """The page `name` once it is the one shown."""
        root = self.root
        # A Repeater's pages (Reprise's tabs, the others' stack) are no QObject's children: findChild reaches only Reprise's sub-pages.
        if not self.stacked and name not in TABS:
            return until(lambda: loaded(root.findChild(QObject, name)), f"{name} is not shown")
        slot = "topPage" if self.stacked else "activePage"
        return until(lambda: (p := root.property(slot)) is not None and p.objectName() == name and p, f"{name} is not shown")

    def open(self, source, args=None):
        invoke(self.root, "push" if self.stacked else "openSub", source, args or {})
        return self.page(page_name(source))

    def home(self):
        """The home page; the first time a look's root asks, once its cursor is on a game, unless the library has none."""

        def home():
            return self.page("homePage") if not self.stacked else self.find("homePage")

        if self._homed is not self.root:
            if self.api.allGames.rowCount():
                until(lambda: home().property("currentGame") is not None, "the home has no game under its cursor")
            self._homed = self.root
        return home()

    def launch(self, game_id):
        game = self.api.allGames.byId(game_id)
        if self.name == "switch2":
            invoke(self.root, "launch", game, None)
        else:
            invoke(self.root, "launch" if self.stacked else "launchGame", game)

    def game(self, game_id):
        """A game page's argument for `game_id`: Reprise takes the game, the others its id."""
        return {"gameId": game_id} if self.stacked else {"game": self.api.allGames.byId(game_id)}

    def game_page(self, game_id):
        """The game's own page, open and taking keys: Reprise's detail page, Switch 2's options, the PS5's Information."""
        if self.stacked:
            return self.open("pages/SoftwareOptionsPage.qml" if self.name == "switch2" else "pages/SoftwareInfoPage.qml", {"gameId": game_id})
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

    def _options(self):
        self.press(Qt.Key.Key_F1)
        menu = self.menu()
        until(lambda: menu.property("open") is True, "the Options menu")
        return menu

    def _game_menu(self):
        """Reprise's game menu over its game page, opened by Start."""
        self.press(Qt.Key.Key_F1)
        menu = self.menu()
        until(lambda: menu.property("open") is True, "the game menu")
        return menu

    def _manage(self, menu):
        top = [i["action"] for i in read(menu, "items")]
        self.press(Qt.Key.Key_Down, top.index("manage") - menu.property("index"))
        self.press(Qt.Key.Key_Right)
        until(lambda: len(read(menu, "stack")) == 1, "the Manage list")
        return top, [i["action"] for i in read(menu, "items")]

    def game_actions(self, page):
        """The keys of what a game page offers: Reprise's buttons and its game menu with Manage, Switch 2's options, the PS5 Information's Options menu."""
        if self.name == "reprise":
            menu = self._game_menu()
            top, manage = self._manage(menu)
            self.press(Qt.Key.Key_Escape, 2)
            until(lambda: menu.property("open") is False)
            return read(page, "pills") + top + manage
        if self.name == "switch2":
            return [e["key"] for e in read(page, "entries")]
        menu = self._options()
        keys = [i["act"] for i in read(menu, "items")]
        self.press(Qt.Key.Key_Escape)
        until(lambda: menu.property("open") is False)
        return keys

    def game_action(self, page, key):
        """Picks `key` of what a game page offers."""
        if self.name == "reprise" and key in read(page, "pills"):
            self.press(Qt.Key.Key_Right, read(page, "pills").index(key) - page.property("actionIndex"))
            self.press(Qt.Key.Key_Return)
        elif self.name == "reprise":
            menu = self._game_menu()
            items = [i["action"] for i in read(menu, "items")]
            if key not in items:
                _, items = self._manage(menu)
            self.press(Qt.Key.Key_Down, items.index(key) - menu.property("index"))
            self.press(Qt.Key.Key_Return)
        elif self.name == "switch2":
            activate(page, read(page, "entries"), key=key)
        else:
            menu = self._options()
            self.press(Qt.Key.Key_Down, [i["act"] for i in read(menu, "items")].index(key) - menu.property("index"))
            self.press(Qt.Key.Key_Return)

    def search_on(self, page, site):
        """Opens the "Search on…" list of a game page and picks `site`."""
        self.game_action(page, "search")
        menu, key = self.menu(), f"search:{site}"
        field = {"reprise": "action", "switch2": None, "ps5": "act"}[self.name]
        keys = lambda: read(menu, "acts") if field is None else [i[field] for i in read(menu, "items")]
        until(lambda: key in keys(), "the Search on list")
        self.press(Qt.Key.Key_Down, keys().index(key) - menu.property("index"))
        self.press(Qt.Key.Key_Return)

    def update_mark(self, page):
        """The update mark a game page draws, by key: Reprise's beside the play time, Switch 2's in its header; None on the PS5's
        Information, which keeps its full fact sheet."""
        if self.name == "reprise":
            return read(page, "updateMark") if descendant(page, "updateMark").isVisible() else ""
        return read(page, "updateMark") if self.name == "switch2" else None

    def settings(self, section):
        if self.stacked:
            return self.open("pages/SettingsPage.qml", {"section": section})
        root = self.root
        root.goToTab(root.property("settingsTab"))
        page = self.page("settingsPage")
        invoke(page, "land", section)
        return page

    def find_setting(self, query):
        """The settings search on `query`, its cursor on the first hit, and the search's name: Reprise's and the PS5's with
        Settings never opened, Switch 2's from inside Settings, where it lives."""
        search = self.api.screens.search
        if self.name == "reprise":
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
        if self.name == "switch2":
            self.open("pages/SettingsPage.qml")
            page = self.open("pages/SettingsSearchPage.qml")
            until(lambda: search.ready)
            search.query = query
        else:
            page = self.open("pages/SearchPage.qml")
            self.press(Qt.Key.Key_E)
            until(lambda: search.ready)
            page.setProperty("query", query)
        until(lambda: search.count > 0)
        self.press(Qt.Key.Key_F1)
        until(lambda: page.property("typing") is False, "Start reaches the hits")
        return page.objectName()

    def switch(self, name):
        """A live switch: the new look lands on its Themes section."""
        self.api.theme.set(name)
        self._root = None
        self.name = name
        settle(self.window)

    def press(self, key, times=1):
        for _ in range(times):
            QTest.keyClick(self.window, key)

    def send(self, key, times=1):
        """Presses `key` as `press` does, without the run of the event loop QTest's clicks make after each event: a page that
        loads meanwhile is still loading after the last one."""
        for _ in range(times):
            for kind in (QEvent.Type.KeyPress, QEvent.Type.KeyRelease):
                QCoreApplication.sendEvent(self.window, QKeyEvent(kind, key, Qt.KeyboardModifier.NoModifier))

    def close(self):
        """Closes the window and drops the engine now: a failed test's frame would keep it for a later collection to tear down mid-test."""
        settle(self.window)
        self.window.close()
        self._root = None
        self.engine = None


def _notices_probe(engine):
    core = Path(__file__).resolve().parents[1] / "universe_ui" / "qml" / "core"
    component = QQmlComponent(engine, engine)
    body = (
        "function current() { return Notices.current; }\n"
        "function held() { return (Notices.current ? [Notices.current] : []).concat(Notices.waiting); }\n"
        "function clear() { Notices.waiting = []; Notices.current = null; }\n"
        "function show(text, key) { Notices.show(text, key); }"
    )
    component.setData(f'import QtQuick\nimport "{core.as_uri()}"\nQtObject {{ {body} }}'.encode(), QUrl("file:///probe.qml"))
    probe = component.create()
    assert probe is not None, [e.toString() for e in component.errors()]
    engine.setObjectOwnership(probe, QQmlEngine.ObjectOwnership.CppOwnership)
    return probe


def notices(engine):
    """Reads the message the look's Notices shows now."""
    probe = _notices_probe(engine)
    return lambda: call(probe, "current")


def held_notices(engine):
    """Reads every message the look's Notices holds, shown then waiting, and empties it."""
    probe = _notices_probe(engine)
    return (lambda: call(probe, "held")), (lambda: call(probe, "clear"))


def theme_of(engine, look):
    """Reads the look's own Theme singleton, the one its pages bind to."""
    qml = Path(__file__).resolve().parents[1] / "universe_ui" / "qml"
    core = (qml if look == "reprise" else qml / look) / "core"
    component = QQmlComponent(engine, engine)
    body = "function color(name) { return Theme[name].toString(); } function sp(px) { return Theme.sp(px); }"
    component.setData(f'import QtQuick\nimport "{core.as_uri()}"\nQtObject {{ {body} }}'.encode(), QUrl("file:///theme.qml"))
    probe = component.create()
    assert probe is not None, [e.toString() for e in component.errors()]
    engine.setObjectOwnership(probe, QQmlEngine.ObjectOwnership.CppOwnership)
    colour = lambda name: call(probe, "color", name)
    colour.sp = lambda px: call(probe, "sp", px)
    return colour
