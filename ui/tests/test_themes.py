import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

import pytest
from looks import LOOKS, Look, call, invoke, read, theme_of, theme_rows
from PySide6.QtCore import QObject, Qt, QUrl
from uitest import until

from universe_ui import host
from universe_ui.api import Memory
from universe_ui.themes import THEMES, ThemeSelector

SAMPLE = Path(__file__).resolve().parents[2] / "examples" / "theme"


def test_theme_ids_are_unique_and_have_entries():
    ids = [t["id"] for t in THEMES]
    assert len(ids) == len(set(ids))
    for theme in THEMES:
        assert (host.QML_DIR / theme["entry"]).is_file(), theme["entry"]
        assert (host.QML_DIR / theme["osd"]).is_file(), f"{theme['id']} draws the volume level over the game"
        assert theme["unlocked"], f"{theme['id']} words the overlay's unlock card"
        assert theme["accent"] and theme["ground"], f"{theme['id']}'s swatch in Themes"


def test_selector_defaults_and_persists(app, tmp_path):
    memory = Memory(str(tmp_path / "memory.json"))
    selector = ThemeSelector(memory)
    assert selector.current == "reprise" and selector.entry == "theme.qml"
    assert selector.set("switch2") is True
    assert selector.current == "switch2"
    assert selector.entry == "switch2/theme.qml"
    assert memory.get("theme") == "switch2"
    assert selector.set("no-such-theme") is False and selector.current == "switch2"
    assert ThemeSelector(memory).current == "switch2"
    assert ThemeSelector(memory, "reprise").current == "reprise"
    assert ThemeSelector(memory, "universe").current == "reprise", "the default look answers to its name too"
    memory.set("theme", "gone")
    assert ThemeSelector(memory).current == "reprise"
    assert selector.fontPath == ""
    font = tmp_path / "udsg.ttf"
    font.write_bytes(b"")
    selector.fontPath = str(font)
    assert memory.get("switch2Font") == str(font) and selector.fontPath == str(font)
    selector.fontPath = str(tmp_path)
    assert selector.fontPath == "", "a folder is no font: the bundled one stays"
    selector.fontPath = ""
    assert memory.has("switch2Font") is False


def test_the_startup_animation_is_on_until_turned_off_for_every_look(app, fake, tmp_path):
    from universe_ui.api import Api

    path = str(tmp_path / "memory.json")
    selector = ThemeSelector(Memory(path), "switch2")
    assert selector.bootIntro is True
    selector.bootIntro = False
    selector.set("ps5")
    assert selector.bootIntro is False and ThemeSelector(Memory(path)).bootIntro is False
    api = Api(fake, memory_path=path, boot=True)
    assert api.boot.running is False, "the switch wins over a start that would play it"
    api.shutdown()


def test_the_home_music_turned_off_when_one_look_had_it_stays_off_in_every_look(app, tmp_path):
    path = str(tmp_path / "memory.json")
    Memory(path).set("ps5HomeMusic", False)
    assert ThemeSelector(Memory(path), "ps5").homeMusic is False
    kept = Memory(path)
    assert ThemeSelector(kept, "switch2").homeMusic is False, "carried over, for whichever look plays some"
    assert not kept.has("ps5HomeMusic")


