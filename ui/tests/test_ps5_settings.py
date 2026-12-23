import json
import shutil

import pytest
from looks import FocusTrace, Look, invoke, put_pad_offer_aside
from looks import read as value
from looks import settle as draw_frame
from PySide6.QtCore import Q_ARG, QMetaObject, QObject, Qt, QUrl
from PySide6.QtMultimedia import QAudioBufferOutput, QMediaPlayer
from PySide6.QtQml import QQmlComponent, qmlEngine
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest
from uitest import record, settle, until

from universe_ui import host
from universe_ui.screens.controller import FakeWatcher


@pytest.fixture
def ps5(api):
    shown = Look(api, "ps5")
    warnings = []
    shown.engine.warnings.connect(lambda ws: warnings.extend(w.toString() for w in ws))
    yield shown.window, shown.root, warnings
    seen = list(warnings)
    shown.close()
    assert seen == [], "no QML warning"


def click(window, key, times=1):
    for _ in range(times):
        QTest.keyClick(window, key)


def push(root, source, args):
    QMetaObject.invokeMethod(root, "push", Q_ARG("QVariant", source), Q_ARG("QVariant", args))
    return until(lambda: (top := root.property("topPage")) is not None and top.property("activeFocus") and top)


def glyphs(page):
    return {h["glyph"] for h in value(page, "hints")}


def sections(page):
    return [s["label"] for s in value(page, "sections")]


def focused_row(page):
    return next((value(rows, "currentRow") for rows in page.findChildren(QQuickItem, "settingsRows") if rows.property("cursorShown")), None)


def test_home_screen_music_pauses_and_its_setting_persists(ps5, tmp_path):
    window, root, _warnings = ps5
    home = root.findChild(QQuickItem, "homePage")
    player = root.findChild(QMediaPlayer, "homeMusic")
    output = QAudioBufferOutput(player)
    player.setAudioBufferOutput(output)
    playing = QMediaPlayer.PlaybackState.PlayingState
    paused = QMediaPlayer.PlaybackState.PausedState

    def open_settings():
        if home.property("zone") == "rail":
            click(window, Qt.Key.Key_Up)
        click(window, Qt.Key.Key_Right, 3 - home.property("barIndex"))
        click(window, Qt.Key.Key_Return)
        page = until(lambda: root.property("topPage"), "Settings opened from home")
        assert page.objectName() == "settingsPage"
        until(lambda: page.property("activeFocus"))
        return page

    def vertical(delta):
        click(window, Qt.Key.Key_Up if delta < 0 else Qt.Key.Key_Down, abs(delta))

    def open_music():
        page = open_settings()
        appearance = [s["id"] for s in value(page, "sections")].index("themes")
        vertical(appearance - page.property("section"))
        click(window, Qt.Key.Key_Return)
        part, row = next(
            (i, j)
            for i, group in enumerate(value(page, "parts"))
            for j, entry in enumerate(r for r in group["rows"] if not r.get("heading"))
            if entry.get("key") == "home_music"
        )
        vertical(part)
        click(window, Qt.Key.Key_Right)
        vertical(row)
        until(lambda: (focused_row(page) or {}).get("key") == "home_music")
        return page

    until(lambda: player.playbackState() == playing and player.hasAudio() and player.position() > 0, "music plays on home by default")
    trace = FocusTrace(window)
    open_settings()
    until(lambda: player.playbackState() == paused, "Settings pauses music")
    position = player.position()
    draw_frame(window)
    assert player.position() == position > 0
    click(window, Qt.Key.Key_Escape)
    until(lambda: player.playbackState() == playing, "home resumes music")
    assert player.position() >= position
    until(lambda: player.position() > position, "the resumed clock advances")
    assert trace.stop().foreign("homePage", "settingsPage") == []

    page = open_music()
    assert focused_row(page)["value"] is True
    click(window, Qt.Key.Key_Return)
    assert json.loads((tmp_path / "memory.json").read_text())["homeMusic"] is False
    click(window, Qt.Key.Key_Escape, 3)
    until(lambda: root.property("onHome") and home.property("activeFocus"))
    assert player.source().isEmpty() and player.playbackState() == QMediaPlayer.PlaybackState.StoppedState

    page = open_music()
    assert focused_row(page)["value"] is False
    click(window, Qt.Key.Key_Return)
    assert focused_row(page)["value"] is True and player.source().isEmpty()
    click(window, Qt.Key.Key_Escape, 3)
    until(lambda: player.playbackState() == playing and player.position() > 0, "music plays on home again")


