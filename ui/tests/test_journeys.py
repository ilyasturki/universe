"""What a user does, end to end: the UI driven by keys on the real in-process core, over a sealed profile. The stores are their
shims, the user's systemd a private bus's, the game tools/sample's."""

import base64
import contextlib
import fcntl
import json
import os
import signal
import socket
import subprocess
import sys
import tomllib
from pathlib import Path

import pytest
from looks import DIALOG, LOOKS, MENU, FocusTrace, Look, current_row, held_notices, read, settle
from PySide6.QtCore import QObject, Qt
from PySide6.QtTest import QTest
from uitest import descendant, pump, record, type_name, until

universe_core = pytest.importorskip("universe_core")
# Each starts the real core's processes (a store source, a private bus, its systemd): load stretches any of them past the budget.
pytestmark = pytest.mark.slow

PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")
ROOT = Path(__file__).resolve().parents[2]
TESTS = Path(__file__).parent
needs_tree = pytest.mark.skipif(not (ROOT / "tools" / "sample").is_file(), reason="the flake's check copies no tools/: no sample game")

CONFIG = """schema = 1
[desktop]
profile = "none"
keep_awake = false
[saves]
auto_backup = false
[modules]
enabled = []
[launch]
gamescope = false
hide_cursor = false
mangohud = false
[sources]
enabled = ["gog"]
[sources.gog]
games_dir = "{root}/games"
scan_dirs = "{root}/GOG Games"
"""
# What the launcher's own environment would hand a game it starts outside the profile's control.
HOST_VARS = ("DISPLAY", "WAYLAND_DISPLAY", "SWAYSOCK", "HYPRLAND_INSTANCE_SIGNATURE", "NIRI_SOCKET", "GAMESCOPE_WAYLAND_DISPLAY", "SteamGameId")
HOST_VARS += ("UNIVERSE_SESSION", "UNIVERSE_OWN_GAMESCOPE", "XDG_CURRENT_DESKTOP", "NO_PROXY", "no_proxy")


def closed_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Journey:
    """A sealed profile under `root` and, once `start`ed, the real core with the UI on it."""

    def __init__(self, root, units_log):
        self.root = root
        self.data, self.config, self.state = root / "data", root / "config", root / "state"
        self.home = root / "home"
        self.units_log = units_log
        self.look = self.api = self.client = None

    def write(self, rel, content):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        (path.write_bytes if isinstance(content, bytes) else path.write_text)(content)
        return path

    def game(self, ident):
        return tomllib.loads((self.data / "games" / ident / "game.toml").read_text())

    def sessions(self, ident):
        path = self.data / "games" / ident / "sessions.jsonl"
        return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

    def units(self):
        """What the user's systemd was asked to start, and how each game unit's ExecStopPost ended."""
        return [json.loads(line) for line in self.units_log.read_text().splitlines()] if self.units_log.exists() else []

    def games_started(self):
        return [u for u in self.units() if "argv" in u and u["unit"].startswith("universe-game-")]

    def sample(self):
        """tools/sample's game in the library, as `just sample` puts it there."""
        subprocess.run([ROOT / "tools" / "sample", "install"], check=True, capture_output=True)
        return "sample-game"

    def start(self, onboarded=True, look="reprise"):
        from universe_ui.api import Api
        from universe_ui.screens.network import FAKE as FAKE_NET
        from universe_ui.screens.power import FAKE
        from universe_ui.universe_client import CoreClient

        core = universe_core.Core()
        if onboarded:
            core.mark_onboarded()
        self.client = CoreClient(core)
        self.api = Api(self.client, memory_path=str(self.root / "memory.json"), power_root=FAKE, net_root=FAKE_NET)
        self.look = Look(self.api, look)
        return self.look

    def quit_ui(self):
        """The launcher closed, the profile and the user's systemd left as they are."""
        if self.look is not None:
            self.look.close()
        if self.api is not None:
            self.api.shutdown()
        if self.client is not None:
            self.client.shutdown()
        self.look = self.api = self.client = None

    def close(self):
        self.quit_ui()
        for unit in self.games_started():
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.killpg(unit["pid"], signal.SIGKILL)


