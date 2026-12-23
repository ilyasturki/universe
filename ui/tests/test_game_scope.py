import os

import pytest
from looks import LOOKS, adapter, current_row, held_notices, invoke, looks_with, read, settle
from PySide6.QtCore import QObject, QSize, Qt
from PySide6.QtQml import QQmlApplicationEngine
from PySide6.QtTest import QTest
from uitest import descendant, own, record, until

from universe_ui import host
from universe_ui.api import Api
from universe_ui.screens.network import FAKE as FAKE_NET
from universe_ui.screens.power import FAKE as FAKE_POWER

# The looks with quick settings over the game.
WITH_A_PANEL = looks_with(lambda look: look.PANEL)


def everyones(fake, key):
    return (fake.config()["set"].get("launch") or {}).get(key)


def game_settings(look, key):
    """The Technomancer's settings page, the cursor landed on `key`."""
    page = look.open("pages/GameSettingsPage.qml", {**look.game("the-technomancer"), "key": key})
    until(lambda: page.property("activeFocus") and current_row(page).get("key") == key, f"landed on {key}")
    return page


def glyphs(look, page):
    """The buttons on offer: the page's own in Reprise, the shell's (its dialogs and pickers too) on the stack looks."""
    return [h["glyph"] for h in read(look.root if look.stacked else page, "hints")]


def test_y_in_a_games_picker_gives_the_value_to_every_game_it_reaches(look, api, fake):
    page = game_settings(look, "launch.gamescope_scaler")
    told = record(api.screens.gameSettings.message)
    look.press(Qt.Key.Key_Return)
    until(lambda: "Y" in glyphs(look, page), "the picker offers all games on Y")
    look.press(Qt.Key.Key_Down, 2)
    look.press(Qt.Key.Key_F)
    until(lambda: everyones(fake, "gamescope_scaler") == "integer", "Y wrote the global value")
    assert own(fake, "gamescope_scaler") is None, "the game follows it"
    until(lambda: len(told) == 1)
    look.press(Qt.Key.Key_Return)
    until(lambda: "Y" in glyphs(look, page))
    look.press(Qt.Key.Key_Down)
    look.press(Qt.Key.Key_Return)
    until(lambda: own(fake, "gamescope_scaler") == "auto", "A keeps the pick to the game")
    assert everyones(fake, "gamescope_scaler") == "integer"


def test_a_typed_value_then_asks_which_games_it_is_for(look, fake):
    fake.core.set("the-technomancer", "launch.gamescope_args", "--expose-wayland")
    page = game_settings(look, "launch.gamescope_args")
    before = glyphs(look, page)
    look.press(Qt.Key.Key_Return)
    until(lambda: glyphs(look, page) != before, "the keyboard is up")
    look.press(look.SUBMIT)
    until(lambda: "Y" in glyphs(look, page), "done typing: this game on A, all games on Y")
    look.press(Qt.Key.Key_F)
    until(lambda: everyones(fake, "gamescope_args") == "--expose-wayland")
    assert own(fake, "gamescope_args") is None


def test_a_typed_value_for_all_games_given_up_leaves_the_next_one_asking(look, fake):
    fake.core.set("the-technomancer", "launch.gamescope_args", "--expose-wayland")
    page = game_settings(look, "launch.gamescope_resolution")
    before = glyphs(look, page)
    look.press(Qt.Key.Key_Return)
    until(lambda: "Y" in glyphs(look, page), "the picker offers all games on Y")
    picking = glyphs(look, page)
    look.press(Qt.Key.Key_Down, len(current_row(page)["choices"]) + 1)
    look.press(Qt.Key.Key_F)
    until(lambda: glyphs(look, page) not in (before, picking), "Y on Type a value…: the keyboard is up")
    look.press(look.GIVE_UP)
    until(lambda: glyphs(look, page) == before, "given up")
    page.setProperty("landKey", "launch.gamescope_args")
    invoke(page, "landNow")
    until(lambda: current_row(page).get("key") == "launch.gamescope_args")
    look.press(Qt.Key.Key_Return)
    until(lambda: glyphs(look, page) != before, "the keyboard is up")
    look.press(look.SUBMIT)
    until(lambda: "Y" in glyphs(look, page), "this game on A, all games on Y: nothing went to every game unasked")
    assert everyones(fake, "gamescope_args") is None
    look.press(Qt.Key.Key_Escape)