def test_the_color_mode_is_the_choice_of_a_look_with_two_schemes(app, tmp_path):
    memory = Memory(str(tmp_path / "memory.json"))
    selector = ThemeSelector(memory, "switch2")
    assert selector.colorModes == ["system", "light", "dark"] and selector.colorMode == "system"
    assert selector.dark is False, "System is light where no desktop says otherwise"
    seen = []
    selector.schemeChanged.connect(lambda: seen.append((selector.colorMode, selector.dark, selector.ground)))
    selector.colorMode = "dark"
    assert (selector.dark, selector.ground, memory.get("switch2ColorMode")) == (True, "#1c1c1c", "dark")
    selector.colorMode = "dark"
    selector.colorMode = "sepia"
    assert seen == [("dark", True, "#1c1c1c")], "a repeat or an unknown mode changes nothing"
    assert ThemeSelector(memory, "switch2").colorMode == "dark"
    selector.colorMode = "system"
    assert memory.has("switch2ColorMode") is False and selector.colorMode == "system"
    selector.colorMode = "light"
    assert selector.set("ps5") is True
    assert (selector.colorModes, selector.colorMode, selector.dark) == ([], "", True), "the PS5 has its one scheme"
    selector.colorMode = "light"
    assert selector.dark is True and memory.get("ps5ColorMode") is None
    selector.set("reprise")
    assert selector.dark is True
    selector.set("switch2")
    assert (selector.colorMode, selector.dark) == ("light", False), "each look keeps its own"


def test_text_size_and_high_contrast_are_each_looks_own(app, tmp_path):
    memory = Memory(str(tmp_path / "memory.json"))
    selector = ThemeSelector(memory, "switch2")
    assert (selector.textSize, selector.textScale, selector.highContrast) == ("normal", 1.0, False)
    seen = []
    selector.accessibilityChanged.connect(lambda: seen.append((selector.textSize, selector.highContrast)))
    selector.textSize = "larger"
    selector.highContrast = True
    selector.textSize = "larger"
    selector.textSize = "huge"
    assert seen == [("larger", False), ("larger", True)], "a repeat or an unknown size changes nothing"
    assert selector.textScale > 1.25
    again = ThemeSelector(memory, "switch2")
    assert (again.textSize, again.highContrast) == ("larger", True), "kept across a restart"
    selector.set("ps5")
    assert (selector.textSize, selector.highContrast) == ("normal", False), "each look keeps its own"
    selector.textSize = "large"
    selector.set("switch2")
    assert (selector.textSize, selector.highContrast) == ("larger", True)
    selector.textSize = "normal"
    selector.highContrast = False
    assert memory.has("switch2TextSize") is False and memory.has("switch2HighContrast") is False


def test_each_look_keeps_its_own_font(app, tmp_path):
    udsg, sst = tmp_path / "udsg.ttf", tmp_path / "sst.ttf"
    udsg.write_bytes(b"")
    sst.write_bytes(b"")
    memory = Memory(str(tmp_path / "memory.json"))
    selector = ThemeSelector(memory, "switch2")
    selector.fontPath = str(udsg)
    fonts = []
    selector.fontChanged.connect(lambda: fonts.append(selector.fontPath))
    assert selector.set("ps5") is True
    assert selector.entry == "ps5/theme.qml" and selector.frame is False
    assert fonts == [""] and selector.fontPath == ""
    selector.fontPath = str(sst)
    selector.boldFontPath = str(udsg)
    assert memory.get("ps5Font") == str(sst) and memory.get("ps5FontBold") == str(udsg) and memory.get("switch2Font") == str(udsg)
    selector.set("switch2")
    assert selector.fontPath == str(udsg) and selector.boldFontPath == "", "the bold file is the PS5's alone"


@pytest.mark.parametrize("name", LOOKS)
def test_a_look_s_sounds_load_before_the_api_has_a_theme(app, name):
    from PySide6.QtCore import QObject, QUrl
    from PySide6.QtQml import QQmlComponent, QQmlEngine

    sound = (host.QML_DIR / next(t["entry"] for t in THEMES if t["id"] == name)).parent / "sound"
    engine = QQmlEngine()
    bare = QObject()
    engine.rootContext().setContextProperty("api", bare)
    component = QQmlComponent(engine)
    component.setData(f'import QtQuick\nimport "{sound.as_uri()}"\nQtObject {{ property var out: Sound.overrides }}\n'.encode(), QUrl("file:///sound.qml"))
    obj = component.create()
    assert obj is not None, [e.toString() for e in component.errors()]
    assert read(obj, "out") == {}