def test_a_section_that_is_one_page_opens_it_straight_away(ps5):
    window, root, _warnings = ps5
    page = push(root, "pages/SettingsPage.qml", {})
    roots = until(lambda: page.findChild(QQuickItem, "rootList"))
    roots.setProperty("index", [s["id"] for s in value(page, "sections")].index("controllers"))
    click(window, Qt.Key.Key_Return)
    top = until(lambda: (t := root.property("topPage")) is not page and t)
    assert top.property("activeFocus") is True and top.objectName() == "controllersPage"
    click(window, Qt.Key.Key_Escape)
    until(lambda: root.property("topPage") == page and page.property("level") == "root", "B lands back on the sections")


def test_settings_artwork_lists_every_game_and_fetches_the_missing_art(ps5):
    _window, root, _warnings = ps5
    page = push(root, "pages/SettingsPage.qml", {"section": "artwork"})
    until(lambda: page.property("sectionId") == "artwork" and page.property("level") == "section")
    assert until(lambda: value(page, "content"))[0]["action"] == "artwork-fetch"
    until(lambda: [r for r in value(page, "content") if r.get("action") == "artwork-game"], "a row per game, the ones missing art first")


def test_a_runner_form_keeps_its_cards_when_y_shows_the_advanced_rows(ps5, api):
    window, root, _warnings = ps5
    form = api.screens.runner
    page = push(root, "pages/FormPage.qml", {"runner": "proton"})
    cards = until(lambda: sections(page))
    assert cards == [g["title"] for g in form.groups] and form.showAdvanced is False
    assert page.property("strip") is True, "a form is no screen of the console's: the hints strip shows"
    click(window, Qt.Key.Key_F)
    until(lambda: form.showAdvanced is True and sections(page) == cards, "Y: the cards stay")
    click(window, Qt.Key.Key_Right)
    click(window, Qt.Key.Key_Down, 3)
    row = until(lambda: (r := value(page, "currentRow")) and r["key"] == "gamescope" and r)
    assert row["origin"] == "default" and glyphs(page) == {"Y", "X", "B", "A"}, "config.toml leaves gamescope to its default"
    click(window, Qt.Key.Key_Return)
    until(lambda: form.rows[row["form"]]["origin"] == "runner", "toggling the inherited switch sets it on the runner")
    click(window, Qt.Key.Key_I)
    until(lambda: form.rows[row["form"]]["origin"] == "default", "X clears it back")
    click(window, Qt.Key.Key_Escape, 2)
    page = push(root, "pages/FormPage.qml", {"source": "gog"})
    until(lambda: sections(page) == [g["title"] for g in api.screens.source.groups] and glyphs(page) == {"Y", "B", "A"})


def test_a_module_form_toggles_the_module(ps5, api):
    window, root, _warnings = ps5
    page = push(root, "pages/FormPage.qml", {"module": "capture"})
    until(lambda: sections(page))
    click(window, Qt.Key.Key_Right)
    row = until(lambda: (r := value(page, "currentRow")) and r["key"] == "enabled" and r)
    assert row["value"] is True
    click(window, Qt.Key.Key_Return)
    until(lambda: api.screens.module.rows[row["form"]]["value"] is False, "A on the switch turns the module off")
    click(window, Qt.Key.Key_Return)
    until(lambda: api.screens.module.rows[row["form"]]["value"] is True)


@pytest.mark.parametrize(
    ("query", "section", "field", "want", "inside"),
    [("mangohud", "launch", "key", "launch.mangohud", True), ("switch", "themes", "theme", "switch2", False)],
    ids=["from-settings", "from-outside"],
)
def test_the_settings_search_lands_on_its_hit(ps5, api, query, section, field, want, inside):
    window, root, _warnings = ps5
    settings = push(root, "pages/SettingsPage.qml", {}) if inside else None
    push(root, "pages/SettingsSearchPage.qml", {})
    search = api.screens.search
    until(lambda: search.ready)
    search.query = query
    until(lambda: search.count > 0)
    click(window, Qt.Key.Key_F1)
    click(window, Qt.Key.Key_Return)
    until(lambda: root.property("depth") == 1 and root.property("topPage").property("sectionId") == section, "the search went, Settings took the hit")
    top = root.property("topPage")
    assert settings in (None, top), "the Settings under the search took it"
    until(lambda: top.property("level") == "section" and top.property("zone") == "rows")
    until(lambda: (focused_row(top) or {}).get(field) == want)


def test_settings_holds_storage_and_the_search_lands_there(ps5, api):
    window, root, _warnings = ps5
    page = push(root, "pages/SettingsPage.qml", {})
    assert "storage" in [s["id"] for s in value(page, "sections")], "Storage is a section of Settings"
    push(root, "pages/SettingsSearchPage.qml", {})
    search = api.screens.search
    until(lambda: search.ready)
    search.query = "storage"
    until(lambda: search.count > 0)
    click(window, Qt.Key.Key_F1)
    click(window, Qt.Key.Key_Return)
    until(lambda: root.property("topPage").objectName() == "storagePage", "the hit opens Storage, over the Settings that took it")
    until(lambda: "root:games" in [r["key"] for r in api.screens.storage.rows])