@pytest.fixture
def journey(app, xdg, rendered_looks, tmp_path, monkeypatch, user_systemd):
    from universe_ui import universe_client

    root = tmp_path
    if not os.environ.get("UNIVERSE_BIN"):
        pytest.fail("UNIVERSE_BIN names the universe build a game's session-end runs (`just test` sets it)")
    bin_dir = root / "bin"
    bin_dir.mkdir()
    (bin_dir / "gogdl").symlink_to(ROOT / "sources" / "gog" / "tests" / "shims" / "gogdl")
    for name in HOST_VARS:
        monkeypatch.delenv(name, raising=False)
    for kind in ("data", "config", "state", "cache"):
        monkeypatch.setenv(f"UNIVERSE_{kind.upper()}_HOME", str(root / kind))
    monkeypatch.setenv("UNIVERSE_MODULES_PATH", str(ROOT / "modules"))
    monkeypatch.setenv("UNIVERSE_SOURCES_PATH", str(ROOT / "sources"))
    catalogue = root / "catalogue.json"
    catalogue.write_text('{"schema": 1, "components": {}}')
    monkeypatch.setenv("UNIVERSE_CATALOGUE", catalogue.as_uri())
    index = root / "extensions.json"
    index.write_text('{"schema": 1, "extensions": []}')
    monkeypatch.setenv("UNIVERSE_EXTENSIONS_INDEX", str(index))
    home = root / "home"
    monkeypatch.setenv("HOME", str(home))
    no_mounts = root / "mounts"
    no_mounts.write_text("")
    monkeypatch.setenv("UNIVERSE_MOUNTS", str(no_mounts))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(home / ".config"))
    monkeypatch.setenv("XDG_DATA_HOME", str(home / ".local" / "share"))
    (root / "run").mkdir(mode=0o700)
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(root / "run"))
    monkeypatch.setenv("PATH", f"{TESTS / 'shims'}{os.pathsep}{bin_dir}{os.pathsep}{os.environ['PATH']}")
    monkeypatch.setenv("SHIM_LOG", str(root / "shim.log"))
    # The stores, the art providers and the catalogue all fail at once instead of reaching the internet.
    proxy = f"http://127.0.0.1:{closed_port()}"
    for name in ("http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "all_proxy"):
        monkeypatch.setenv(name, proxy)
    monkeypatch.setenv("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=/dev/null/bus")
    monkeypatch.setattr(universe_client, "SESSION_POLL_MS", 50)
    shown = Journey(root, user_systemd)
    shown.write("config/config.toml", CONFIG.format(root=root))
    try:
        yield shown
    finally:
        shown.close()


def menu_ids(menu):
    return [i.get("action") for i in read(menu, "items") or []]


def pick(look, menu, *actions):
    """Down the open menu to each of `actions` in turn, then A: a submenu's actions follow its parent's."""
    for action in actions:
        until(lambda action=action: menu.property("open") is True and action in menu_ids(menu), f"no {action} in {menu.objectName()}")
        target = menu_ids(menu).index(action)
        step = target - menu.property("index")
        look.press(Qt.Key.Key_Down if step > 0 else Qt.Key.Key_Up, abs(step))
        until(lambda target=target: menu.property("index") == target)
        look.press(Qt.Key.Key_Return)


def down_to(look, row, **want):
    """Down the rows until `row()` holds `want`, whatever their order."""

    def mark(r):
        return tuple(r.get(k) for k in ("key", "field", "module", "label", "storeId"))

    seen = None
    while (current := row() or {}) and mark(current) != seen:
        if all(current.get(k) == v for k, v in want.items()):
            return current
        seen = mark(current)
        look.press(Qt.Key.Key_Down)
    raise AssertionError(f"no row holds {want}")


def walk(look, page, key):
    """The cursor onto `key` on a page of cards, whatever their order: each card of the sidebar in turn, down its rows."""
    for _ in read(page, "sections"):
        if not page.property("inRows"):
            look.press(Qt.Key.Key_Right)
        with contextlib.suppress(AssertionError):
            return down_to(look, lambda: current_row(page), key=key)
        look.press(Qt.Key.Key_Left)
        look.press(Qt.Key.Key_Down)
    raise AssertionError(f"no {key} row on any card")


def settings(look, section):
    """Settings by keys: across the tabs, down the sidebar to `section`, into its rows; the page and its rows' cursor."""
    root = look.root
    # One RB a step: one held behind a key a loading tab waits on would land later, and four in a row would wrap past Settings.
    while (tab := root.property("tabIndex")) != root.property("settingsTab"):
        look.press(Qt.Key.Key_E)
        until(lambda tab=tab: root.property("tabIndex") != tab, "RB steps to the next tab")
    page = until(lambda: (p := root.property("activePage")) is not None and p.objectName() == "settingsPage" and p, "Settings is shown")
    ids = [s["id"] for s in read(page, "sections")]
    step = ids.index(section) - page.property("section")
    look.press(Qt.Key.Key_Down if step > 0 else Qt.Key.Key_Up, abs(step))
    until(lambda: page.property("sectionId") == section)
    look.press(Qt.Key.Key_Right)
    cards = next(c for c in page.findChildren(QObject) if type_name(c).startswith("SettingsCards"))
    until(lambda: cards.property("activeFocus"), f"the cursor is on {section}'s rows")
    return page, lambda: read(cards, "currentRow") or {}


def type_text(look, text):
    for ch in text:
        QTest.keyClick(look.window, ch)


def back_home(look):
    """B until Home has the focus again: a card's rows, then its page, give way one press each."""
    for _ in range(4):
        if look.root.property("returnLaunches") not in (None, ""):
            return
        look.press(Qt.Key.Key_Escape)
        settle(look.window)
    until(lambda: look.root.property("returnLaunches") not in (None, ""), "B is back on Home")


def quit_game(look, client):
    """Quit from the playing game's menu on Home, until its session is over."""
    until(lambda: not look.root.property("launching") and look.root.property("playingId"))
    look.press(Qt.Key.Key_F1)
    pick(look, look.menu(), "stop")
    until(lambda: client.currentSession is None, "Quit ends the session")


@needs_tree
def test_a_game_launched_from_home_and_quit_from_its_menu_leaves_a_session_row(journey):
    game = journey.sample()
    look = journey.start()
    client = journey.client
    until(lambda: look.root.property("returnLaunches") == game, "Home lands on the one game")
    look.press(Qt.Key.Key_Return)
    started = until(journey.games_started, "A launches the game in a unit of its own")
    assert started[0]["argv"][-1].endswith("/sample/sample-game"), started[0]
    until(lambda: (client.currentSession or {}).get("id") == game)
    session = client.currentSession["session_id"]
    until(lambda: look.root.property("playingId") == game and not look.root.property("launching"))
    look.press(Qt.Key.Key_F1)
    assert {"resume", "stop"} <= set(menu_ids(look.menu())), "the playing game's menu resumes or quits it"
    look.press(Qt.Key.Key_Escape)
    told = record(client.sessionEnded)
    # A slow close: `session end` removes the marker, then waits on the history's lock to file the row.
    with open(journey.state / "sessions.lock", "w") as history:
        fcntl.flock(history, fcntl.LOCK_EX)
        quit_game(look, client)
        pump(200)
    rows = until(lambda: journey.sessions(game))
    assert [(r["session"], r["unit"], r["stopped"], r["crashed"]) for r in rows] == [(session, started[0]["unit"], True, False)], rows
    assert [(s, i, end) for s, i, _, end in until(lambda: told)] == [(session, game, "stopped")], "the notice waits for the row"
    ended = until(lambda: [u for u in journey.units() if "stop_post" in u])
    assert [u["stop_post"] for u in ended] == [0], ended
    sessions = journey.api.screens.sessions
    sessions.load(game)
    until(lambda: [(r["session"], r["end"], r["live"]) for r in sessions.rows] == [(session, "stopped", False)], "the page shows the row")


@needs_tree
def test_arguments_set_on_the_games_page_reach_it_on_every_launch_after_a_restart(journey):
    game = journey.sample()
    look = journey.start()
    until(lambda: look.root.property("returnLaunches") == game)
    look.press(Qt.Key.Key_F1)
    pick(look, look.menu(), "settings")
    page = look.page("gameSettingsPage")
    until(lambda: page.property("activeFocus") and read(page, "sections"))
    look.press(Qt.Key.Key_F)
    until(lambda: journey.api.screens.gameSettings.showAdvanced, "Y shows the advanced rows")
    walk(look, page, "launch.args")
    look.press(Qt.Key.Key_Return)
    sheet = until(lambda: (s := page.findChild(QObject, "textSheet")) is not None and s.property("open") is True and s)
    type_text(look, "--delay 0 --title 'Sample Run'")
    look.press(Qt.Key.Key_Return)
    until(lambda: journey.game(game)["launch"].get("args") == ["--delay", "0", "--title", "Sample Run"], "game.toml holds the arguments as a shell splits them")
    until(lambda: sheet.property("open") is False)
    back_home(look)
    look.press(Qt.Key.Key_Return)
    quit_game(look, journey.client)
    journey.quit_ui()
    look = journey.start()
    form = journey.api.screens.gameSettings
    form.load(game)
    assert next(r for r in form.rows if r["key"] == "launch.args")["value"] == "--delay 0 --title 'Sample Run'", (
        "the page shows them after a restart, quoted as typed"
    )
    until(lambda: look.root.property("returnLaunches") == game)
    look.press(Qt.Key.Key_Return)
    quit_game(look, journey.client)
    assert [u["argv"][-5:] for u in journey.games_started()] == [[str(journey.root / "sample" / "sample-game"), "--delay", "0", "--title", "Sample Run"]] * 2


MINI_METRO = "1434554947"
LIBRARY = [{"id": MINI_METRO, "title": "Mini Metro", "owned": True, "installed": False, "release_year": 2015}]


def gog_info(folder, game_id, name, exe):
    (folder / exe).parent.mkdir(parents=True, exist_ok=True)
    (folder / exe).write_bytes(b"MZ")
    info = {"gameId": game_id, "rootGameId": game_id, "name": name, "buildId": "B1", "playTasks": [{"isPrimary": True, "type": "FileTask", "path": exe}]}
    (folder / f"goggame-{game_id}.info").write_text(json.dumps(info))


def store(journey):
    """The GOG account's listing as the core cached it, and umu's id for its game: nothing a store verb needs is fetched."""
    journey.write("data/sources/gog/library.json", json.dumps(LIBRARY))
    journey.write("data/sources/gog/umu.json", json.dumps({MINI_METRO: "umu-287980"}))


def store_row(journey, store_id):
    return next((r for r in journey.api.screens.sources.rows if r["id"] == store_id), {})


def test_a_store_game_installed_from_settings_joins_the_library_installed(journey):
    store(journey)
    look = journey.start()
    page, row = settings(look, "install")
    until(lambda: store_row(journey, MINI_METRO), "the cached listing, no store reached")
    assert store_row(journey, MINI_METRO)["installed"] is False
    down_to(look, row, storeId=MINI_METRO)
    look.press(Qt.Key.Key_Return)
    said = record(journey.api.screens.sources.message)
    pick(look, page.findChild(QObject, "settingsMenu"), "install")
    pick(look, page.findChild(QObject, "dialog"), "yes")
    until(lambda: store_row(journey, MINI_METRO).get("game_id") == "mini-metro", "the row is the library game's once installed", 10000)
    assert any("Mini Metro" in m for (m,) in until(lambda: said)), f"the finished install names the game, not the core's id: {said}"
    assert store_row(journey, MINI_METRO)["installed"] is True
    folder = journey.root / "games" / "Mini Metro"
    assert (folder / f"goggame-{MINI_METRO}.info").is_file(), "gogdl downloaded into the source's games folder"
    game = journey.game("mini-metro")
    assert (game["source"]["kind"], game["source"]["id"], game["source"]["dir"]) == ("gog", MINI_METRO, str(folder))
    until(lambda: journey.api.allGames.byId("mini-metro") is not None, "Home lists it")


def test_uninstall_from_settings_trashes_the_folder_and_keeps_the_game_once_it_is_not_running(journey):
    store(journey)
    folder = journey.root / "games" / "Mini Metro"
    gog_info(folder, MINI_METRO, "Mini Metro", "Mini Metro.exe")
    (folder / "mini-metro").write_text("#!/bin/sh\nexec sleep 600\n")
    (folder / "mini-metro").chmod(0o755)
    journey.write(
        "data/games/mini-metro/game.toml",
        f'schema = 1\nid = "mini-metro"\ntitle = "Mini Metro"\n[source]\nkind = "gog"\nid = "{MINI_METRO}"\ndir = "{folder}"\nbuild_id = "B1"\n'
        f'[launch]\nrunner = "linux"\nexe = "{folder}/mini-metro"\n',
    )
    look = journey.start()
    page, row = settings(look, "install")
    menu = page.findChild(QObject, "settingsMenu")
    until(lambda: store_row(journey, MINI_METRO).get("game_id") == "mini-metro")
    down_to(look, row, storeId=MINI_METRO)
    look.press(Qt.Key.Key_Return)
    pick(look, menu, "uninstall")
    until(lambda: menu.property("open") is True and "yes" in menu_ids(menu), "the uninstall asks first")
    subprocess.run([os.environ["UNIVERSE_BIN"], "play", "mini-metro", "--no-wait"], check=True, capture_output=True)
    until(lambda: (journey.client.currentSession or {}).get("id") == "mini-metro", "the game started from the command line meanwhile")
    posted, clear = held_notices(look.engine)
    clear()
    pick(look, menu, "yes")
    assert until(posted, "the refusal reaches the player")[0]["error"] is True, "told as a failure"
    assert (folder / "mini-metro").is_file() and store_row(journey, MINI_METRO).get("installed") is True, "the running game keeps its files"
    assert journey.game("mini-metro")["source"]["dir"] == str(folder)
    until(lambda: menu.property("open") is False)
    look.press(Qt.Key.Key_Return)
    until(lambda: menu.property("open") is True and "remove" in menu_ids(menu))
    assert "uninstall" not in menu_ids(menu), "no Uninstall for the game running"
    look.press(Qt.Key.Key_Escape)
    until(lambda: menu.property("open") is False)
    journey.client.stop("")
    until(lambda: journey.client.currentSession is None, "the game quit")

    look.press(Qt.Key.Key_Return)
    pick(look, menu, "uninstall")
    pick(look, menu, "yes")
    until(lambda: not folder.exists(), "the install folder goes")
    assert (journey.home / ".local" / "share" / "Trash" / "files" / "Mini Metro").is_dir(), "to the trash, not deleted"
    until(lambda: store_row(journey, MINI_METRO).get("installed") is False)
    game = until(
        lambda: (g := journey.game("mini-metro")) and "dir" not in g["source"] and "exe" not in g["launch"] and g,
        "the core clears the install from the game's file",
    )
    assert not game.get("removed_at"), "still in the library, not installed"


@pytest.mark.parametrize("name", LOOKS)
def test_a_paused_download_is_deleted_from_its_menu_after_asking_and_its_row_goes_back_to_install(journey, name):
    store(journey)
    folder = journey.root / "games" / "Mini Metro"
    journey.write("games/Mini Metro/part.bin", b"x" * 300)
    journey.write("games/Mini Metro/.gogdl-resume", "h:game:part.bin\n")
    journey.write("data/sources/gog/partials.json", json.dumps({MINI_METRO: {"dir": str(folder), "title": "Mini Metro"}}))
    look = journey.start(look=name)
    paused = "gogdl's stopped download reads as Paused"
    if name == "reprise":
        page, row = settings(look, "install")
        menu = page.findChild(QObject, "settingsMenu")
        until(lambda: store_row(journey, MINI_METRO).get("partial"), paused)
        down_to(look, row, storeId=MINI_METRO)
        look.press(Qt.Key.Key_Return)
        trace = FocusTrace(look.window, menu=menu)
        pick(look, menu, "trash")
        until(lambda: menu.property("open") is True and "yes" in menu_ids(menu), "it asks first")
        assert folder.is_dir()
        pick(look, menu, "yes")
    else:
        page = look.open("pages/InstallPage.qml")
        menu, dialog = look.menu(), look.dialog()
        until(lambda: store_row(journey, MINI_METRO).get("partial"), paused)
        until(lambda: ((c := read(page, "current") or {}).get("game") or c).get("id") == MINI_METRO, "the paused game under the cursor")
        trace = FocusTrace(look.window, menu=menu)
        look.press(Qt.Key.Key_Return if name == "switch2" else Qt.Key.Key_F1)
        until(lambda: menu.property("open") is True)
        acts = menu_acts(name, menu)
        assert "trash" in acts, f"the paused game's menu deletes it: {acts}"
        at = acts.index("trash")
        look.press(Qt.Key.Key_Down, at - menu.property("index"))
        look.press(Qt.Key.Key_Return)
        until(lambda: dialog.property("open") is True and dialog.property("index") == 0, "it asks first, Cancel under the cursor")
        assert folder.is_dir()
        look.press(Qt.Key.Key_Right)
        look.press(Qt.Key.Key_Return)
    until(lambda: not folder.exists(), "the download goes")
    assert (journey.home / ".local" / "share" / "Trash" / "files" / "Mini Metro" / "part.bin").is_file(), "to the trash, not deleted"
    until(lambda: (r := store_row(journey, MINI_METRO)) and not r["partial"] and not r["installed"], "the next scan finds no Paused row: Install again")
    settle(look.window)
    trace.stop()
    assert trace.foreign(page.objectName(), MENU[name], DIALOG[name], "settingsMenu") == [], "the focus stays on the page, its menu or its question"


def menu_acts(name, menu):
    return menu_ids(menu) if name == "reprise" else read(menu, "acts") if name == "switch2" else [i["act"] for i in read(menu, "items")]


@pytest.mark.parametrize("name", LOOKS)
def test_a_paused_download_a_library_game_stands_for_offers_no_delete(journey, name):
    store(journey)
    folder = journey.root / "games" / "Mini Metro"
    journey.write("games/Mini Metro/part.bin", b"x" * 300)
    journey.write("games/Mini Metro/.gogdl-resume", "h:game:part.bin\n")
    journey.write("data/sources/gog/partials.json", json.dumps({MINI_METRO: {"dir": str(folder), "title": "Mini Metro"}}))
    journey.write("data/games/mini-metro/game.toml", f'schema = 1\nid = "mini-metro"\ntitle = "Mini Metro"\n[source]\nkind = "gog"\nid = "{MINI_METRO}"\n')
    look = journey.start(look=name)
    held = "the paused row is the library game's"
    if name == "reprise":
        page, row = settings(look, "install")
        menu = page.findChild(QObject, "settingsMenu")
        until(lambda: (r := store_row(journey, MINI_METRO)).get("partial") and r.get("game_id") == "mini-metro", held)
        down_to(look, row, storeId=MINI_METRO)
        look.press(Qt.Key.Key_Return)
    else:
        page = look.open("pages/InstallPage.qml")
        menu = look.menu()
        until(lambda: (r := store_row(journey, MINI_METRO)).get("partial") and r.get("game_id") == "mini-metro", held)
        until(lambda: ((c := read(page, "current") or {}).get("game") or c).get("id") == MINI_METRO, "the paused game under the cursor")
        look.press(Qt.Key.Key_Return if name == "switch2" else Qt.Key.Key_F1)
    until(lambda: menu.property("open") is True)
    assert "trash" not in menu_acts(name, menu), "the library holds that game: removing it from there comes first"


@needs_tree
def test_remove_from_the_games_menu_takes_it_off_home_and_keeps_its_files(journey):
    game = journey.sample()
    look = journey.start()
    until(lambda: look.root.property("returnLaunches") == game)
    look.press(Qt.Key.Key_F1)
    pick(look, look.menu(), "manage", "remove", "yes")
    until(lambda: journey.api.allGames.byId(game) is None, "Home drops it")
    toml = journey.game(game)
    assert toml["removed_at"] and toml["hidden"] is True, "archived in game.toml"
    assert (journey.root / "sample" / "sample-game").is_file(), "its files stay"


DISHONORED = "1701063787"


def gog_games(journey):
    """Two GOG installs in the source's scan folder: Dishonored, its exe two folders under its manifest, and Mini Metro."""
    scan = journey.root / "GOG Games"
    gog_info(scan / "Dishonored", DISHONORED, "Dishonored", "Binaries/Win32/Dishonored.exe")
    gog_info(scan / "Mini Metro", MINI_METRO, "Mini Metro", "Mini Metro.exe")
    journey.write("data/sources/gog/umu.json", json.dumps({MINI_METRO: "umu-287980", DISHONORED: "umu-205100"}))
    return scan


def test_installs_a_scan_finds_read_as_in_the_library_by_folder_and_one_is_added_alone(journey):
    scan = gog_games(journey)
    exe = scan / "Dishonored" / "Binaries" / "Win32" / "Dishonored.exe"
    # Imported from Lutris before the manifest was looked for above the exe: the exe's folder, no store id.
    imported = journey.write(
        "data/games/dishonored/game.toml",
        f'schema = 1\nid = "dishonored"\ntitle = "Dishonored"\n[source]\nkind = "lutris"\ndir = "{exe.parent}"\n[launch]\nrunner = "proton"\nexe = "{exe}"\n',
    )
    before = imported.read_bytes()
    journey.write("data/sources/gog/library.json", json.dumps([*LIBRARY, {"id": DISHONORED, "title": "Dishonored: Definitive Edition", "owned": True}]))
    look = journey.start()
    page, row = settings(look, "install")
    until(lambda: store_row(journey, DISHONORED).get("installed") and store_row(journey, MINI_METRO).get("installed"), "the scan finds both installs")
    assert store_row(journey, DISHONORED)["game_id"] == "dishonored", "the Lutris import is the install in its folder: in the library"
    assert journey.api.allGames.byId("dishonored").property("source") == "manual", "added by hand until a store claims it: Lutris is no source"
    assert (store_row(journey, MINI_METRO)["game_id"], store_row(journey, MINI_METRO)["dir"]) == ("", str(scan / "Mini Metro")), "nobody's: found where"
    assert imported.read_bytes() == before, "listing writes no game.toml"
    down_to(look, row, storeId=MINI_METRO)
    look.press(Qt.Key.Key_Return)
    menu = page.findChild(QObject, "settingsMenu")
    until(lambda: {"adopt", "trash"} <= set(menu_ids(menu)), "an install nobody's offers Add to library and Delete files")
    pick(look, menu, "adopt")
    until(lambda: store_row(journey, MINI_METRO).get("game_id") == "mini-metro", "added", 10000)
    game = journey.game("mini-metro")
    assert (game["source"]["kind"], game["source"]["id"], game["source"]["dir"]) == ("gog", MINI_METRO, str(scan / "Mini Metro"))
    until(lambda: journey.api.allGames.byId("mini-metro") is not None, "Home lists it")
    assert imported.read_bytes() == before, "Add to library brings in that game alone"
    assert sorted(p.name for p in (journey.data / "games").iterdir()) == ["dishonored", "mini-metro"], "no second Dishonored"


def lutris(journey, scan):
    """Lutris's own record of Dishonored, the GOG install it ran from the exe below its manifest."""
    import sqlite3

    exe = scan / "Dishonored" / "Binaries" / "Win32" / "Dishonored.exe"
    journey.write("home/.config/lutris/games/dishonored-1.yml", f"game:\n  exe: {exe}\n")
    db = journey.home / ".local" / "share" / "lutris" / "pga.db"
    db.parent.mkdir(parents=True)
    with contextlib.closing(sqlite3.connect(db)) as conn:
        conn.execute(
            "CREATE TABLE games (id INTEGER PRIMARY KEY, name TEXT, slug TEXT, runner TEXT, platform TEXT, hidden INTEGER, playtime REAL,"
            " lastplayed INTEGER, service TEXT, service_id TEXT, configpath TEXT, directory TEXT, year INTEGER, installed INTEGER)"
        )
        conn.execute(
            "INSERT INTO games VALUES (1, 'Dishonored', 'dishonored', 'wine', 'Windows', 0, 12.5, 0, 'gog', ?, 'dishonored-1', ?, 2012, 1)",
            (DISHONORED, str(scan / "Dishonored")),
        )
        conn.commit()


def onto_rows(look, page):
    """The games step opens on Continue when what is ticked fits as it is; Up goes to the rows."""
    until(lambda: (nav := page.findChild(QObject, "setupNav")) is not None and nav.property("activeFocus"), "Continue holds the focus")
    look.press(Qt.Key.Key_Up)
    until(lambda: (rows := page.findChild(QObject, "setupRows")) is not None and rows.property("activeFocus"), "Up goes to the rows")


def test_the_first_run_adds_what_lutris_installed_and_lands_on_home(journey):
    scan = gog_games(journey)
    lutris(journey, scan)
    look = journey.start(onboarded=False)
    form = journey.api.screens.onboarding
    page = look.find("onboardingPage")
    until(lambda: not form.loading and form.stepId == "look", "the setup opens on the look")
    look.press(Qt.Key.Key_I)
    until(lambda: form.stepId == "games", "X moves on to what this machine holds")
    rows = until(lambda: page.findChild(QObject, "setupRows"))
    onto_rows(look, page)
    down_to(look, lambda: read(rows, "currentRow") or {}, pick="lutris")
    assert read(rows, "currentRow")["value"] is True, "what is found is ticked"
    while form.step < len(form.steps) - 1:
        look.press(Qt.Key.Key_I)
        until(lambda step=form.step: form.step > step, "X moves on")
    look.press(Qt.Key.Key_I)
    until(lambda: journey.api.allGames.byId("dishonored") is not None, "the last step adds what is ticked")
    game = journey.game("dishonored")
    assert (game["source"]["kind"], game["source"]["id"], game["source"]["dir"]) == ("gog", DISHONORED, str(scan / "Dishonored")), (
        "a GOG game by the manifest two folders above its exe"
    )
    until(journey.client.core.onboarded, "the setup closing marks the machine set up")
    until(lambda: look.root.property("returnLaunches") == "dishonored", "Home, on the game")


@pytest.mark.parametrize("running", [True, False])
def test_a_decks_first_run_adds_universe_to_steam_closing_and_reopening_a_running_one(journey, monkeypatch, running):
    shortcuts = journey.write(
        "home/.local/share/Steam/userdata/1001/config/shortcuts.vdf", (ROOT / "crates/universe/tests/fixtures/steam/shortcuts.vdf").read_bytes()
    )
    before = shortcuts.read_bytes()
    journey.write("bin/universe-ui", "#!/bin/sh\n").chmod(0o755)
    proc, log = journey.root / "proc", journey.root / "steam.log"
    if running:
        journey.write("proc/4242/comm", "steam\n")
    else:
        proc.mkdir()
    shim = journey.write("bin/steam", f'#!/bin/sh\necho "$1" >> {log}\nif [ "$1" = -shutdown ]; then rm -rf {proc}/4242; fi\n')
    shim.chmod(0o755)
    monkeypatch.setenv("UNIVERSE_DECK", "oled")
    monkeypatch.setenv("UNIVERSE_PROC_DIR", str(proc))
    look = journey.start(onboarded=False)
    form = journey.api.screens.onboarding
    until(lambda: not form.loading and form.stepId == "look", "the setup opens on the look")
    look.press(Qt.Key.Key_I)
    until(lambda: form.stepId == "steam", "X moves on to Steam")
    page = look.page("onboardingPage")
    rows = until(lambda: page.findChild(QObject, "setupRows"))
    until(lambda: rows.property("activeFocus"))
    assert read(rows, "currentRow")["via"] == "steam"
    assert shortcuts.read_bytes() == before, "nothing is written before the button"
    look.press(Qt.Key.Key_Return)
    until(lambda: b"Universe Big Screen" in shortcuts.read_bytes(), "the library has Universe")
    assert shortcuts.read_bytes().startswith(before[:-2]), "what was there is kept"
    until(lambda: [r["type"] for r in form.rows] == ["static"], "the step says it is done")
    if running:
        until(lambda: log.exists() and "-silent" in log.read_text(), "the Steam that ran is started again")
        assert log.read_text().split() == ["-shutdown", "-silent"], "closed first, then started"
    else:
        assert not log.exists(), "a closed Steam is neither closed nor started"
    assert [s["id"] for s in form.steps][1] == "steam"
    journey.quit_ui()
    look = journey.start(onboarded=False)
    until(lambda: not journey.api.screens.onboarding.loading and journey.api.screens.onboarding.steps)
    assert "steam" not in [s["id"] for s in journey.api.screens.onboarding.steps], "a library that has it is not offered it again"


@pytest.mark.parametrize("name", LOOKS)
def test_the_first_run_ticks_the_launchers_found_and_says_why_one_cant_be_added(journey, monkeypatch, name):
    lutris(journey, gog_games(journey))
    journey.write("home/.local/share/Steam/steamapps/appmanifest_620.acf", '"AppState"\n{\n\t"appid"\t\t"620"\n\t"name"\t\t"Portal 2"\n}\n')
    (journey.config / "config.toml").unlink()
    python = Path(sys.executable).parent
    assert not (python / "steam").exists()
    bin_dir = journey.root / "bin"
    (bin_dir / "gogdl").unlink()
    monkeypatch.setenv("PATH", os.pathsep.join(map(str, (TESTS / "shims", bin_dir, python))))

    def stores(**want):
        look = journey.start(onboarded=False, look=name)
        form = journey.api.screens.onboarding
        until(lambda: not form.loading and form.stepId == "look", "the setup opens on the look")
        look.press(Qt.Key.Key_I)
        until(lambda: form.stepId == "games", "X moves on to what this machine holds")
        page = look.page("onboardingPage")
        onto_rows(look, page)
        found = down_to(look, lambda: read(page.findChild(QObject, "setupRows"), "currentRow") or {}, **want)
        steps = [s["id"] for s in form.steps]
        journey.quit_ui()
        return found, steps

    found, steps = stores(key="steam")
    assert found.get("reason") == "missing", "Steam's games are shown, with why they can't come in"
    assert steps == ["look", "games"], "no store is signed in or found: they wait for Add a store on Home"
    (bin_dir / "steam").symlink_to(ROOT / "sources" / "steam" / "tests" / "shims" / "steam")
    found, steps = stores(pick="steam")
    assert found.get("value") is True and not found.get("reason"), "with its client Steam is ticked, and nothing says it cannot"


def kid(item, qml_type):
    """The first child of `item` of a QML type the page gives no name."""
    return next(c for c in item.findChildren(QObject) if type_name(c).startswith(f"{qml_type}_QMLTYPE"))


@needs_tree
def test_a_file_picked_on_the_artwork_page_becomes_the_games_cover(journey):
    game = journey.sample()
    cover = journey.write("home/Pictures/cover.png", PNG)
    look = journey.start()
    until(lambda: look.root.property("returnLaunches") == game)
    look.press(Qt.Key.Key_F1)
    pick(look, look.menu(), "manage", "artwork")
    page = look.page("artworkPage")
    until(lambda: page.property("currentSlot"))
    for _ in range(len(read(page, "slots"))):
        if page.property("currentSlot") == "box_front":
            break
        look.press(Qt.Key.Key_Right)
    assert page.property("currentSlot") == "box_front"
    look.press(Qt.Key.Key_F1)
    pick(look, kid(page, "ActionMenu"), "file")
    sheet = kid(page, "KeyboardSheet")
    until(lambda: sheet.property("open") is True, "under a keyboard the file's path is typed")
    type_text(look, str(cover))
    look.press(Qt.Key.Key_Return)
    picked = journey.data / "games" / game / "media" / "picked" / "box_front.png"
    until(lambda: picked.is_file() and picked.read_bytes() == PNG, "the file is copied in as the game's own pick")
    until(lambda: journey.api.allGames.byId(game).assets.boxFront.toLocalFile() == str(picked), "the library's cover is the pick")


def test_a_macro_bound_on_a_pad_button_lands_in_the_config_the_watcher_rereads(journey):
    from universe_ui.screens.controller import FakeWatcher

    look = journey.start()
    # The pad is the watcher's stand-in: real input devices are the machine's own.
    watcher = FakeWatcher("dualsense-edge")
    journey.api.screens.controller.start(watcher)
    pick(look, look.dialog(), "no")
    until(lambda: look.dialog().property("open") is False, "a new pad's button walk is offered once: Not now")
    page, row = settings(look, "controller")
    slot = down_to(look, row, key="fn_left")
    assert ((slot["press"] or {}).get("action"), slot["hold"]) == ("screenshot", None), "the Edge's seeded press, no hold"
    look.press(Qt.Key.Key_Return)
    pick(look, page.findChild(QObject, "settingsMenu"), "hold", "preset:mangohud")

    def macros(state):
        return {(m["family"], m["button"], m["trigger"], m["action"]) for m in state.get("macros") or []}

    written = until(lambda: macros(tomllib.loads((journey.config / "config.toml").read_text()).get("controller", {})))
    assert ("dualsense-edge", "fn_left", "hold", "mangohud") in written, written
    assert {("dualsense-edge", "fn_left", "hold", "mangohud"), ("dualsense-edge", "fn_left", "press", "screenshot")} <= macros(
        journey.client.core.controller_state()
    )
    assert watcher.commands[-1] == {"cmd": "reload"}, "the running watcher rereads it"
    until(lambda: (row().get("hold") or {}).get("action") == "mangohud", "the row shows the hold's macro")


def down_to_bring_back(look, page, ident):
    """The cursor on `ident`'s row of Add a Game by keys: the PS5 holds the group as a sub-section of its own."""
    if look.name == "ps5":
        parts = read(page, "parts")
        at = next(i for i, part in enumerate(parts) if any(r.get("game") == ident for r in part["rows"]))
        look.press(Qt.Key.Key_Down, at - page.property("part"))
        until(lambda: page.property("part") == at, "the part under the cursor opens")
        look.press(Qt.Key.Key_Right)
    for _ in range(12):
        if current_row(page).get("game") == ident:
            return
        look.press(Qt.Key.Key_Down)
    raise AssertionError(f"no key reaches {ident}: {current_row(page)}")


@pytest.mark.parametrize("name", LOOKS)
def test_a_hidden_and_a_removed_game_come_back_by_keys(journey, name):
    lutris(journey, gog_games(journey))
    for ident in ("first-game", "hidden-game", "removed-game"):
        journey.write(f"data/games/{ident}/game.toml", f'schema = 1\nid = "{ident}"\ntitle = "{ident}"\n[launch]\nrunner = "linux"\nexe = "/games/{ident}"\n')
    config = journey.config / "config.toml"
    config.write_text(config.read_text() + f'[paths]\nrecordings_root = "{journey.root}/recordings"\n')
    clip = journey.write("recordings/removed-game/20260913-120000.mkv", b"clip")
    look = journey.start(look=name)
    client, api = journey.client, journey.api
    form = api.screens.add
    assert client.set("first-game", "hidden", "true") and client.set("hidden-game", "hidden", "true") and client.remove("removed-game", False)
    until(lambda: api.allGames.byId("removed-game") is None, "the removed game has left the library")
    archived = clip.parents[1] / ".archive" / "removed-game" / clip.name
    assert archived.read_bytes() == b"clip" and not clip.exists()

    page = look.open("pages/AddGamePage.qml", None if look.stacked else {"add": True})
    down_to_bring_back(look, page, "removed-game")
    posted, clear = held_notices(look.engine)
    clear()
    trace = FocusTrace(look.window, page=page)
    look.press(Qt.Key.Key_Return)
    game = api.allGames.byId("removed-game")
    assert game is not None and game.hidden is False, "the press itself puts it back in the library"
    assert [n["error"] for n in posted()] == [False], "its result reaches the notices through main.qml"
    on_disk = journey.game("removed-game")
    assert on_disk.get("removed_at", "") == "" and on_disk.get("hidden", False) is False
    assert clip.read_bytes() == b"clip" and not archived.exists(), "its recordings are out of the archive"

    until(lambda: current_row(page).get("game") == "hidden-game", "its row goes, the list's last: the cursor takes the row above it")
    look.press(Qt.Key.Key_Return)
    game = until(lambda: api.allGames.byId("hidden-game"), "the second A brings that game back")
    assert game.hidden is False and journey.game("hidden-game").get("hidden", False) is False

    until(lambda: current_row(page).get("game") == "first-game", "again the row above")
    look.press(Qt.Key.Key_Return)
    until(lambda: api.allGames.byId("first-game"), "the group's last row brings its game back")
    until(lambda: not [r for r in form.rows if r["key"] == "bring_back"], "nothing left to bring back: the group goes")
    until(lambda: current_row(page).get("key") == "lutris", "the cursor takes the row above the group")
    settle(look.window)
    if look.name == "ps5":
        assert page.property("part") == len(read(page, "parts")) - 1, "the group gone, the part before it is the open one"
        assert descendant(page, "partList").property("index") == page.property("part"), "the part list marks the open part"
    trace.stop()
    assert trace.foreign("addGamePage") == [], "every frame of the rows' going: the focus on the page"
    assert "pick_file" not in trace.cursor, "no frame leaves the cursor on the file picker's row"

    look.press(Qt.Key.Key_Return)
    until(lambda: form.lutris and form.lutris["imported"] == ["dishonored"], "A on that row opens the Lutris import")