def test_a_pool_started_on_a_folder_goes_back_to_its_bundled_sounds(app):
    from PySide6.QtCore import QUrl
    from PySide6.QtQml import QQmlComponent, QQmlEngine

    sounds = host.QML_DIR / "assets" / "sounds"
    engine = QQmlEngine()
    component = QQmlComponent(engine)
    qml = (
        f'import QtQuick\nimport "{(host.QML_DIR / "sound").as_uri()}"\n'
        f'SoundPool {{ dir: "{sounds.as_uri()}/"; poolSizes: ({{tick: 2}}); takes: ({{tick: 2}}); overrides: ({{tick: "{(sounds / "edge.wav").as_uri()}"}}) }}\n'
    )
    component.setData(qml.encode(), QUrl("file:///pool.qml"))
    pool = component.create()
    assert pool is not None, [e.toString() for e in component.errors()]
    pool.preload()

    def ticks():
        return [v["fx"].property("source").toString().rsplit("/", 1)[1] for v in pool.property("voices").toVariant()["tick"]]

    assert ticks() == ["edge.wav", "edge.wav"], "a folder's tick.wav stands for every take"
    pool.setProperty("overrides", {})
    assert ticks() == ["tick.wav", "tick-2.wav"], "an emptied folder hands the bundled sounds back"


def test_a_quick_second_press_plays_the_default_look_s_sound_on_another_voice(app):
    from PySide6.QtCore import QObject, QUrl
    from PySide6.QtQml import QQmlComponent, QQmlEngine

    engine = QQmlEngine()
    bare = QObject()
    engine.rootContext().setContextProperty("api", bare)
    component = QQmlComponent(engine)
    speaker = "QtObject { property url source; property bool playing; property int status: SoundEffect.Ready; property int restarts; function play() { restarts += playing; playing = true } }"
    qml = (
        f'import QtQuick\nimport QtMultimedia\nimport "{(host.QML_DIR / "sound").as_uri()}"\n'
        f"SoundPool {{ dir: Sound.dir; poolSizes: Sound.poolSizes; takes: Sound.takes; voice: Component {{ {speaker} }} }}\n"
    )
    component.setData(qml.encode(), QUrl("file:///pool.qml"))
    pool = component.create()
    assert pool is not None, [e.toString() for e in component.errors()]
    pool.preload()
    voices = read(pool, "voices")
    for fx in (v["fx"] for pool_ in voices.values() for v in pool_):
        assert Path(QUrl(fx.property("source").toString()).toLocalFile()).is_file(), fx.property("source").toString()
    for name, pool_ in voices.items():
        for _ in range(2):
            call(pool, "play", name)
            time.sleep(0.02)
        played = [v["fx"] for v in pool_ if v["fx"].property("playing")]
        assert len(played) == 2 and not any(v["fx"].property("restarts") for v in pool_), f"{name} restarted a playing voice"
        if name in read(pool, "takes"):
            heard = []
            for _ in range(3):
                for v in pool_:
                    v["fx"].setProperty("playing", False)
                call(pool, "play", name)
                time.sleep(0.02)
                heard += [v["fx"].property("source").toString() for v in pool_ if v["fx"].property("playing")]
            assert len(set(heard)) == 3, f"a slow run of {name} goes through its takes"
    sounds = host.QML_DIR / "assets" / "sounds"
    assert (sounds / "boot.wav").is_file() and (sounds / "shutter.wav").is_file()


