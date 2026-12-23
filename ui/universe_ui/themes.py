import logging
import os

from PySide6.QtCore import QObject, QUrl, Signal, Slot

from .appearance import SystemScheme
from .host import QML_DIR
from .qt import Property

# The built-in looks, in the pickers' order. A look's folder is its entry's, where its LookPicture.qml, pages/ and ui/ are found (docs/looks.md).
THEMES = [
    {
        "id": "reprise",
        "name": "Universe",
        "entry": "theme.qml",
        "overlay": "ui/Dock.qml",
        "ask": "ui/AskSkin.qml",
        "osd": "ui/VolumeOsd.qml",
        "frame": True,
        "ground": "#0e0f13",
        "accent": "#5aa0ff",
        "detail": "Dark, cinematic: the game's art behind everything.",
        "unlocked": "ACHIEVEMENT UNLOCKED",
        "schemes": ["dark"],
    },
    {
        "id": "switch2",
        "name": "Switch 2",
        "entry": "switch2/theme.qml",
        "overlay": "switch2/ui/QuickSettings.qml",
        "ask": "switch2/ui/AskSkin.qml",
        "hold_ms": 1000,
        "osd": "ui/VolumePill.qml",
        "frame": False,
        "ground": "#ebebeb",
        "accent": "#1656b9",
        "dark_ground": "#1c1c1c",
        "dark_accent": "#1ed1f9",
        "detail": "The Switch 2 HOME menu.",
        "unlocked": "ACHIEVEMENT UNLOCKED",
        "schemes": ["light", "dark"],
        "owner": "Nintendo",
        "trademark": "Nintendo Switch is a trademark of Nintendo",
    },
    {
        "id": "ps5",
        "name": "PS5",
        "entry": "ps5/theme.qml",
        "overlay": "ps5/ui/ControlCenter.qml",
        "ask": "ps5/ui/AskSkin.qml",
        "osd": "ui/VolumePill.qml",
        "frame": False,
        "ground": "#0b0d12",
        "accent": "#3b8ff0",
        "detail": "The PS5 home screen: the game's world behind a row of tiles.",
        "unlocked": "TROPHY EARNED",
        "schemes": ["dark"],
        "owner": "Sony",
        "trademark": "PlayStation and PS5 are trademarks of Sony Interactive Entertainment",
    },
    {
        "id": "wiiu",
        "name": "Wii U",
        "entry": "wiiu/theme.qml",
        "overlay": "wiiu/ui/QuickSettings.qml",
        "hold_ms": 1000,
        "osd": "ui/VolumePill.qml",
        "ask": "wiiu/ui/AskSkin.qml",
        "frame": False,
        "ground": "#e9efee",
        "accent": "#0b7f99",
        "dark_ground": "#e9efee",
        "dark_accent": "#0b7f99",
        "detail": "The Wii U menu.",
        "unlocked": "ACHIEVEMENT UNLOCKED",
        "schemes": ["light"],
        "owner": "Nintendo",
        "trademark": "Wii U is a trademark of Nintendo",
        "card": {"fill": "#fafcfc", "edge": "#c3cccb", "ink": "#4a4a4a", "muted": "#6c706e", "family": "M PLUS 1p"},
    },
    {
        "id": "steam",
        "name": "Steam Big Picture",
        "entry": "steam/theme.qml",
        "overlay": "steam/ui/QuickSettings.qml",
        "ask": "steam/ui/AskSkin.qml",
        "osd": "steam/ui/VolumeOsd.qml",
        "unlock_card": "steam/ui/UnlockToast.qml",
        "frame": False,
        "ground": "#0e141b",
        "accent": "#1a9fff",
        "detail": "The Steam Deck's gaming mode.",
        "unlocked": "ACHIEVEMENT UNLOCKED",
        "schemes": ["dark"],
        "owner": "Valve",
        "trademark": "Steam and Big Picture are trademarks of Valve Corporation",
    },
    {
        "id": "ps3",
        "name": "PS3",
        "entry": "ps3/theme.qml",
        "overlay": "ps3/ui/InGameXmb.qml",
        "ask": "ps3/ui/AskSkin.qml",
        "osd": "ps3/ui/VolumeBar.qml",
        "unlock_card": "ps3/ui/TrophyBanner.qml",
        "lock": "ps3/ui/PinPad.qml",
        "unlock_top": True,
        "repeat": (0.3, 0.0667),
        "frame": False,
        "ground": "#1b1830",
        "accent": "#8fc6ff",
        "detail": "The PS3 menu: a cross of icons over a moving wave.",
        "unlocked": "TROPHY EARNED",
        "schemes": ["dark"],
        "owner": "Sony",
        "trademark": "PS3 is a trademark of Sony Interactive Entertainment",
    },
]
DEFAULT = "reprise"
# --theme takes either id; no installed theme takes one.
ALIASES = {"universe": "reprise"}
MEMORY_KEY = "theme"
BOOT_KEY = "bootIntro"
HOME_MUSIC_KEY = "homeMusic"
# The key's name while one look alone had music: carried over once.
OLD_HOME_MUSIC_KEY = "ps5HomeMusic"
# A look with both schemes lets the player pick one of these; System follows the computer.
COLOR_MODES = ["system", "light", "dark"]
# The text sizes a look offers, each with the factor every text of the look is drawn at.
TEXT_SIZES = {"normal": 1.0, "large": 1.25, "larger": 1.5}
# What an installed theme does not set itself: the Universe look's parts. It draws no frame bridge, which only a look that answers `covered()` can, and one dark scheme.
INSTALLED = {"frame": False, "schemes": ["dark"]}