def test_a_switch_flips_here_on_a_and_for_every_game_from_the_options(look, api, fake):
    page = game_settings(look, "launch.mangohud")
    told = record(api.screens.gameSettings.message)
    before = glyphs(look, page)
    look.press(Qt.Key.Key_F1)
    until(lambda: glyphs(look, page) != before, "the options are up")
    look.press(Qt.Key.Key_Return)
    until(lambda: everyones(fake, "mangohud") is True, "the first option flips it for every game")
    assert own(fake, "mangohud") is None and len(told) == 1


def test_a_value_only_the_game_holds_offers_no_other_games(look):
    page = game_settings(look, "launch.runner")
    before = glyphs(look, page)
    look.press(Qt.Key.Key_Return)
    until(lambda: glyphs(look, page) != before, "the picker is up")
    assert "Y" not in glyphs(look, page), "the runner is the game's alone"
    look.press(Qt.Key.Key_Escape)


@pytest.fixture
def overlay(look, api):
    """The overlay the look's quick settings draw on over the game, the session stopped at the end."""
    layer = host.create_overlay(look.engine, look.window.size())
    api.home.attachOverlay(layer)
    layer.show()
    settle(layer)
    yield layer
    if api.universe.currentSession is not None:
        api.home.stop()
        until(lambda: api.universe.currentSession is None)
    layer.close()


def land(api, look, overlay, group, row):
    """Opens the quick settings over the running game on one row of a group: (panel, the scope line)."""
    api.home.openDock()
    overlay.requestActivate()
    until(overlay.isActive)
    panel = overlay.findChild(QObject, look.PANEL)
    until(lambda: panel.property("open") is True)
    look.quick_row(overlay, panel, group, row)
    return panel, overlay.findChild(QObject, look.SCOPE)


@pytest.mark.parametrize("source", ["manual", "gone-store"], ids=["added-by-hand", "add-on-removed"])
def test_home_over_a_game_with_no_store_to_ask_then_quit_posts_no_notice(look, overlay, api, fake, source):
    fake.core._game("mirrors-edge")["source"] = source
    fake.libraryChanged.emit(["mirrors-edge"])
    posted, _clear = held_notices(look.engine)

    def errors():
        return [n["text"] for n in posted() if n["error"]]

    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game")
    assert api.allGames.byId("mirrors-edge").property("source") == source
    api.home.openDock()
    overlay.requestActivate()
    until(overlay.isActive)
    if look.PANEL:
        panel = overlay.findChild(QObject, look.PANEL)
        until(lambda: panel.property("open") is True)
    settle(overlay)
    assert not errors(), "HOME over the game"
    api.home.stop()
    until(lambda: api.universe.currentSession is None)
    settle(look.window)
    assert not errors(), "back home after quitting"


@pytest.mark.parametrize("look", ["steam"], indirect=True)
def test_the_steam_menu_over_the_game_has_two_columns(look, overlay, api, fake):
    fake.launch("batman-arkham-origins", "")
    until(lambda: api.home.shown == "game")
    api.home.openDock()
    overlay.requestActivate()
    until(overlay.isActive)
    menu = overlay.findChild(QObject, "mainMenu")
    until(lambda: menu.property("slide") == 1 and menu.property("activeFocus"), "the menu is in")

    def on():
        return menu.property("entries").toVariant()[menu.property("index")]["id"]

    for _ in range(12):
        QTest.keyClick(overlay, Qt.Key.Key_Down)
    assert on() == "exit", "down stays in the game's column"
    if where := os.environ.get("UNIVERSE_TEST_SHOTS"):
        settle(overlay)
        overlay.grabWindow().save(os.path.join(where, "steam-menu-over-game.png"))
    QTest.keyClick(overlay, Qt.Key.Key_Left)
    assert on() == "home", "left reaches the places"
    if where:
        rail = descendant(menu, "menuEntry-home")
        until(lambda: rail.property("width") >= menu.property("sideWidth") - 1)
        settle(overlay)
        overlay.grabWindow().save(os.path.join(where, "steam-menu-over-game-rail.png"))
    QTest.keyClick(overlay, Qt.Key.Key_Right)
    assert on() == "resume"
    QTest.keyClick(overlay, Qt.Key.Key_Return)
    until(lambda: not api.home.open, "A resumes the game")