@pytest.mark.slow
@pytest.mark.parametrize("name", LOOKS)
def test_a_look_s_generator_writes_its_shipped_sounds_again(name, tmp_path):
    if os.environ.get("UNIVERSE_TEST_PACKAGER"):
        pytest.skip("another libm may round a sample the other way")
    sounds = (host.QML_DIR / next(t["entry"] for t in THEMES if t["id"] == name)).parent / "assets" / "sounds"
    for script in sounds.glob("*.py"):
        shutil.copy(script, tmp_path)
    subprocess.run([sys.executable, "-E", "-s", str(tmp_path / "generate.py")], check=True, capture_output=True)
    made = sorted(p.name for p in tmp_path.glob("*.wav"))
    assert made == sorted(p.name for p in sounds.glob("*.wav"))
    assert [n for n in made if (tmp_path / n).read_bytes() != (sounds / n).read_bytes()] == []


def test_a_sound_folder_replaces_the_wavs_it_holds(app, tmp_path):
    memory = Memory(str(tmp_path / "memory.json"))
    selector = ThemeSelector(memory, "switch2")
    folder = tmp_path / "sounds"
    folder.mkdir()
    (folder / "ok.wav").write_bytes(b"")
    (folder / "Tick.WAV").write_bytes(b"")
    (folder / "notes.txt").write_text("")
    assert selector.soundFiles == {}
    selector.soundsPath = str(folder)
    assert memory.get("switch2Sounds") == str(folder)
    assert selector.soundFiles == {"tick": f"file://{folder}/Tick.WAV", "ok": f"file://{folder}/ok.wav"}
    selector.set("ps5")
    assert selector.soundsPath == "" and selector.soundFiles == {}
    selector.set("switch2")
    selector.soundsPath = str(tmp_path / "gone")
    assert selector.soundFiles == {}


DUSK = {"id": "dusk", "name": "Dusk", "entry": "/themes/dusk/theme.qml", "screenshot": "/themes/dusk/shot.png", "description": "", "incompatible": ""}
OLD = {**DUSK, "id": "old", "name": "Old", "incompatible": "written for extension api 9: this Universe reads api 2"}


def test_an_installed_theme_lists_beside_the_looks_and_one_for_another_universe_cannot_be_picked(app, tmp_path):
    memory = Memory(str(tmp_path / "memory.json"))
    memory.set("theme", "old")
    selector = ThemeSelector(memory, installed=lambda: [DUSK, OLD, {**DUSK, "id": "ps5"}, {**DUSK, "id": "universe"}])
    assert [t["id"] for t in selector.themes] == [*LOOKS, "dusk", "old"], "a built-in look keeps its id and its alias"
    assert next(t for t in selector.themes if t["id"] == "old")["unavailable"]
    assert selector.current == "reprise" and selector.takeNotice(), "remembered but unusable: the default look, with a notice"
    assert selector.takeNotice() == "", "said once"
    assert not memory.has("theme"), "and the next start does not try it again"
    memory.set("theme", "switch2")
    assert ThemeSelector(memory, "old", installed=lambda: [OLD]).current == "switch2", "an unusable --theme leaves the remembered look"
    assert selector.set("old") is False and selector.current == "reprise"
    assert selector.set("dusk") is True
    assert selector.entry == QUrl.fromLocalFile(DUSK["entry"]).toString()
    default = next(t for t in selector.themes if t["id"] == "reprise")
    assert (selector.overlay, selector.osd, selector.frame) == (default["overlay"], default["osd"], False), (
        "a theme that sets none of them gets the Universe look's"
    )
    assert (selector.ground, selector.accent) == (default["ground"], default["accent"])


def test_a_removed_theme_hands_over_to_the_default_look(app, tmp_path):
    memory = Memory(str(tmp_path / "memory.json"))
    shelf = [DUSK]
    selector = ThemeSelector(memory, installed=lambda: list(shelf))
    selector.set("dusk")
    listed = []
    selector.listChanged.connect(lambda: listed.append(True))
    shelf.clear()
    selector.rescan()
    assert listed and "dusk" not in [t["id"] for t in selector.themes]
    assert (selector.current, memory.get("theme")) == ("reprise", "reprise")
    assert selector.takeNotice()