log = logging.getLogger("universe.themes")


def _url(path):
    return QUrl.fromLocalFile(path).toString() if path else ""


def installed_look(theme):
    """A row of the core's `themes()` as a look; `unavailable` says why it cannot be picked."""
    unavailable = theme.get("incompatible") or ("" if theme.get("entry") else "its theme.qml is missing")
    return {
        **{k: v for k, v in THEMES[0].items() if k not in ("id", "name", "entry", "detail")},
        **INSTALLED,
        "id": theme["id"],
        "name": theme.get("name") or theme["id"],
        "entry": _url(theme.get("entry")),
        "overlay": _url(theme.get("overlay")) or THEMES[0]["overlay"],
        "detail": theme.get("description") or "",
        "picture": "",
        "screenshot": _url(theme.get("screenshot")),
        "installed": True,
        "unavailable": unavailable,
    }


def built_in():
    return [{**t, "picture": _url(str(folder(t) / "LookPicture.qml")), "screenshot": "", "installed": False, "unavailable": ""} for t in THEMES]


def folder(theme):
    return (QML_DIR / theme["entry"]).parent


def reserved_ids():
    """The ids no installed theme takes: the built-in looks' and their aliases."""
    return {t["id"] for t in THEMES} | set(ALIASES)


def _affiliation():
    owners = list(dict.fromkeys(t["owner"] for t in THEMES if t.get("owner")))
    return "Not affiliated with " + " or ".join(filter(None, [", ".join(owners[:-1]), *owners[-1:]]))


def _trademarks():
    return "; ".join(dict.fromkeys(t["trademark"] for t in THEMES if t.get("trademark"))) + "."


