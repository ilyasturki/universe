"""The screens of each look, found in its own sources: its page files, its Settings sections, the game page and the overlays.

A page, or a Settings section, a look gains later is held to the layout check without a line here: pages are the `*Page.qml` files of the
look's pages directory, and the arguments each takes are the `args.<name>` its file reads.
"""

import json
import re
import threading
from dataclasses import dataclass

from looks import invoke, loaded, page_name, read, settle
from PySide6.QtCore import Qt
from PySide6.QtQml import QQmlEngine, QQmlExpression
from uitest import pump, until

from universe_ui import host
from universe_ui.fake_core import FIXTURE

GAME = "the-technomancer"
# Pages that open only as a part of something else; the setup's steps are the screens `setup:<step>`.
NOT_OPENED = {"HomePage", "OnboardingPage"}
ONBOARDING = "screens/onboarding.py"
DISK = {"kind": "sd", "label": "SD", "dir": "/run/media/player/SD", "free": 400 << 30, "total": 512 << 30}
DIRS = {"reprise": "pages", "switch2": "switch2/pages", "ps5": "ps5/pages"}
SECTION_FILES = {"reprise": "ui/Sections.js", "switch2": "switch2/pages/SettingsPage.qml", "ps5": "ps5/pages/Sections.js"}
THEMES = {"reprise": "theme.qml", "switch2": "switch2/theme.qml", "ps5": "ps5/theme.qml"}


@dataclass(frozen=True)
class Variant:
    """A way a look can be set before a screen is opened: a colour mode, a text size. `apply(look)` switches it on."""

    id: str
    apply: object = None


# A look that declares a colour mode (light, dark) or a text size adds a Variant here, keyed by look: every screen is then held to it in
# each. Left empty, a look runs once in the state it starts in.
def _colour_mode(mode):
    return lambda look: setattr(look.api.theme, "colorMode", mode)


COLOURS = {"switch2": [Variant("light", _colour_mode("light")), Variant("dark", _colour_mode("dark"))]}


def _largest_and_high_contrast(look):
    look.api.theme.textSize = "larger"
    look.api.theme.highContrast = True


# The largest text with the high-contrast palette at once: the palette moves no geometry, so one run holds both.
ACCESSIBLE = Variant("larger-contrast", _largest_and_high_contrast)
TEXT_SIZES = {name: [Variant(""), ACCESSIBLE] for name in ("reprise", "switch2", "ps5")}


def variants(name):
    out = []
    for colour in COLOURS.get(name) or [Variant("")]:
        for text in TEXT_SIZES.get(name) or [Variant("")]:
            apply = [v.apply for v in (colour, text) if v.apply]
            out.append(Variant("+".join(v.id for v in (colour, text) if v.id), lambda look, apply=apply: [a(look) for a in apply]))
    return out


@dataclass(frozen=True)
class Screen:
    id: str
    layers: tuple = ()

    def __str__(self):
        return self.id


def _read(path):
    return (host.QML_DIR / path).read_text()


def _session():
    with open(FIXTURE) as f:
        return json.load(f)["sessions"][GAME][0]["session"]


def pages(name):
    return sorted(p.stem for p in (host.QML_DIR / DIRS[name]).glob("*Page.qml") if p.stem not in NOT_OPENED)


def sections(name):
    """The ids of the Settings sections the look declares, the search first."""
    return list(dict.fromkeys(re.findall(r'\bid: "([a-z][a-z-]*)"', _read(SECTION_FILES[name])))) if name != "switch2" else _switch2_sections()


def _switch2_sections():
    text = _read(SECTION_FILES["switch2"])
    block = text[text.index("readonly property var sections") : text.index("readonly property string sectionId")]
    return list(dict.fromkeys(re.findall(r'\bid: "([a-z][a-z-]*)"', block)))


def tabs(name):
    """The pages the look opens over its tabs rather than pushes: Reprise's."""
    if name != "reprise":
        return []
    head = _read(THEMES[name])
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
    wanted = set(re.findall(r"\bargs\.(\w+)", _read(f"{DIRS[look.name]}/{stem}.qml")))
    return {k: v for k, v in values.items() if k in wanted}


def push(look, source, args):
    """Pushes a page and waits for what it shows, whatever its objectName: the stack's top changes."""
    slot = "topPage" if look.stacked else "activePage"
    before = look.root.property(slot)
    invoke(look.root, "push" if look.stacked else "openSub", source, args)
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
    if look.name == "reprise":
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
    if look.name == "reprise":
        look._game_menu()
    elif look.name == "ps5":
        look._options()


def _dialog(look):
    spec = {"message": "Remove the game from the library?", "detail": "Its files stay where they are.", "buttons": ["Cancel", "Remove"], "danger": 1}
    if look.name == "reprise":
        invoke(look.root, "confirmPower", "reboot", None)
    else:
        invoke(look.root, "dialogAsk", spec, None)
    return look.dialog()


def _picker(look):
    if look.name == "reprise":
        invoke(look.root, "askPower")
        return look.find("confirm")
    spec = {"title": "Language", "choices": ["English", "Français", "Deutsch", "日本語"], "index": 0}
    invoke(look.root, "pick", spec, None)
    return look.menu()


def _sheet(look):
    if look.name == "reprise":
        invoke(look.root, "openChangelog", True)
        return look.find("whatsNew")
    invoke(look.root, "prompt", {"title": "Name", "value": "Universe"}, None)
    return look.find("textSheet")


def _folder(look):
    invoke(look.root, "browse", {"title": "Choose a folder", "path": "/"}, None)
    return look.find("folder")


def _power(look):
    invoke(look.root, "askPower")
    return look.find("confirm" if look.name == "reprise" else MENU_POWER[look.name])


MENU_POWER = {"switch2": "picker", "ps5": "popup"}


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
FOLDER = {"switch2": _folder, "ps5": _folder}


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
    out += [Screen(f"settings:{s}") for s in sections(name)]
    out += [Screen("search"), Screen("game:menu")]
    out += [Screen(f"overlay:{k}") for k in OVERLAYS]
    if name in FOLDER:
        out.append(Screen("overlay:folder"))
    return out


class Unreachable(Exception):
    """The look does not show this screen on this machine."""


NO_CONTROLS = "Settings hides this section until the system offers a control, which only a Steam Deck outside Steam does"
OWN_PAGE = "a page of its own in this look, held as that page"
ABSENT = {
    "reprise": {"settings:system": NO_CONTROLS},
    "switch2": {"settings:performance": NO_CONTROLS},
    "ps5": {"settings:performance": NO_CONTROLS, "settings:controllers": OWN_PAGE, "settings:storage": OWN_PAGE},
}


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
        invoke(page, "land", {"page": "section", "id": section} if look.name == "switch2" else section)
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
    if kind == "setup":
        return _setup(look, what)
    if kind == "window":
        return _overlay_window(look)
    if kind == "search":
        return _search(look)
    if kind == "game":
        return _game_menu(look)
    if what == "folder":
        return FOLDER[look.name](look)
    return OVERLAYS[what](look)
