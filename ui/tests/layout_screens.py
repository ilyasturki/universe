"""The screens of each look, found in its own sources: its page files, its Settings sections, the game page and the overlays.

A page, or a Settings section, a look gains later is held to the layout check without a line here: pages are the `*Page.qml` files of the
look's pages directory, and the arguments each takes are the `args.<name>` its file, and the kit page it builds on, read.
"""

import json
import os
import re
import threading
from dataclasses import dataclass
from pathlib import Path

from looks import adapter, folder, invoke, loaded, notify, page_name, read, settle
from PySide6.QtCore import QObject, Qt
from PySide6.QtGui import QImage
from PySide6.QtQml import QQmlEngine, QQmlExpression
from uitest import descendant, pump, until

from universe_ui import host, themes
from universe_ui.fake_core import FIXTURE

GAME = "the-technomancer"
# Pages that open only as a part of something else; the setup's steps are the screens `setup:<step>`.
NOT_OPENED = {"HomePage", "OnboardingPage"}
ONBOARDING = "screens/onboarding.py"
# The arguments a page shows its own content without.
OPTIONAL_ARGS = {
    "addon",
    "addons",
    "anchor",
    "fresh",
    "key",
    "pads",
    "path",
    "period",
    "returnGame",
    "search",
    "section",
    "settingModule",
    "shot",
    "start",
    "tab",
    "test",
    "updates",
    "walk",
}
DISK = {"kind": "sd", "label": "SD", "dir": "/run/media/player/SD", "free": 400 << 30, "total": 512 << 30}


@dataclass(frozen=True)
class Variant:
    """A way a look can be set before a screen is opened: a colour mode, a text size. `apply(look)` switches it on."""

    id: str
    apply: object = None


def _colour_mode(mode):
    return Variant(mode, lambda look: setattr(look.api.theme, "colorMode", mode))


def _largest_and_high_contrast(look):
    look.api.theme.textSize = "larger"
    look.api.theme.highContrast = True


# The largest text with the high-contrast palette at once: the palette moves no geometry, so one run holds both.
ACCESSIBLE = Variant("larger-contrast", _largest_and_high_contrast)
TEXT_SIZES = [Variant(""), ACCESSIBLE]


def schemes(name):
    return next(t["schemes"] for t in themes.THEMES if t["id"] == name)


def variants(name):
    """Every way the look can be set: each scheme of its registry row, at each text size."""
    out = []
    for colour in map(_colour_mode, schemes(name)) if len(schemes(name)) > 1 else [Variant("")]:
        for text in TEXT_SIZES:
            apply = [v.apply for v in (colour, text) if v.apply]
            out.append(Variant("+".join(v.id for v in (colour, text) if v.id), lambda look, apply=apply: [a(look) for a in apply]))
    return out


@dataclass(frozen=True)
class Screen:
    id: str
    layers: tuple = ()

    def __str__(self):
        return self.id


def _session():
    with open(FIXTURE) as f:
        return json.load(f)["sessions"][GAME][0]["session"]


def pages(name):
    return sorted(p.stem for p in (folder(name) / "pages").glob("*Page.qml") if p.stem not in NOT_OPENED)


def sections(name):
    """The ids of the Settings sections the look declares, the search first."""
    return list(dict.fromkeys(re.findall(r'\bid: "([a-z][a-z-]*)"', adapter(name).sections_text(folder(name)))))


def tabs(name):
    """The pages the look opens over its tabs rather than pushes: Reprise's."""
    if adapter(name).stacked:
        return []
    head = (folder(name) / "theme.qml").read_text()
    head = head[: head.index("readonly property int libraryTab")]
    return re.findall(r'source: "pages/(\w+)\.qml"', head)


