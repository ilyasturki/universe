"""The screens of each look, found in its own sources: its page files, its Settings sections, the game page and the overlays.

A page, or a Settings section, a look gains later is held to the layout check without a line here: pages are the `*Page.qml` files of the
look's pages directory, and the arguments each takes are the `args.<name>` its file reads.
"""

import json
import re
from dataclasses import dataclass

from looks import invoke, loaded, page_name, read
from PySide6.QtCore import Qt
from uitest import pump, until

from universe_ui import host
from universe_ui.fake_core import FIXTURE

GAME = "the-technomancer"
# Pages that open only as a part of something else, or on the first run.
NOT_OPENED = {"HomePage"}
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
COLOURS = {}
TEXT_SIZES = {}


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
    }
    wanted = set(re.findall(r"\bargs\.(\w+)", _read(f"{DIRS[look.name]}/{stem}.qml")))
    return {k: v for k, v in values.items() if k in wanted}


def push(look, source, args):
    """Pushes a page and waits for what it shows, whatever its objectName: the stack's top changes."""
    slot = "topPage" if look.stacked else "activePage"
    before = look.root.property(slot)
    invoke(look.root, "push" if look.stacked else "openSub", source, args)
    return until(lambda: (p := look.root.property(slot)) is not None and p != before and loaded(p) and p, f"{source} never showed")


def open_page(look, stem):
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
    return push(look, f"pages/{stem}.qml", args_for(look, stem))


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

OVERLAYS = {
    "dialog": _dialog,
    "choices": _picker,
    "sheet": _sheet,
    "power": _power,
}
FOLDER = {"switch2": _folder, "ps5": _folder}


def catalog(name):
    out = [Screen("home")] + [Screen(f"home:bar{n}") for n in range(5)]
    out += [Screen(f"page:{stem}") for stem in pages(name)]
    out += [Screen(f"settings:{s}") for s in sections(name)]
    out += [Screen("search"), Screen("game:menu")]
    out += [Screen(f"overlay:{k}") for k in OVERLAYS]
    if name in FOLDER:
        out.append(Screen("overlay:folder"))
    return out


class Unreachable(Exception):
    """The look does not show this screen on this machine."""


def _settings(look, section):
    if look.stacked:
        page = push(look, "pages/SettingsPage.qml", {})
    else:
        look.root.goToTab(look.root.property("settingsTab"))
        page = look.page("settingsPage")
    if section not in [s["id"] for s in read(page, "sections")]:
        raise Unreachable(f"Settings has no {section} section here")
    invoke(page, "land", section)
    return page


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
    if kind == "search":
        return _search(look)
    if kind == "game":
        return _game_menu(look)
    if what == "folder":
        return FOLDER[look.name](look)
    return OVERLAYS[what](look)