def test_the_offered_walk_mutes_the_rows_and_enter_keeps_what_it_set_up_where_escape_undoes_it(ps5, api, fake):
    window, root, _warnings = ps5
    family = "8bitdo-pro-3"
    screen = api.screens.controller
    screen.restart_ms = 0
    watcher = FakeWatcher(family)
    screen.start(watcher)
    until(lambda: root.property("modal") is True, "a family never set up: the walk is offered")
    click(window, Qt.Key.Key_Return)
    page = until(lambda: (top := root.property("topPage")) is not None and top.property("walking") is True and screen.walking and top)
    assert value(page, "hints") == [], "the walk's own line says what to press"
    assert focused_row(page) is None, "the pad is muted: the keys answer the walk, not the rows"

    def south():
        return next(s["codes"] for s in screen._families()[family]["slots"] if s["id"] == "south")

    # The core moves the code as the watcher learns it.
    def learn(code):
        fake._core.set_controller_button(family, "south", [code])
        watcher.emit({"event": "learned", "family": family, "slot": "south", "code": code, "from": None})

    learn("BTN_EAST")
    click(window, Qt.Key.Key_Return)
    until(lambda: not screen.walking and (focused_row(page) or {}).get("key") == "walk", "Enter ends the walk, back on the row it started from")
    assert south() == ["BTN_EAST"], "Enter keeps what the walk set up"
    click(window, Qt.Key.Key_Return)
    until(lambda: screen.walking)
    learn("BTN_WEST")
    click(window, Qt.Key.Key_Escape)
    until(lambda: not screen.walking and south() == ["BTN_EAST"], "Escape puts back what the walk changed")
    until(lambda: (focused_row(page) or {}).get("key") == "walk")


def test_a_launch_missing_its_runner_asks_to_install_then_plays(ps5, api, fake):
    window, root, _warnings = ps5
    game = fake.addGame("rpcs3", "/games/Demons Souls/PS3_GAME/USRDIR/EBOOT.BIN", "Demons Souls")
    components = api.screens.components
    components.load()
    settle(components)
    fake.launchFailed.emit(game, f"{game}: RPCS3 not found (install it or set runners.rpcs3.exe)")
    dialog = root.findChild(QObject, "dialog")
    until(lambda: dialog.property("open") is True)
    finished = record(fake.jobFinished)
    click(window, Qt.Key.Key_Return)
    until(lambda: components.job is not None, "Install and Play is the default")
    until(lambda: finished)
    until(lambda: root.property("launching") is True, "in, the game starts again")


def test_the_components_tools_open_their_options(ps5, api):
    window, root, _warnings = ps5
    page = push(root, "pages/SettingsPage.qml", {"section": "components"})
    settle(api.screens.components)
    until(lambda: page.property("sectionId") == "runners" and page.property("level") == "section")
    parts = until(lambda: (p := value(page, "parts")) and any(r.get("component") == "gamescope" for r in p[-1]["rows"]) and p)
    tools = parts[-1]["rows"]
    assert [r["component"] for r in tools] == ["gpu-screen-recorder", "gamescope"] and all(r["action"] == "component" for r in tools)
    page.setProperty("part", len(parts) - 1)
    click(window, Qt.Key.Key_Right)
    row = until(lambda: (r := focused_row(page)) and r.get("component") == "gpu-screen-recorder" and r)
    click(window, Qt.Key.Key_Return)
    popup = root.findChild(QObject, "popup")
    until(lambda: popup.property("open") is True)
    assert len(value(popup, "items")) == len(api.screens.components.actions(row["component"]))


def test_a_doctor_check_an_install_fixes_asks_then_installs(ps5, api, fake):
    window, root, _warnings = ps5
    fake.addGame("rpcs3", "/games/Demons Souls/PS3_GAME/USRDIR/EBOOT.BIN", "Demons Souls")
    page = push(root, "pages/SettingsPage.qml", {"section": "doctor"})
    settle(api.screens.components)
    row = until(lambda: next((r for r in value(page, "content") if r.get("component") == "rpcs3"), None))
    rows = value(page, "content")
    assert [r for r in rows if r.get("type") == "action"] == [row], "a check no install fixes stays a check"
    invoke(page, "activate", rows.index(row), row)
    dialog = root.findChild(QObject, "dialog")
    until(lambda: dialog.property("open") is True)
    assert "0.0.42-20069-3fa07db7" in dialog.property("message"), "the listing is in: the question names the build"
    finished = record(fake.jobFinished)
    click(window, Qt.Key.Key_Return)
    until(lambda: api.screens.components.job is not None, "the first press installs")
    until(lambda: finished)