def args_for(look, stem):
    """The arguments `stem`'s file reads, each with a value the fake library has one for."""
    api, session = look.api, _session()
    values = {
        "gameId": GAME,
        "game": api.allGames.byId(GAME),
        "session": session,
        "runner": "dolphin",
        "source": "gog",
        "module": "capture",
        "slot": "background",
        "add": True,
        "setup": True,
        "group": "favourites",
        "name": "Favourites",
        "label": "Session",
        "site": {"id": "igdb", "label": "IGDB", "url": "https://www.igdb.com/search?q=The+Technomancer"},
    }
    source = (folder(look.name) / "pages" / f"{stem}.qml").read_text()
    for base in re.findall(r"^Kit\.(\w+) \{", source, re.MULTILINE):
        source += (host.QML_DIR / "kit" / f"{base}.qml").read_text()
    wanted = set(re.findall(r"\bargs\.(\w+)", source))
    given = {k: v for k, v in values.items() if k in wanted}
    missing = sorted(wanted - given.keys() - OPTIONAL_ARGS)
    assert not missing, f"{look.name} {stem} reads {missing}: the check has no value for them, and would hold a half-filled screen"
    return given


def push(look, source, args):
    """Pushes a page and waits for what it shows, whatever its objectName: the stack's top changes."""
    slot = "topPage" if look.stacked else "activePage"
    before = look.root.property(slot)
    look.push(source, args)
    return until(lambda: (p := look.root.property(slot)) is not None and p != before and loaded(p) and p, f"{source} never showed")


AT_REST = """(function (page) {
    function loading(item) {
        if (item.sourceComponent !== undefined && item.status === 2)
            return true;
        return Array.from(item.children).some(loading);
    }
    for (var item = page; item; item = item.parent) {
        if (item.opacity !== 1 || item.scale !== 1)
            return false;
        if (Array.from(item.transform).some(t => t.x || t.y))
            return false;
        if (item.sourceComponent !== undefined && item.status === 2)
            return false;
    }
    return !loading(page);
})(this)"""


def core_busy():
    """A call to the core is still running on a worker thread: its reply may open or change a page."""
    return any(t.name in ("core-call", "runAsync") and t.is_alive() for t in threading.enumerate())


def arrived(look, page):
    """The page on show once its opening has ended: it and what holds it fully opaque, unscaled and in place, its loaders ready, the core's
    calls answered and a frame drawn since. A page that opens another over itself on its rows' reply (a gallery landing on a recording) is
    followed to the one on top."""

    def shown():
        return look.root.property("topPage") if look.stacked else page

    def at_rest(item):
        context = QQmlEngine.contextForObject(item)
        return item is not None and not core_busy() and QQmlExpression(context, item, AT_REST).evaluate()[0] is True

    def drawn():
        item = shown()
        if not at_rest(item):
            return False
        settle(look.window)
        return shown() is item and at_rest(item)

    until(drawn, f"{page.objectName()} never came to rest")
    return shown()


def open_page(look, stem):
    return arrived(look, _open_page(look, stem))


def _open_page(look, stem):
    if not look.stacked:
        if stem in tabs(look.name):
            look.root.goToTab(tabs(look.name).index(stem))
            return look.page(page_name(stem))
        if stem == "DetailPage":
            return look.game_page(GAME)
        args = args_for(look, stem)
        # The look opens a page only for the arguments it expects.
        args.setdefault("game", look.api.allGames.byId(GAME))
        return look.open(f"pages/{stem}.qml", args)
    args = args_for(look, stem)
    if stem == "ArtworkSlotPage":
        look.api.screens.artwork.load(GAME)
    return push(look, f"pages/{stem}.qml", args)


def _search(look):
    look.find_setting("co")


def _game_menu(look):
    look.game_page(GAME)
    look.open_game_menu()


def _dialog(look):
    spec = {"message": "Remove the game from the library?", "detail": "Its files stay where they are.", "buttons": ["Cancel", "Remove"], "danger": 1}
    if not look.stacked:
        invoke(look.root, "confirmPower", "reboot", None)
    else:
        invoke(look.root, "dialogAsk", spec, None)
    return look.dialog()


