import importlib
import importlib.util

from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QCoreApplication, QEvent, QMetaObject, QObject, Qt, QUrl
from PySide6.QtGui import QColor, QKeyEvent
from PySide6.QtQml import QQmlApplicationEngine, QQmlComponent, QQmlEngine
from PySide6.QtQuick import QQuickWindow  # noqa: F401  (rootObjects() down-cast, for grabWindow)
from PySide6.QtTest import QTest
from uitest import descendants, until

from universe_ui import host, themes

LOOKS = [t["id"] for t in themes.THEMES]
# Why a look's Settings leaves a section out of what the layout check opens, shared by the consoles' ABSENT.
OWN_CONTROLS = "Settings hides this section until the system offers a control, which only a Steam Deck outside Steam does"
OWN_PAGE = "a page of its own in this look, held as that page"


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


def arrived(item):
    """Whether `item` is faded and scaled in whole: a layer that fades back in is hidden at first, and takes no tap, though it has the focus."""
    while item is not None:
        if item.opacity() < 1 or item.scale() < 1:
            return False
        item = item.parentItem()
    return True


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


def items(item):
    for child in item.childItems():
        yield child
        yield from items(child)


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
    """Every frame the window draws while it runs: where the active focus sits, how many rows of `menu` are lit, the row under `page`'s cursor,
    and what `watch` returns."""

    def __init__(self, window, menu=None, page=None, watch=None):
        self.window = window
        self.menu = menu
        self.page = page
        self.watch = watch
        self.seen = []
        self.frames = []
        self.cursor = []
        window.frameSwapped.connect(self._frame)

    def _frame(self):
        self.frames.append((focus_names(self.window), len(lit_rows(self.menu)) if self.menu is not None else 0))
        if self.page is not None:
            self.cursor.append(current_row(self.page).get("key"))
        if self.watch is not None:
            self.seen.append(self.watch())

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


def folder(name):
    """The folder of QML of the look `name`."""
    return themes.folder(next(t for t in themes.THEMES if t["id"] == name))


def adapter(name):
    """The driver of the look `name`: looks/<id>.py's, or the plain console one."""
    if importlib.util.find_spec(f"{__name__}.{name}") is None:
        return Look
    return importlib.import_module(f"{__name__}.{name}").Adapter


def looks_with(want):
    """The ids of the looks whose adapter `want` holds for."""
    return [name for name in LOOKS if want(adapter(name))]