def notice(look):
    """What the shared notices show now, as [text, error], or None."""
    from PySide6.QtQml import QQmlComponent

    component = QQmlComponent(look.engine)
    now = "Notices.current ? [Notices.current.text, Notices.current.error] : null"
    component.setData(
        f'import QtQuick\nimport "{(host.QML_DIR / "core").as_uri()}"\nQtObject {{ function now() {{ return {now}; }} }}\n'.encode(), QUrl("file:///probe.qml")
    )
    obj = component.create()
    assert obj is not None, [e.toString() for e in component.errors()]
    return call(obj, "now")


def test_a_theme_for_another_universe_is_listed_but_cannot_be_picked(look, api, fake):
    from PySide6.QtCore import QCoreApplication

    old = Path(fake.core.data_home()) / "extensions" / "theme" / "old"
    shutil.copytree(SAMPLE, old)
    (old / "theme.toml").write_text((SAMPLE / "theme.toml").read_text().replace('id = "sample"', 'id = "old"').replace("api = 2", "api = 9"))
    page = look.settings("themes")
    until(lambda: any(t["id"] == "old" for t in api.theme.themes), "the Themes section reads the installed themes")
    if look.stacked:
        at, row = until(lambda: next(((i, r) for i, r in enumerate(theme_rows(page)) if r.get("theme") == "old"), None), "listed")
        assert row["dim"] is True
        invoke(page, "activate", at, row)
        QCoreApplication.processEvents()
    else:
        at = [t["id"] for t in api.theme.themes].index("old")
        assert call(page, "themeItems")[at]["action"] == "", "its pick in the Theme menu picks nothing"
    assert api.theme.set("old") is False
    assert api.theme.current == look.name


@pytest.mark.slow
@pytest.mark.qt_log_ignore(r"broken/theme\.qml", extend=True)
def test_the_sample_theme_installs_from_a_folder_or_loads_from_the_config_home_switches_falls_back_when_broken_and_goes(api, fake, tmp_path):
    look = Look(api, "reprise")
    try:
        fake.core.extension_install(str(SAMPLE), True)
        api.theme.rescan()
        assert next(t for t in api.theme.themes if t["id"] == "sample")["unavailable"] == ""
        look.switch("sample")
        until(lambda: look.root.objectName() == "sampleTheme", "the sample's own tree is the look")

        broken = tmp_path / "broken"
        shutil.copytree(SAMPLE, broken)
        (broken / "theme.toml").write_text((SAMPLE / "theme.toml").read_text().replace('id = "sample"', 'id = "broken"'))
        (broken / "theme.qml").write_text("import QtQuick\nItem {\n")
        fake.core.extension_install(str(broken), True)
        api.theme.rescan()
        look.switch("broken")
        until(lambda: api.theme.current == "reprise", "a theme that fails to load falls back")
        assert api.memory.get("theme") == "reprise", "and the next start does not try it again"
        shown = until(lambda: notice(look), "with a notice")
        assert shown[1] is True, shown

        look.switch("sample")
        until(lambda: look.root.objectName() == "sampleTheme")
        fake.core.extension_remove("sample")
        api.theme.rescan()
        until(lambda: api.theme.current == "reprise", "removed, the default look takes over")
        assert "sample" not in [t["id"] for t in api.theme.themes]

        own = Path(fake.core.settings()["config_file"]).parent / "themes" / "sample"
        shutil.copytree(SAMPLE, own)
        api.theme.rescan()
        assert next(t for t in api.theme.themes if t["id"] == "sample")["unavailable"] == "", "a folder of the config home needs no install"
        look.switch("sample")
        until(lambda: look.root.objectName() == "sampleTheme", "the sample loads from where it lies")
        shutil.rmtree(own)
        api.theme.rescan()
        until(lambda: api.theme.current == "reprise", "its folder deleted, the default look takes over")
    finally:
        look.close()