def _picker(look):
    if not look.stacked:
        invoke(look.root, "askPower")
        return look.find("confirm")
    spec = {"title": "Language", "choices": ["English", "Français", "Deutsch", "日本語"], "index": 0}
    invoke(look.root, "pick", spec, None)
    return look.menu()


def _sheet(look):
    if not look.stacked:
        invoke(look.root, "openChangelog", True)
        return look.find("whatsNew")
    # The other looks cut a long text's first lines by a clip, which the check reads as text cut.
    value = "Name the place first, then the way there. " * 40 if look.name in ("steam", "switch2", "wiiu") else "Universe"
    invoke(look.root, "prompt", {"title": "Name", "value": value, "max": 4000}, None)
    return look.find("textSheet")


def _pair(look):
    spec = {"title": "Environment Variables", "labels": ["Variable", "Value"], "first": "DXVK_HUD", "second": "fps,gputime"}
    invoke(look.root, "promptPair", spec, None)
    return look.find("textSheet")


def _notice(look):
    """A notice over a page of rows scrolled under it."""
    page = push(look, "pages/AddGamePage.qml", {})
    look.press(Qt.Key.Key_Down, 5)
    arrived(look, page)
    notify(look.engine, "This session has no recording and no screenshot to write from")
    until(lambda: (n := descendant(look.window.contentItem(), "notice")) is not None and n.isVisible(), "the notice never showed")
    pump(400)
    return page


def _groups(look):
    """The library's groups, the cursor under the captions of a first row."""
    look.api.universe.set(GAME, "tags", "mars, rpg, solo, long, action")
    until(lambda: len(look.api.allGames.byId(GAME).property("tags")) == 5, "the tags never came")
    page = push(look, "pages/AllSoftwarePage.qml", {})
    look.press(Qt.Key.Key_E)
    look.press(Qt.Key.Key_Down)
    return arrived(look, page)


def _store(look):
    page = push(look, "pages/InstallPage.qml", {})
    until(lambda: read(look.api.screens.sources, "rows"), "no store offers a game")
    return arrived(look, page)


def _install_manage(look):
    """The store's other tab, the games on this PC running under the hint bar."""
    page = _store(look)
    look.press(Qt.Key.Key_E)
    until(lambda: page.property("tab") == 1, "the Manage tab never opened")
    return arrived(look, page)


def _install_card(look):
    page = _store(look)
    invoke(page, "openCard", read(look.api.screens.sources, "rows")[0])
    until(lambda: page.property("cardOpen"), "the game never opened")
    return arrived(look, page)


def _install_menu(look):
    """What a store's game offers: under Start on its card, or under Accept where a game has no card."""
    if "install:card" in {s.id for s in catalog(look.name)}:
        _install_card(look)
        return look.options()
    _store(look)
    look.press(Qt.Key.Key_Return)
    menu = look.menu()
    until(lambda: menu.property("open"), "the game's menu never opened")
    return menu


def _folder(look):
    invoke(look.root, "browse", {"title": "Choose a folder", "path": "/"}, None)
    return look.find("folder")


def _power(look):
    invoke(look.root, "askPower")
    return look.power_menu()


def _lock(look):
    """The session's lock screen, as a PIN set for the session puts it up."""
    lock = look.api.lock
    lock._session = lock._pin = True
    lock.lock()
    return look.find("lockScreen")


def _pin_prompt(look):
    look.api.lock.ask("Change PIN", "change")
    return look.find("lockScreen")


OVERLAYS = {
    "dialog": _dialog,
    "choices": _picker,
    "sheet": _sheet,
    "power": _power,
    "lock": _lock,
    "pin": _pin_prompt,
}