@pytest.mark.parametrize("look", WITH_A_PANEL, indirect=True)
def test_pause_on_home_is_the_games_and_y_gives_it_to_every_game(look, overlay, api, fake):
    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game")
    panel, scope = land(api, look, overlay, look.PAUSE_GROUP, "pause")
    until(lambda: scope.property("visible") is True, "the panel says the setting is this game's and Y gives it to all")
    if where := os.environ.get("UNIVERSE_TEST_SHOTS"):
        until(lambda: panel.property("shown") is True and scope.property("opacity") == 1)
        settle(overlay)
        overlay.grabWindow().save(os.path.join(where, f"quick-settings-{look.name}.png"))
    QTest.keyClick(overlay, Qt.Key.Key_Return)
    until(lambda: own(fake, "pause_on_home", "mirrors-edge") is not None, "a flip is this game's")
    picked = own(fake, "pause_on_home", "mirrors-edge")
    QTest.keyClick(overlay, Qt.Key.Key_F)
    until(lambda: everyones(fake, "pause_on_home") is not None, "Y: every game's")
    assert own(fake, "pause_on_home", "mirrors-edge") is None and everyones(fake, "pause_on_home") == picked, "the game follows it"


@pytest.mark.parametrize("look", WITH_A_PANEL, indirect=True)
def test_the_hud_and_the_frame_limit_change_the_running_game_alone(look, overlay, api, fake):
    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game")
    panel, scope = land(api, look, overlay, "perf", "fps")
    was = fake.core.runtime()["fps_limit"]
    QTest.keyClick(overlay, Qt.Key.Key_Right)
    until(lambda: fake.core.runtime()["fps_limit"] != was, "a step reaches the running game")
    QTest.keyClick(overlay, Qt.Key.Key_F)
    target = panel.property(look.PANEL_CURSOR)
    panel.setProperty(look.PANEL_CURSOR, target - 1)
    QTest.keyClick(overlay, Qt.Key.Key_Return)
    until(lambda: fake.core.runtime()["mangohud"] is True, "A shows the HUD")
    assert not scope.property("visible"), "no line saying the setting is this game's, no Y for every game"
    assert own(fake, "fps_limit", "mirrors-edge") is None and everyones(fake, "fps_limit") is None, "no setting written, Y or not"
    assert own(fake, "mangohud", "mirrors-edge") is None and everyones(fake, "mangohud") is None


@pytest.mark.parametrize("look", WITH_A_PANEL, indirect=True)
def test_a_decks_control_set_in_a_game_is_its_own_until_y_makes_it_the_machines(monkeypatch, look, overlay, api, fake):
    monkeypatch.setenv("UNIVERSE_DECK", "oled")
    api.system.reload()
    until(lambda: (api.system.control("tdp") or {}).get("value") == "15")

    def own_tdp():
        return (fake.game("mirrors-edge").get("system") or {}).get("tdp") or None

    def watts():
        return api.system.control("tdp")["value"]

    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game")
    _panel, scope = land(api, look, overlay, "system", "sys_tdp")
    until(lambda: scope.property("visible") is True, "the panel says the control is this game's and Y gives it to the machine")
    QTest.keyClick(overlay, Qt.Key.Key_Left)
    until(lambda: own_tdp() == "14", "a step is this game's")
    api.home.stop()
    until(lambda: api.universe.currentSession is None and watts() == "15", "its end puts the machine's own back")
    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game" and watts() == "14", "its next launch brings the game's back")
    _panel, scope = land(api, look, overlay, "system", "sys_tdp")
    until(lambda: scope.property("visible") is True, "the panel says the control is this game's and Y gives it to the machine")
    QTest.keyClick(overlay, Qt.Key.Key_F)
    until(lambda: own_tdp() is None, "Y: the game lets its own go")
    api.home.stop()
    until(lambda: api.universe.currentSession is None)
    assert watts() == "14", "the machine's own now, kept after the game"