class Look:
    """A window on one look, and the steps that differ between them. This class drives a console look, whose shell pushes its
    pages on a stack; a look that differs says so in an `Adapter(Look)` of looks/<id>.py."""

    # Whether pages are pushed on a stack, the shell holding the one menu and the one question.
    stacked = True
    # The objectNames of its question, its list of choices and what B held opens, and the property a question's text is read from.
    DIALOG = "dialog"
    DIALOG_TEXT = "message"
    MENU = "popup"
    POWER_MENU = "popup"
    # On the text sheet: the key that gives the text, the one that shows a password, the one that gives up.
    SUBMIT = Qt.Key.Key_Return
    REVEAL = Qt.Key.Key_F1
    GIVE_UP = Qt.Key.Key_Escape
    # What hides the components' progress bar, what reaches a question's second answer, what opens a store game's menu.
    HIDE_JOB = Qt.Key.Key_I
    SECOND = Qt.Key.Key_Right
    INSTALL_MENU = Qt.Key.Key_F1
    # A page whose objectName is not its file's.
    NAMES = {}
    GAME_PAGE = "pages/SoftwareInfoPage.qml"
    LIBRARY = "pages/LibraryPage.qml"
    STATS = "pages/StatsPage.qml"
    # The page of every screenshot and recording, its objectName, its grid and a card's picture.
    ALBUM = ("pages/MediaGalleryPage.qml", "mediaGalleryPage", "galleryGrid", "galleryPicture")
    # NewsPage.qml's list of sessions, and the act that removes a session's recording alone.
    JOURNAL_ROWS = "entries"
    JOURNAL_REMOVAL = "remove"
    START_ON_HOME_OPENS_A_MENU = True
    # An empty home offers "Add a game" and "Add a store"; a gallery that cannot read offers to read again.
    EMPTY_HOME_ADDS = True
    MEDIA_RETRIES = True
    # The quick settings over a game: the panel's objectName, its line saying whom a setting is for, the group with Pause on
    # HOME, and the property its rows' cursor is. None: HOME raises the launcher.
    PANEL = None
    SCOPE = None
    PAUSE_GROUP = "game"
    PANEL_CURSOR = "row"
    # Where nothing is drawn beside the setup's card, at 1280x800.
    BESIDE_THE_CARD = [(0, 100, 150, 650), (1130, 100, 1280, 650)]
    # The Theme colours high contrast strengthens, and the width of its focus band.
    STRENGTHENED = ["textSecondary"]
    FOCUS_BAND = None
    # The component of ui/ that draws a game without art under its title.
    ARTLESS_TILE = None
    # A game's tile and a button of the home that both lie outside the unlock keypad.
    OFF_KEYPAD = ("Mini Metro", "Power")
    # Where the ids of the Settings sections are declared; the layout screens the look does not show, each with why.
    SECTIONS = "pages/Sections.js"
    NEXT_GAME = Qt.Key.Key_Right
    ABSENT = {}
    # The font weights its text keeps to; the layout kinds it is not held to.
    WEIGHTS = None
    SPARED = frozenset()
    # For `just crawl`: what it found and is yet to be settled, each (kind, page or the detail's start), and the pages opened
    # through a signal their opener only emits.
    KNOWN = frozenset()
    SIGNALLED = {}
    # The items that hold a page's cursor beside what has the focus, by objectName.
    CURSORS = {}

    def __new__(cls, api, name, *args, **kwargs):
        return super().__new__(adapter(name))

    def __init__(self, api, name, width=1280, height=720, activate=True, watch=None):
        self.api = api
        self.name = name
        self._root = None
        self._homed = None
        api.theme.set(name)
        api.theme.takeLanding()
        self.engine, self.window = render(api, width, height, activate, watch)

    @property
    def name(self):
        return self._name

    @name.setter
    def name(self, name):
        self._name = name
        self.__class__ = adapter(name)

    @staticmethod
    def by_design(finding):
        """Whether `just crawl` leaves out a layout finding: what the look draws on purpose."""
        return False

    # Held: PySide invalidates what findChild returned once the wrapper it searched from is freed.
    @property
    def root(self):
        if self._root is None:
            self._root = root_of(self.window)
        return self._root

    def find(self, name):
        return until(lambda: self.window.findChild(QObject, name), f"no {name}")

    def dialog(self):
        return self.find(self.DIALOG)

    def menu(self):
        return self.find(self.MENU)

    def power_menu(self):
        return self.find(self.POWER_MENU)

    def settings_menu(self, page):
        """The menu a Settings row opens."""
        return self.menu()

    def form_menu(self, page):
        """The menu a FormPage row opens."""
        return self.menu()

    def value_menu(self, page):
        """The list a Settings row's values open in."""
        return self.menu()

    def question(self, page):
        """The question a page asks."""
        return self.dialog()

    def setup_question(self):
        """The setup's Skip setup? question."""
        return self.dialog()

    def acts(self, menu):
        """The acts of an open menu's rows, in order."""
        return [i.get("act") for i in read(menu, "items")]

    def labels(self, menu):
        return [i["label"] for i in read(menu, "items")]

    def page(self, name):
        """The page `name` once it is the one shown."""
        root, name = self.root, self.NAMES.get(name, name)
        return until(lambda: (p := root.property("topPage")) is not None and p.objectName() == name and p, f"{name} is not shown")

    def push(self, source, args=None):
        invoke(self.root, "push", source, args or {})

    def open(self, source, args=None):
        self.push(source, args)
        return self.page(page_name(source))

    def shown_home(self):
        return self.find("homePage")

    def home(self):
        """The home page; the first time a look's root asks, once its cursor is on a game, unless the library has none."""
        if self._homed is not self.root:
            if self.api.allGames.rowCount():
                until(lambda: self.shown_home().property("currentGame") is not None, "the home has no game under its cursor")
            self._homed = self.root
        return self.shown_home()

    def launch(self, game_id):
        invoke(self.root, "launch", self.api.allGames.byId(game_id), None)

    # The page A on the home's game leaves under the launch, the one a call-off comes back to.
    LAUNCHED_FROM = "homePage"

    def play(self):
        """A on the home's game, through to the launch."""
        self.press(Qt.Key.Key_Return)

    def play_another(self):
        """A second launch asked from there: the next game on the home."""
        self.press(self.NEXT_GAME)
        self.press(Qt.Key.Key_Return)

    def game(self, game_id):
        """A game page's argument for `game_id`."""
        return {"gameId": game_id}

    def game_page(self, game_id):
        """The game's own page, open and taking keys."""
        return self.open(self.GAME_PAGE, {"gameId": game_id})

    def options(self):
        """The menu Start opens over what is shown."""
        self.press(Qt.Key.Key_F1)
        menu = self.menu()
        until(lambda: menu.property("open") is True, "the Options menu")
        return menu

    def open_game_menu(self):
        """The menu of the game page on show, where the look has one."""
        self.options()

    def game_actions(self, page):
        """The keys of what a game page offers, its menus included."""
        menu = self.options()
        keys = self.acts(menu)
        self.press(Qt.Key.Key_Escape)
        until(lambda: menu.property("open") is False)
        return keys

    def game_action(self, page, key):
        """Picks `key` of what a game page offers."""
        menu = self.options()
        self.press(Qt.Key.Key_Down, self.acts(menu).index(key) - menu.property("index"))
        self.press(Qt.Key.Key_Return)

    def search_on(self, page, site):
        """Opens the "Search on…" list of a game page and picks `site`."""
        self.game_action(page, "search")
        menu, key = self.menu(), f"search:{site}"
        until(lambda: key in self.acts(menu), "the Search on list")
        self.press(Qt.Key.Key_Down, self.acts(menu).index(key) - menu.property("index"))
        self.press(Qt.Key.Key_Return)

    def update_mark(self, page):
        """The update mark a game page draws, by key; None where the look draws none."""
        return None

    def settings(self, section):
        return self.open("pages/SettingsPage.qml", {"section": section})

    def find_setting(self, query):
        """The settings search on `query`, its cursor on the first hit, and the search's name."""
        search = self.api.screens.search
        page = self.open("pages/SearchPage.qml")
        self.press(Qt.Key.Key_Tab)
        until(lambda: search.ready)
        page.setProperty("query", query)
        return self._at_the_hits(page)

    def _at_the_hits(self, page):
        until(lambda: self.api.screens.search.count > 0)
        self.press(Qt.Key.Key_F1)
        until(lambda: page.property("typing") is False, "Start reaches the hits")
        return page.objectName()

    def pick_text_size(self, page, size):
        """Settings' text size put to `size` by keys."""
        sizes = list(themes.TEXT_SIZES)
        at = sizes.index(size) - sizes.index(self.api.theme.textSize)
        activate(page, content_rows(page), key="text_size")
        menu = self.value_menu(page)
        until(lambda: menu.property("open") is True, "the size choices open")
        self.press(Qt.Key.Key_Down if at > 0 else Qt.Key.Key_Up, abs(at))
        self.press(Qt.Key.Key_Return)

    def keys_to_look(self, page, ident):
        """The keys that lead from Settings' Themes section to the row of a look."""
        yield Qt.Key.Key_Right
        until(lambda: page.property("zone") == "rows", "Right from the sections reaches the rows")
        rows = page.findChild(QObject, "settingsRows")
        for _ in range(20):
            if theme_rows(page)[read(rows, "index")].get("theme") == ident:
                return
            yield Qt.Key.Key_Down
        raise AssertionError(f"no key reaches {ident}")

    def row_here(self, page):
        """The item drawing the row under the cursor of Settings, or of the menu open over it."""
        rows = page.findChild(QObject, "settingsRows")
        return next(i for i in items(rows) if i.property("entry") is not None and i.property("focused") is True)

    def to_row(self, page, **want):
        """The cursor of a form page on the row holding `want`, by keys."""
        for _ in range(12):
            if all(current_row(page).get(k) == v for k, v in want.items()):
                return
            self.press(Qt.Key.Key_Down)
        raise AssertionError(f"no key reaches {want}: {current_row(page)}")

    def library(self):
        return self.open(self.LIBRARY)

    def media(self):
        return self.open(self.ALBUM[0])

    def stats(self):
        return self.open(self.STATS)

    def controllers(self):
        return self.open("pages/ControllersPage.qml")

    def controller_rows(self, page):
        return read(page, "entries")

    def journal_cursor(self, page):
        """What holds the `index` of NewsPage.qml's cursor."""
        return page

    def journal_acts(self, page, menu):
        return self.acts(menu)

    def album_removal(self, menu):
        """The place of Remove in a recording's open options."""
        return self.acts(menu).index("remove")

    def ask_removal(self):
        """From a journal entry's page, the question its removal asks."""
        menu = self.options()
        self.press(Qt.Key.Key_Down, self.acts(menu).index("remove") - menu.property("index"))
        self.press(Qt.Key.Key_Return)

    def install(self):
        """The store's games: a page of its own on a console."""
        return self.open("pages/InstallPage.qml")

    def install_titles(self, page):
        return [r["title"] for r in self.api.screens.sources.rows]

    def adopt_menu(self, page, rows, at):
        """The open menu that offers to add or delete the installed game `rows[at]`, which the library lacks."""
        menu = self.menu()
        invoke(page, "activate", rows[at], at)
        until(lambda: menu.property("open") is True and self.acts(menu) == ["adopt", "trash"], "add it, or delete its files")
        return menu

    @classmethod
    def quick_group(cls, panel, group):
        """The quick settings' cursor on a group."""
        raise NotImplementedError

    def quick_row(self, overlay, panel, group, row):
        """The quick settings' cursor on a row of a group."""
        raise NotImplementedError

    @classmethod
    def quick_rows(cls, panel):
        """The ids of the rows of the group that holds Pause on HOME."""
        raise NotImplementedError

    @classmethod
    def quick_home(cls, panel):
        """Home picked in the quick settings."""
        raise NotImplementedError

    @classmethod
    def sections_text(cls, folder):
        """The source, in the look's `folder` of QML, that declares the ids of the Settings sections."""
        return (folder / cls.SECTIONS).read_text()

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
    core = host.QML_DIR / "core"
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