@pytest.mark.slow
def test_home_held_on_the_pad_leaves_an_installed_theme_that_offers_no_way_back(api, fake, tmp_path, monkeypatch):
    from universe_ui import home

    monkeypatch.setattr(home, "ESCAPE_MS", 300)
    trap = tmp_path / "trap"
    shutil.copytree(SAMPLE, trap)
    (trap / "theme.toml").write_text((SAMPLE / "theme.toml").read_text().replace('id = "sample"', 'id = "trap"'))
    (trap / "theme.qml").write_text(
        'import QtQuick\nItem {\n    objectName: "trap"\n    focus: true\n    Keys.onPressed: function (event) { event.accepted = true; }\n}\n'
    )
    fake.core.extension_install(str(trap), True)
    api.theme.rescan()
    look = Look(api, "reprise")
    try:
        look.switch("trap")
        until(lambda: look.root.objectName() == "trap")
        pad = api.screens.controller
        pad.buttonPressed.emit("pad", "guide", True)
        pad.buttonPressed.emit("pad", "guide", False)
        assert api.theme.current == "trap", "a press is the theme's"
        pad.buttonPressed.emit("pad", "guide", True)
        until(lambda: api.theme.current == "reprise", "held, it gives way to the default look")
        pad.buttonPressed.emit("pad", "guide", False)
        assert api.memory.get("theme") == "reprise", "and is forgotten"
        assert until(lambda: notice(look), "with a notice")[1] is True
        api.theme.set("switch2")
        api.theme.escape()
        assert api.theme.current == "switch2", "a built-in look is never left so"
    finally:
        look.close()


def install(fake, tmp_path, ident, overlay=""):
    folder = tmp_path / ident
    shutil.copytree(SAMPLE, folder)
    (folder / "theme.toml").write_text((SAMPLE / "theme.toml").read_text().replace('id = "sample"', f'id = "{ident}"'))
    if overlay:
        (folder / "overlay.qml").write_text(f'import QtQuick\nItem {{\n    objectName: "{overlay}"\n}}\n')
    fake.core.extension_install(str(folder), True)


def test_an_installed_theme_draws_its_own_overlay_over_a_game_and_the_dock_without_one(api, fake, tmp_path):
    from PySide6.QtCore import QObject

    from universe_ui.themes import THEMES

    install(fake, tmp_path, "plain")
    install(fake, tmp_path, "owned", overlay="ownOverlay")
    api.theme.rescan()
    look = Look(api, "reprise")
    overlay = host.create_overlay(look.engine, look.window.size())
    api.home.attachOverlay(overlay)
    try:
        api.theme.set("plain")
        assert api.theme.overlay == THEMES[0]["overlay"]
        until(lambda: overlay.findChild(QObject, "dock") is not None, "a theme with no overlay.qml gets the Universe look's dock")
        api.theme.set("owned")
        assert api.theme.overlay.endswith("/owned/overlay.qml")
        until(lambda: overlay.findChild(QObject, "ownOverlay") is not None and overlay.findChild(QObject, "dock") is None, "its own overlay.qml replaces it")
    finally:
        overlay.close()
        look.close()


def test_home_pressed_over_a_game_opens_an_installed_theme_s_overlay(api, fake, tmp_path):
    install(fake, tmp_path, "plain")
    api.theme.rescan()
    look = Look(api, "reprise")
    overlay = host.create_overlay(look.engine, look.window.size())
    api.home.attachOverlay(overlay)
    try:
        api.theme.set("plain")
        fake.launch("mirrors-edge", "")
        until(lambda: api.home.shown == "game")
        api.home.guide(True)
        api.home.guide(False)
        assert api.home.open, "the theme's QML cannot open the overlay: the overlay window answers HOME"
        api.home.guide(True)
        api.home.guide(False)
        assert not api.home.open, "and HOME closes it again"
    finally:
        overlay.close()
        look.close()