def _addons(look, what):
    """The add-ons browsed, or one's own page, on the longest words an index may hand over."""
    index = look.api.universe.core._index
    theme = next(e for e in index if e["id"] == "midnight")
    theme["homepage"] = "https://github.com/someone-with-a-long-name/universe-theme-midnight-shelf-of-covers"
    theme["description"] = "A dark shelf of covers, one row per platform, with its own sounds and a clock in the corner. " * 3
    long = {**theme, "id": "long", "kind": "module", "name": "Extraordinarily Long Add-on Name That Goes On And On", "screenshot": ""}
    index.append(long)
    if what == "nolink":
        theme["homepage"] = ""
    elif what == "nopicture":
        theme["screenshot"] = ""
    elif what == "tall":
        tall = QImage(300, 2400, QImage.Format.Format_RGB32)
        tall.fill(0xA03050)
        path = str(Path(look.api.universe.core.data_home()) / "tall.png")
        assert tall.save(path)
        look.api.universe.core.extension_picture = lambda url: path
    args = {"addons": ""} if what == "list" else {"addon": "midnight"}
    page = arrived(look, push(look, "pages/FormPage.qml", args) if look.stacked else look.open("pages/FormPage.qml", args))
    form = look.api.screens.store if what == "list" else look.api.screens.addon
    until(lambda: form.rows, "the add-ons never came")
    return arrived(look, page)


def setup_steps():
    """The steps the setup plans, read from the quoted ids of its `_plan`."""
    text = (host.QML_DIR.parent / ONBOARDING).read_text()
    body = text[text.index("def _plan") :]
    return list(dict.fromkeys(re.findall(r'"([a-z]+)"', body[: body.index("return steps")])))


def catalog(name):
    out = [Screen("home")] + [Screen(f"home:bar{n}") for n in range(5)]
    out += [Screen(f"page:{stem}") for stem in pages(name)]
    out += [Screen(f"setup:{step}") for step in setup_steps()]
    out.append(Screen("window:overlay"))
    out += [Screen("addons:list"), Screen("addons:page")] + [Screen(f"addons:{what}") for what in ("nolink", "nopicture", "tall")]
    out += [Screen(f"window:ask-{what}") for what in ("bubble", "panel", "failure")]
    out += [Screen(f"settings:{s}") for s in sections(name)]
    out += [Screen("search"), Screen("game:menu")]
    out += [Screen(f"overlay:{k}") for k in OVERLAYS]
    if adapter(name).stacked:
        out += [Screen("overlay:folder"), Screen("overlay:pair"), Screen("overlay:notice")]
        out.append(Screen("install:menu"))
        out.append(Screen("install:manage"))
        library = folder(name) / "pages" / "AllSoftwarePage.qml"
        if library.exists() and "groupList" in library.read_text():
            out.append(Screen("library:groups"))
        if "function openCard(" in (folder(name) / "pages" / "InstallPage.qml").read_text():
            out.append(Screen("install:card"))
    return out


class Unreachable(Exception):
    """The look does not show this screen on this machine."""


def _settings(look, section):
    if look.stacked:
        page = push(look, "pages/SettingsPage.qml", {})
    else:
        look.root.goToTab(look.root.property("settingsTab"))
        page = look.page("settingsPage")
    shown = {s["id"]: s for s in read(page, "sections")}
    if section not in shown:
        raise Unreachable(f"Settings has no {section} section here")
    if shown[section].get("page"):
        raise Unreachable(f"{section} is a page of its own, held as such")
    if look.stacked:
        invoke(page, "land", {"page": "section", "id": section})
        until(lambda: read(page, "sectionId") == section, f"Settings never showed {section}")
    else:
        invoke(page, "land", section)
    return page