def test_the_controllers_page_names_an_unknown_button_and_b_leaves_the_test_on_its_row(ps5, api):
    window, root, _warnings = ps5
    screen = api.screens.controller
    screen.restart_ms = 0
    watcher = FakeWatcher("dualsense-edge")
    screen.start(watcher)
    until(lambda: screen.current)
    page = push(root, "pages/ControllersPage.qml", {})
    notice = page.findChild(QObject, "unknownButton")
    watcher.emit({"event": "unknown", "id": screen.current, "code": "BTN_TRIGGER_HAPPY1"})
    until(lambda: page.property("unknownCode") == "BTN_TRIGGER_HAPPY1" and notice.property("visible") is True)
    put_pad_offer_aside(window)
    until(lambda: (focused_row(page) or {}).get("key") == "test")
    click(window, Qt.Key.Key_Return)
    until(lambda: screen.testing and page.property("testing") is True)
    watcher.axis("rt", 0.4)
    assert value(page, "inputs") == [], "a trigger logs once it passes half"
    watcher.axis("rt", 0.6)
    watcher.axis("rt", 0.9)
    watcher.press("south", True)
    watcher.press("south", False)
    for name, pushed in [("ly", -0.4), ("lx", 0.7), ("lx", 0), ("ly", 0), ("ly", 0.6), ("lx", -0.6)]:
        watcher.axis(name, pushed)
    inputs = value(page, "inputs")
    assert [e["slot"] for e in inputs] == ["ls", "ls", "south", "rt"], "newest first; a release, a held pull and a push back to rest log nothing new"
    assert inputs[3]["dt"] is None and all(e["dt"] is not None for e in inputs[:3])
    click(window, Qt.Key.Key_Escape)
    until(lambda: not screen.testing and (focused_row(page) or {}).get("key") == "test", "B leaves the test on its row")


def label_font(root, text, bold):
    """The family the look's Label sets `text` in, made in the look's own engine (its Theme singleton)."""
    ui = (host.QML_DIR / "ps5" / "ui").as_uri()
    component = QQmlComponent(qmlEngine(root))
    component.setData(f'import QtQuick\nimport "{ui}"\nLabel {{ text: "{text}"; bold: {str(bold).lower()} }}\n'.encode(), QUrl("file:///probe.qml"))
    label = component.create()
    assert label is not None, [e.toString() for e in component.errors()]
    family = label.property("font").family()
    label.deleteLater()
    return family


def test_the_font_rows_take_the_console_s_pair_one_file_per_weight(ps5, api, tmp_path):
    window, root, _warnings = ps5
    assert (label_font(root, "Play", False), label_font(root, "Play", True)) == ("Hind", "Hind")
    assert label_font(root, "Ещё", False) == "Source Sans 3", "Hind has no Cyrillic: Source Sans 3 sets it"
    fonts = tmp_path / "fonts"
    fonts.mkdir()
    shutil.copy(host.QML_DIR / "assets/fonts/Archivo-Regular.ttf", fonts / "a-light.ttf")
    shutil.copy(host.QML_DIR / "ps5/assets/fonts/SourceSans3-Semibold.ttf", fonts / "b-bold.ttf")
    page = push(root, "pages/SettingsPage.qml", {"section": "themes"})
    parts = until(lambda: (p := value(page, "parts")) and any(r.get("key") == "font_file" for part in p for r in part["rows"]) and p)
    page.setProperty("part", next(i for i, part in enumerate(parts) if any(r.get("key") == "font_file" for r in part["rows"])))
    click(window, Qt.Key.Key_Right)
    folder = root.findChild(QObject, "folder")
    for key, nth, path in (("font_file", 1, "fontPath"), ("font_bold_file", 2, "boldFontPath")):
        until(lambda key=key: (focused_row(page) or {}).get("key") == key)
        click(window, Qt.Key.Key_Return)
        until(lambda: folder.property("open") is True)
        api.screens.paths.go(str(fonts))
        until(lambda: len(value(folder, "entries")) == 2)
        click(window, Qt.Key.Key_Down, nth)
        click(window, Qt.Key.Key_Return)
        until(lambda path=path: api.theme.property(path) != "")
        click(window, Qt.Key.Key_Down)
    stored = json.loads((tmp_path / "memory.json").read_text())
    assert (stored["ps5Font"], stored["ps5FontBold"]) == (str(fonts / "a-light.ttf"), str(fonts / "b-bold.ttf"))
    until(lambda: (label_font(root, "Play", False), label_font(root, "Play", True)) == ("Archivo", "Source Sans 3"))
    assert label_font(root, "Ещё", False) == "Archivo", "an owner's light file sets every script"