def test_the_color_mode_row_redraws_the_switch_2_look_live(api):
    look = Look(api, "switch2")
    page = look.settings("themes")
    theme = theme_of(look.engine, "switch2")
    light = {name: theme(name) for name in ("ground", "text", "card", "ringInner")}
    window = look.window
    assert window.color().name() == light["ground"]
    modes = [r for r in theme_rows(page) if r.get("key") == "color_mode"]
    assert [r["mode"] for r in modes] == ["system", "light", "dark"] and modes[0]["value"] is True
    assert theme_rows(page)[0].get("heading") and theme_rows(page).index(modes[0]) < next(
        i for i, r in enumerate(theme_rows(page)) if r.get("action") == "theme"
    ), "the colour mode comes before the looks, as the Switch's Themes page has its two"

    rows = page.findChild(QObject, "settingsRows")
    look.press(Qt.Key.Key_Right)
    until(lambda: page.property("zone") == "rows", "Right from the sections reaches the rows")

    def choose(mode):
        at = next(i for i, r in enumerate(theme_rows(page)) if r.get("mode") == mode)
        step = Qt.Key.Key_Down if at > read(rows, "index") else Qt.Key.Key_Up
        for _ in range(len(theme_rows(page))):
            if read(rows, "index") == at:
                break
            look.press(step)
        assert read(rows, "index") == at, "the arrows reach the row"
        look.press(Qt.Key.Key_Return)

    choose("dark")
    until(lambda: api.theme.dark and theme("ground") != light["ground"], "Dark redraws the Theme at once")
    assert window.color().name() == theme("ground")
    assert all(theme(name) != was for name, was in light.items()), "the colours, and the focus ring's gap, all turn"
    assert api.theme.colorMode == "dark" and [r["value"] for r in theme_rows(page) if r.get("key") == "color_mode"] == [False, False, True]
    choose("light")
    until(lambda: not api.theme.dark and theme("ground") == light["ground"], "Light brings the colours back")
    choose("system")
    assert api.theme.colorMode == "system"
    look.close()


def _luminance(name):
    r, g, b = (int(name[i : i + 2], 16) / 255 for i in (1, 3, 5))
    lin = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in (r, g, b)]
    return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]


def _contrast(a, b):
    hi, lo = sorted((_luminance(a), _luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


@pytest.mark.parametrize("mode", ["light", "dark"])
def test_the_switch_2_danger_text_and_unselected_radio_ring_stay_legible_on_every_surface_in_both_modes(api, mode):
    look = Look(api, "switch2")
    api.theme.colorMode = mode
    theme = theme_of(look.engine, "switch2")
    for surface in ("dialog", "focusFill", "ground", "card"):
        assert _contrast(theme("danger"), theme(surface)) >= 4.0, f"the red of a dangerous choice on {surface}"
        if mode == "dark":
            assert _contrast(theme("radioRing"), theme(surface)) >= 3.0, f"an unselected radio's ring on {surface}"
    look.close()


def test_a_look_with_one_scheme_has_no_color_mode_row(api):
    for name in [t["id"] for t in THEMES if len(t["schemes"]) == 1]:
        look = Look(api, name)
        assert not [r for r in theme_rows(look.settings("themes")) if r.get("key") == "color_mode"], name
        look.close()


def test_no_page_of_the_switch_2_look_hard_codes_a_colour():
    import re

    literal = re.compile(r'"#[0-9a-fA-F]{3,8}"|Qt\.rgba\(\s*[\d.]+\s*,|"(?:white|black)"|Qt\.(?:darker|lighter)\(')
    root = host.QML_DIR / "switch2"
    offenders = [
        f"{p.relative_to(root)}:{n}"
        for p in root.rglob("*.qml")
        if p.name not in ("Theme.qml", "LookPicture.qml")
        for n, line in enumerate(p.read_text().splitlines(), 1)
        if literal.search(line)
    ]
    assert offenders == [], "a colour a mode change must redraw lives in Theme.qml"