def notify(engine, text):
    call(_notices_probe(engine), "show", text, "")


def notices(engine):
    """Reads the message the look's Notices shows now."""
    probe = _notices_probe(engine)
    return lambda: call(probe, "current")


def put_pad_offer_aside(window):
    """Each new pad's set-up is asked over whatever opens next, and holds the pad until answered."""
    offer = window.findChild(QObject, "dialog")
    until(lambda: offer.property("activeFocus"), "the new pad's set-up is offered")
    while offer.property("open"):
        asked = offer.property("message")
        QTest.keyClick(window, Qt.Key.Key_Escape)
        until(lambda asked=asked: not offer.property("open") or offer.property("message") != asked, "put aside")


def held_notices(engine):
    """Reads every message the look's Notices holds, shown then waiting, and empties it."""
    probe = _notices_probe(engine)
    return (lambda: call(probe, "held")), (lambda: call(probe, "clear"))


def theme_of(engine, look):
    """Reads the look's own Theme singleton, the one its pages bind to."""
    core = folder(look) / "core"
    component = QQmlComponent(engine, engine)
    body = "function color(name) { return Theme[name].toString(); } function sp(px) { return Theme.sp(px); }"
    component.setData(f'import QtQuick\nimport "{core.as_uri()}"\nQtObject {{ {body} }}'.encode(), QUrl("file:///theme.qml"))
    probe = component.create()
    assert probe is not None, [e.toString() for e in component.errors()]
    engine.setObjectOwnership(probe, QQmlEngine.ObjectOwnership.CppOwnership)
    colour = lambda name: call(probe, "color", name)
    colour.sp = lambda px: call(probe, "sp", px)
    return colour


# The looks whose shell pushes its pages on a stack.
CONSOLES = looks_with(lambda look: look.stacked)