class ThemeSelector(QObject):
    changed = Signal()
    listChanged = Signal()
    fontChanged = Signal()
    soundsChanged = Signal()
    bootChanged = Signal()
    homeMusicChanged = Signal()
    schemeChanged = Signal()
    accessibilityChanged = Signal()

    # installed: the core's `themes()`, read again by rescan().
    def __init__(self, memory, initial="", parent=None, installed=None):
        super().__init__(parent)
        self._memory = memory
        self._installed = installed or list
        self._themes = self._read()
        self._landing = ""
        self._notice = ""
        self._system = None
        if memory.has(OLD_HOME_MUSIC_KEY):
            memory.set(HOME_MUSIC_KEY, memory.get(OLD_HOME_MUSIC_KEY))
            memory.unset(OLD_HOME_MUSIC_KEY)
        remembered = memory.get(MEMORY_KEY)
        current = None
        for ident in (initial, remembered):
            theme = self._by_id(ident)
            if theme is not None and not theme["unavailable"]:
                current = theme
                break
            if theme is not None:
                self._notice = self._notice or f"{theme['name']} can't be used: {theme['unavailable']}"
                if ident == remembered:
                    memory.unset(MEMORY_KEY)
        self._current = current or self._by_id(DEFAULT) or self._themes[0]

    def _read(self):
        return built_in() + [installed_look(t) for t in self._installed() if t["id"] not in reserved_ids()]

    def _by_id(self, ident):
        ident = ALIASES.get(ident, ident)
        return next((t for t in self._themes if t["id"] == ident), None)

    def _switch(self, theme, landing):
        self._memory.set(MEMORY_KEY, theme["id"])
        if theme is not self._current:
            self._current = theme
            self._landing = landing
            self.changed.emit()
            self.schemeChanged.emit()
            self.fontChanged.emit()
            self.soundsChanged.emit()
            self.accessibilityChanged.emit()

    # A switch rebuilds the whole tree: the new look opens on its Themes page, once.
    @Slot(str, result=bool)
    def set(self, ident):
        theme = self._by_id(ident)
        if theme is None or theme["unavailable"]:
            return False
        self._switch(theme, "themes")
        return True

    # The setup's look pick: the rebuilt look carries on with the setup, not the Themes page.
    @Slot(str, result=bool)
    def pick(self, ident):
        theme = self._by_id(ident)
        if theme is None or theme["unavailable"]:
            return False
        self._switch(theme, "")
        return True

    def _fall_back(self, notice):
        default = self._by_id(DEFAULT)
        if default is None or self._current is default:
            return
        self._notice = f"{notice}: back on {default['name']}" if notice else ""
        self._switch(default, "")

    @Slot()
    def rescan(self, said=lambda ident: False):
        """`said`: whether another message already tells why the look of that id goes."""
        themes = self._read()
        if themes != self._themes:
            self._themes = themes
            self.listChanged.emit()
        now = self._by_id(self._current["id"])
        if now is None or now["unavailable"]:
            why = f"{self._current['name']} is no longer installed" if now is None else f"{now['name']} can't be used: {now['unavailable']}"
            self._fall_back("" if said(self._current["id"]) else why)
        else:
            self._current = now

    # The way out of an installed theme that leaves none: HOME held, read by the host whatever the theme's QML does.
    @Slot()
    def escape(self):
        if self._current["installed"]:
            self._fall_back(f"Left {self._current['name']} with HOME held")

    @Slot()
    def failed(self):
        """main.qml's Loader could not load the current look: QML has logged why."""
        log.warning("%s failed to load", self._current["entry"])
        self._fall_back(f"{self._current['name']} failed to load")

    # What a fall back to the default look says, for the look that takes over to show once.
    @Slot(result=str)
    def takeNotice(self):
        notice, self._notice = self._notice, ""
        return notice

    @Slot(result=str)
    def takeLanding(self):
        landing, self._landing = self._landing, ""
        return landing

    # Stored in ui-memory.json as <id>Font and <id>Sounds: renaming a look's id orphans them.
    def _own(self, suffix):
        return self._memory.get(self._current["id"] + suffix) or ""

    def _set_own(self, suffix, value, signal):
        if value == self._own(suffix):
            return
        if value:
            self._memory.set(self._current["id"] + suffix, value)
        else:
            self._memory.unset(self._current["id"] + suffix)
        signal.emit()

    def _font_file(self, suffix):
        path = self._own(suffix)
        # A folder picked, or a font file since gone: the bundled face, rather than a FontLoader warning on every page.
        return path if os.path.isfile(path) else ""

    def _font(self):
        return self._font_file("Font")

    def _set_font(self, path):
        self._set_own("Font", path, self.fontChanged)

    def _bold_font(self):
        return self._font_file("FontBold")

    def _set_bold_font(self, path):
        self._set_own("FontBold", path, self.fontChanged)

    def _sounds(self):
        return self._own("Sounds")

    def _set_sounds(self, path):
        self._set_own("Sounds", path, self.soundsChanged)

    def _sound_files(self):
        folder = self._sounds()
        try:
            names = sorted(os.listdir(folder)) if folder else []
        except OSError:
            return {}
        return {n[:-4].lower(): "file://" + os.path.join(folder, n) for n in names if n.lower().endswith(".wav")}

    def _modes(self):
        return COLOR_MODES if len(self._current["schemes"]) > 1 else []

    def _color_mode(self):
        if not self._modes():
            return ""
        mode = self._own("ColorMode")
        return mode if mode in COLOR_MODES else "system"

    def _set_color_mode(self, mode):
        if mode not in self._modes() or mode == self._color_mode():
            return
        self._set_own("ColorMode", "" if mode == "system" else mode, self.schemeChanged)

    def _text_size(self):
        size = self._own("TextSize")
        return size if size in TEXT_SIZES else "normal"

    def _set_text_size(self, size):
        if size not in TEXT_SIZES or size == self._text_size():
            return
        self._set_own("TextSize", "" if size == "normal" else size, self.accessibilityChanged)

    def _high_contrast(self):
        return self._own("HighContrast") == "on"

    def _set_high_contrast(self, on):
        if bool(on) != self._high_contrast():
            self._set_own("HighContrast", "on" if on else "", self.accessibilityChanged)

    def _follow(self):
        if self._system is None:
            self._system = SystemScheme(self)
            self._system.changed.connect(self.schemeChanged)
        return self._system

    def _dark(self):
        schemes = self._current["schemes"]
        if len(schemes) < 2:
            return schemes[0] == "dark"
        mode = self._color_mode()
        if mode == "system":
            return self._follow().dark
        return mode == "dark"

    # The window's ground and the splash's accent in the scheme now drawn: a look with a dark scheme of its own names them as dark_*.
    def _tone(self, key):
        return self._current.get("dark_" + key, self._current[key]) if self._dark() else self._current[key]

    def _boot(self):
        return self._memory.get(BOOT_KEY) is not False

    def _set_boot(self, on):
        if bool(on) != self._boot():
            self._memory.set(BOOT_KEY, bool(on))
            self.bootChanged.emit()

    def _home_music(self):
        return self._memory.get(HOME_MUSIC_KEY) is not False

    def _set_home_music(self, on):
        if bool(on) != self._home_music():
            self._memory.set(HOME_MUSIC_KEY, bool(on))
            self.homeMusicChanged.emit()

    themes = Property(list, lambda self: [dict(t) for t in self._themes], notify=listChanged)
    affiliation = Property(str, lambda self: _affiliation(), constant=True)
    trademarks = Property(str, lambda self: _trademarks(), constant=True)
    current = Property(str, lambda self: self._current["id"], notify=changed)
    landing = Property(str, lambda self: self._landing, notify=changed)
    name = Property(str, lambda self: self._current["name"], notify=changed)
    entry = Property(str, lambda self: self._current["entry"], notify=changed)
    overlay = Property(str, lambda self: self._current["overlay"], notify=changed)
    # An installed theme's QML never opens its overlay: the overlay window answers HOME for it.
    # How long HOME is held over a game to open the overlay, for a look where that is the hold (Switch 2's Quick Settings; a press goes home); 0 where a hold goes home.
    holdMs = Property(int, lambda self: int(self._current.get("hold_ms") or 0), notify=changed)
    # Seconds before a held pad direction repeats and between repeats; empty for Universe's own pace.
    repeat = Property(list, lambda self: list(self._current.get("repeat") or ()), notify=changed)
    installed = Property(bool, lambda self: bool(self._current["installed"]), notify=changed)
    ask = Property(str, lambda self: self._current.get("ask", THEMES[0]["ask"]), notify=changed)
    osd = Property(str, lambda self: self._current["osd"], notify=changed)
    # The look's own card for an achievement unlocked mid-game, raised from the bottom; empty for the overlay's.
    unlockCard = Property(str, lambda self: self._current.get("unlock_card") or "", notify=changed)
    # The look's own PIN pad; empty for the plain one, in the look's ground and accent.
    lock = Property(str, lambda self: self._current.get("lock") or "", notify=changed)
    # Unlock cards come down from the top without a card of the look's own, or where it asks to.
    unlockTop = Property(bool, lambda self: bool(self._current.get("unlock_top") or not self._current.get("unlock_card")), notify=changed)
    # Whether the look bridges the swap with the game's last frame; without it HOME need not wait for one.
    frame = Property(bool, lambda self: bool(self._current["frame"]), notify=changed)
    ground = Property(str, lambda self: self._tone("ground"), notify=schemeChanged)
    accent = Property(str, lambda self: self._tone("accent"), notify=schemeChanged)
    # The heading of the overlay's card for an achievement unlocked mid-game, in the look's own words.
    unlocked = Property(str, lambda self: self._current["unlocked"], notify=changed)
    # Colours and font of the cards drawn over a game; empty keeps each card's own dark ones.
    card = Property("QVariantMap", lambda self: self._current.get("card") or {}, notify=changed)
    # Which of the system, light and dark schemes the look draws in; empty for a look that has one scheme only.
    colorMode = Property(str, _color_mode, _set_color_mode, notify=schemeChanged)
    colorModes = Property(list, _modes, notify=changed)
    # Whether the look draws dark right now: its one scheme, its colorMode, or the computer's when that is system.
    dark = Property(bool, _dark, notify=schemeChanged)
    # Larger text and the high-contrast palette, each look's own: the look's Theme scales its text by textScale and swaps its colours.
    textSize = Property(str, _text_size, _set_text_size, notify=accessibilityChanged)
    textSizes = Property(list, lambda self: list(TEXT_SIZES), constant=True)
    textScale = Property(float, lambda self: TEXT_SIZES[self._text_size()], notify=accessibilityChanged)
    highContrast = Property(bool, _high_contrast, _set_high_contrast, notify=accessibilityChanged)
    fontPath = Property(str, _font, _set_font, notify=fontChanged)
    # The bold face's own file, for a look whose font comes as a pair (the PS5's SST Light and Bold); fontPath is the light one.
    boldFontPath = Property(str, _bold_font, _set_bold_font, notify=fontChanged)
    # A folder of WAVs named as the look's sounds (ok.wav, tick.wav…): each one there replaces the bundled one.
    soundsPath = Property(str, _sounds, _set_sounds, notify=soundsChanged)
    # {name: file URL} of the WAVs in soundsPath
    soundFiles = Property("QVariantMap", _sound_files, notify=soundsChanged)
    # The startup animation, every look's: on until ui-memory.json's bootIntro says false.
    bootIntro = Property(bool, _boot, _set_boot, notify=bootChanged)
    # Music on the home screen, for a look that has some.
    homeMusic = Property(bool, _home_music, _set_home_music, notify=homeMusicChanged)