@pytest.fixture
def alone(request, fake, rendered_looks, tmp_path, monkeypatch):
    """`universe-ui --overlay` on the look `request.param`, over a game launched before it as Universe Desktop does: (api, overlay)."""
    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-1")
    fake.core.launch("mirrors-edge", "")
    until(lambda: fake.currentSession, "the session is found")
    api = Api(fake, memory_path=str(tmp_path / "overlay.json"), power_root=FAKE_POWER, net_root=FAKE_NET, overlay_only=True)
    api.theme.set(request.param)
    engine = QQmlApplicationEngine()
    engine.rootContext().setContextProperty("api", api)
    layer = host.create_overlay(engine, QSize(1280, 720))
    api.keys.watch(layer)
    api.home.attachOverlay(layer)
    settle(layer)
    yield api, layer
    layer.close()
    api.shutdown()


def home_press(api):
    api.home.guide(True)
    api.home.guide(False)


@pytest.mark.parametrize("alone", LOOKS, indirect=True)
def test_alone_over_a_desktop_launch_home_opens_the_quick_settings_without_pause_and_their_home_raises_the_app(alone, fake):
    api, overlay = alone
    name = api.theme.current
    assert api.home.shown == "game" and not api.home.pausable
    home_press(api)
    look = adapter(name)
    if look.PANEL is None:
        until(lambda: fake.core.app_summons == 1, "no quick settings in this look: HOME brings up the app that launched")
        assert not api.home.open
        return
    panel = overlay.findChild(QObject, look.PANEL)
    until(lambda: panel.property("open") is True, "HOME opens them over the game")
    look.quick_group(panel, look.PAUSE_GROUP)
    rows = look.quick_rows(panel)
    assert rows and "pause" not in rows, "no Pause on HOME: it would freeze the gamescope that paints them"
    look.quick_home(panel)
    until(lambda: fake.core.app_summons == 1 and not api.home.open, "Home closes them and brings up the app that launched")
    home_press(api)
    until(lambda: panel.property("open") is True)
    api.home.stop()
    until(lambda: fake.currentSession is None, "Quit stops the game where it is")
    assert fake.core.frozen is False and fake.core.frames == 0 and api.home.frame == "", "nothing frozen, no frame taken for a flip"


@pytest.mark.parametrize("alone", ["switch2"], indirect=True)
def test_alone_over_a_desktop_launch_a_home_hold_opens_switch2_quick_settings_and_b_closes_them(alone, fake, monkeypatch):
    from universe_ui import home as home_module

    api, overlay = alone
    monkeypatch.setattr(home_module, "HOLD_MS", 100)
    monkeypatch.setitem(api.theme._current, "hold_ms", 150)
    api.home.guide(True)
    assert not api.home.open and fake.core.app_summons == 0, "the press waits to learn whether it is a hold"
    until(lambda: api.home.open, "held, HOME opens Quick Settings over the game")
    api.home.guide(False)
    assert api.home.open and fake.core.app_summons == 0, "the release of a hold is no tap"
    panel = overlay.findChild(QObject, "quickSettings")
    overlay.requestActivate()
    until(lambda: panel.property("activeFocus"))
    rows = [r["id"] for r in read(panel, "rows")]
    assert {"vol", "shot"} <= set(rows) and "pause" not in rows, "no Pause on HOME: it would freeze the gamescope that paints them"
    QTest.keyClick(overlay, Qt.Key.Key_Escape)
    until(lambda: not api.home.open, "B closes them")
    api.home.guide(True)
    until(lambda: api.home.open)
    api.home.guide(False)
    home_press(api)
    until(lambda: not api.home.open, "a tap of HOME closes them too")
    home_press(api)
    until(lambda: fake.core.app_summons == 1, "and a tap with them shut raises the app that launched")