def _setup(look, step):
    """The setup page on the step: a machine that has never run it, with what that step needs to be asked."""
    core = look.api.universe.core
    data = core._data
    onboarded = core._root / "state" / "onboarded"
    onboarded.unlink(missing_ok=True)
    for source in data["sources"]:
        source["logged_in"] = False
    data["disks"] = [DISK]
    if step == "empty":
        data["discover"]["launchers"], data["sources"], data["disks"] = [], [], []
    if step == "steam":
        data["steam"] = {"running": True}
    if step == "network":
        for network in core.wifi.networks:
            network["active"] = False
    form = look.api.screens.onboarding
    open_page(look, "OnboardingPage")
    until(lambda: not form.busy and not form.loading, "the setup is still looking")
    while form.stepId != step:
        if form.stepId == form.steps[-1]["id"]:
            raise Unreachable(f"the setup has no {step} step on this machine")
        form.next()
    pump(150)
    return look.page("onboardingPage")


def _overlay_window(look):
    """The overlay window the look draws over a running game, open: Dock, Quick Settings or Control Center."""
    api = look.api
    window = host.create_overlay(look.engine, look.window.size())
    api.home.attachOverlay(window)
    window.show()
    api.universe.launch(GAME, "")
    until(lambda: api.home.shown == "game", "the game never started")
    api.home.openDock()
    window.requestActivate()
    until(lambda: window.isActive() and api.home.open, "the overlay never opened")
    pump(300)
    look.layout_window = window
    look.layout_cleanup = [api.home.stop, lambda: until(lambda: api.universe.currentSession is None), window.close]
    return window


def _ask_window(look, what):
    """The assistant over a running game: `bubble`, `panel` (its long answer, taken by the player) or `failure`."""
    api = look.api
    window = host.create_overlay(look.engine, look.window.size())
    os.environ["GAMESCOPE_WAYLAND_DISPLAY"] = "gamescope-0"
    api.home.attachOverlay(window)
    window.show()
    api.universe.launch(GAME, "")
    until(lambda: api.home.shown == "game", "the game never started")
    api.universe.enableModule("assistant", True)
    api.ask.askText({"bubble": "Search the blue enemies that freeze me", "panel": "Long way up from here", "failure": "Quota"}[what])
    until(lambda: api.ask.phase == ("error" if what == "failure" else "answered"), "the answer never came", 15000)
    if what == "panel":
        api.ask.openPanel()
    card = until(lambda: window.findChild(QObject, "askCard"), "nothing drew the answer")
    until(lambda: card.property("opacity") == 1 and card.property("height") == card.property("rests"), "the card never came to rest")
    look.layout_window = window
    look.layout_cleanup = [
        api.home.stop,
        lambda: until(lambda: api.universe.currentSession is None),
        window.close,
        lambda: os.environ.pop("GAMESCOPE_WAYLAND_DISPLAY", None),
    ]
    return window


def target(look):
    """The window the screen is drawn in: the look's own, or the overlay's."""
    return getattr(look, "layout_window", None) or look.window


def close(look):
    for step in getattr(look, "layout_cleanup", []):
        step()
    look.close()


def show(look, screen):
    """Opens `screen` on `look`: the page or overlay's own name when it has one, so a test can tell what it is looking at."""
    kind, _, what = screen.id.partition(":")
    if kind == "home":
        page = look.home()
        if what:
            look.press(Qt.Key.Key_Up)
            look.press(Qt.Key.Key_Right, int(what.removeprefix("bar")))
            pump(150)
        return page
    if kind == "page":
        return open_page(look, what)
    if kind == "settings":
        return _settings(look, what)
    if kind == "addons":
        return _addons(look, what)
    if kind == "setup":
        return _setup(look, what)
    if kind == "window" and what.startswith("ask-"):
        return _ask_window(look, what.removeprefix("ask-"))
    if kind == "window":
        return _overlay_window(look)
    if kind == "search":
        return _search(look)
    if kind == "game":
        return _game_menu(look)
    if kind == "library":
        return _groups(look)
    if kind == "install":
        return {"card": _install_card, "manage": _install_manage, "menu": _install_menu}[what](look)
    if what == "folder":
        return _folder(look)
    if what == "notice":
        return _notice(look)
    if what == "pair":
        return _pair(look)
    return OVERLAYS[what](look)
