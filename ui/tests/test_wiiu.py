import itertools
import json
import time

import layout_screens
import pytest
from looks import Look, arrived, focus_names, invoke, read, settle
from PySide6.QtCore import QCoreApplication, QEvent, QObject, QPointF, QRectF, Qt, QTimer
from PySide6.QtGui import QKeyEvent
from PySide6.QtQml import QQmlEngine, QQmlExpression
from PySide6.QtTest import QTest
from uitest import descendants, pump, type_name, until

from universe_ui import host
from universe_ui.gamepad import post_key


@pytest.fixture
def looks(api):
    shown = []

    def open_look(*size):
        look = Look(api, "wiiu", *size)
        shown.append(look)
        return look

    yield open_look
    for look in shown:
        if look.engine:
            look.close()


def kept(api):
    return json.loads(api.memory.get("wiiu.grid") or "[]")


@pytest.mark.slow
def test_x_exchanges_the_grid_for_the_plaza_and_the_choice_is_remembered(api, looks):
    look = looks()
    home = look.home()
    plaza, grid = look.find("plaza"), look.find("homeGrid")
    steps, rebuilt = [], []

    def sample():
        steps.append((home.property("menuGone"), home.property("plazaGone"), plaza.property("people")))

    for signal in (home.menuGoneChanged, home.plazaGoneChanged, plaza.peopleChanged):
        signal.connect(sample)
    look.send(Qt.Key.Key_I)
    assert home.property("screen") == "grid" and home.property("menuGone") < 1, "the menu is still dropping out"
    until(lambda: home.property("view") == "plaza" and not home.property("moving"))
    assert home.property("screen") == "plaza"
    assert all(menu == 1 for menu, floor, _ in steps if floor < 1), "the menu is gone before the floor rises"
    assert any(0 < floor < 1 for _, floor, _ in steps), "it rises over several frames"

    steps.clear()
    grid.reachChanged.connect(lambda: rebuilt.append(grid.property("reach")))
    look.press(Qt.Key.Key_I)
    until(lambda: not home.property("moving"))
    assert all(people == 0 for _, floor, people in steps if floor > 0), "the crowd goes before the floor does"
    assert any(0 < floor < 1 for _, floor, _ in steps), "the floor leaves over several frames"
    assert all(floor == 1 for menu, floor, _ in steps if menu < 1) and any(0 < menu < 1 for menu, _, _ in steps), "then the grid rises"
    assert not rebuilt, "coming back to the same page builds no page again, which stalls the rise"

    look.press(Qt.Key.Key_I)
    until(lambda: home.property("screen") == "plaza" and not home.property("moving"))
    assert plaza.property("people") == 1
    said, other = (look.find(name) for name in ("focusedSpeech", "otherSpeech"))

    def apart():
        boxes = [QRectF(item.property("x"), item.property("y"), item.property("width"), item.property("height")) for item in (said, other)]
        if not other.property("visible") or other.property("opacity") < 0.9:
            return True
        talking = plaza.property("talker")
        tiles = [
            t.mapRectToItem(plaza, QRectF(0, 0, t.property("width"), t.property("height")))
            for n, t in enumerate(descendants(plaza, "plazaTile"))
            if n != talking
        ]
        return not any(boxes[1].intersects(box) for box in tiles + [boxes[0]] * said.property("visible"))

    for _ in range(4):
        look.send(Qt.Key.Key_Right)
        for turn in range(8):
            plaza.setProperty("talker", (plaza.property("index") + 1 + turn // 2) % plaza.property("count"))
            pump(60)
            assert apart(), "the turning ring keeps the other bubble off the focused game's"
    assert api.memory.get("wiiu.view") == "plaza"
    look.close()
    assert looks().shown_home().property("view") == "plaza"


@pytest.mark.slow
def test_the_plaza_stands_still_behind_another_window_and_while_a_game_runs(api, looks):
    look = looks()
    home = look.home()
    look.press(Qt.Key.Key_I)
    until(lambda: home.property("screen") == "plaza" and not home.property("moving"))
    plaza = look.find("plaza")

    def walks():
        before = plaza.property("clock")
        pump(200)
        return plaza.property("clock") > before

    assert walks()
    # Offscreen nothing else can take the focus: the window speaks as on a desktop.
    api.focus._mode = "qt"
    api.focus._on_state(Qt.ApplicationState.ApplicationInactive)
    until(lambda: not api.focus.active)
    assert not walks(), "minimised or behind another window"
    api.focus._on_state(Qt.ApplicationState.ApplicationActive)
    assert walks()
    look.press(Qt.Key.Key_Return)
    until(lambda: api.universe.currentSession is not None)
    until(lambda: not walks(), "a game is running")
    api.home.stop()
    until(lambda: api.universe.currentSession is None and home.property("activeFocus"))
    until(walks)


@pytest.mark.slow
def test_a_long_title_is_read_whole_in_the_plaza(fake, request):
    for game in fake.core._data["games"]:
        game["title"] = "Xenoblade Chronicles X: Definitive Edition"
    look = request.getfixturevalue("looks")()
    home = look.home()
    look.press(Qt.Key.Key_I)
    until(lambda: home.property("screen") == "plaza" and not home.property("moving"))
    [title] = descendants(look.find("focusedSpeech"), "speechTitle")
    assert title.property("text").endswith("Edition") and not title.property("truncated")


@pytest.mark.slow
def test_a_cursor_move_at_4k_draws_within_its_budget(looks, speed_limit):
    look = looks(3840, 2160)
    look.home()
    look.window.grabWindow()
    start = time.monotonic()
    look.send(Qt.Key.Key_Right)
    pump(50)
    look.window.grabWindow()
    took = time.monotonic() - start
    assert took < speed_limit(1, 6), f"the move took {took:.2f} s"


@pytest.mark.slow
def test_a_held_picks_an_icon_up_and_where_it_is_put_down_is_kept(api, looks):
    look = looks()
    home = look.home()
    first = home.property("currentGame").property("id")
    before = [s and s.get("game") for s in kept(api)]
    at = before.index(first)
    QTest.keyPress(look.window, Qt.Key.Key_Return)
    until(lambda: home.property("carrying"), "A held picks the icon up")
    QTest.keyRelease(look.window, Qt.Key.Key_Return)
    assert home.property("carrying"), "and the release keeps it in hand"
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Return)
    until(lambda: not home.property("carrying"))
    after = [s and s.get("game") for s in kept(api)]
    assert after[at + 1] == first and after[at] == before[at + 1], "the two changed places"
    assert api.universe.currentSession is None, "putting it down launched nothing"


@pytest.mark.slow
def test_a_folder_made_on_an_empty_slot_takes_the_game_put_on_it(api, looks):
    look = looks()
    home = look.home()
    first = home.property("currentGame").property("id")
    at = [s and s.get("game") for s in kept(api)].index(first)
    free = next(i for i, e in enumerate(read(home, "entries")) if e is None)
    grid = look.find("homeGrid")
    grid.setProperty("index", free)
    look.press(Qt.Key.Key_Return)
    sheet = look.find("textSheet")
    until(lambda: sheet.property("open"))
    for pressed in (True, False):
        post_key(Qt.Key.Key_Return, pressed, window=look.window)
    name = until(lambda: sheet.property("text"), "A types the key under the cursor")
    look.press(Qt.Key.Key_F1)
    until(lambda: any(s and s.get("folder") == name for s in kept(api)), "the folder is made on that slot")
    until(lambda: home.property("activeFocus"))
    grid.setProperty("index", at)
    QTest.keyPress(look.window, Qt.Key.Key_Return)
    until(lambda: home.property("carrying"))
    QTest.keyRelease(look.window, Qt.Key.Key_Return)
    grid.setProperty("index", free)
    look.press(Qt.Key.Key_Return)
    folder = until(lambda: next((s for s in kept(api) if s and s.get("folder") == name and s["items"]), None))
    assert [i["game"] for i in folder["items"]] == [first]


@pytest.mark.slow
def test_a_opens_every_dock_icon_the_user_button_and_every_plaza_game(api, looks):
    look = looks()
    home = look.home()

    def closes():
        look.press(Qt.Key.Key_Escape)
        # Search opens its keyboard over its page: one B more.
        if look.root.property("depth"):
            look.press(Qt.Key.Key_Escape)
        until(
            lambda: look.root.property("depth") == 0 and home.property("activeFocus") and arrived(home),
            f"B does not come home: {look.root.property('topPage')}, {focus_names(look.window)}",
        )

    look.press(Qt.Key.Key_Down, 3)
    assert home.property("zone") == "dock"
    look.press(Qt.Key.Key_Left, 6)
    pages = ["achievementsPage", "albumPage", "installPage", "allSoftwarePage", "userPage", "installPage"]
    for n, name in enumerate(pages):
        assert home.property("dockIndex") == n
        look.press(Qt.Key.Key_Return)
        look.page(name)
        closes()
        look.press(Qt.Key.Key_Right)

    dock = look.find("homePage")
    [icon] = descendants(dock, "dock-album")
    middle = icon.mapToScene(QPointF(icon.property("width") / 2, icon.property("height") / 2)).toPoint()
    QTest.mouseClick(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, middle)
    assert home.property("dockIndex") == 1 and look.root.property("depth") == 0, "the first tap picks"
    QTest.mouseClick(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, middle)
    look.page("albumPage")
    closes()

    look.press(Qt.Key.Key_Up, 4)
    assert home.property("zone") == "user"
    look.press(Qt.Key.Key_Return)
    look.page("userPage")
    closes()

    look.press(Qt.Key.Key_Down)
    look.press(Qt.Key.Key_I)
    until(lambda: home.property("screen") == "plaza" and not home.property("moving"))
    standing = [g.property("id") for g in read(home, "plazaGames")]
    assert len(standing) > 1
    plaza = look.find("plaza")
    for _ in standing:
        ident = until(lambda: home.property("activeFocus") and plaza.property("current")).property("id")
        look.press(Qt.Key.Key_Return)
        until(lambda: api.universe.currentSession is not None, f"A does not start {ident}")
        assert api.universe.currentSession["id"] == ident
        api.home.stop()
        until(lambda: api.universe.currentSession is None and home.property("activeFocus"))
        look.press(Qt.Key.Key_Right)


@pytest.mark.slow
@pytest.mark.parametrize("folder", [False, True], ids=["menu", "folder"])
def test_a_held_direction_walks_the_grid_to_its_end_at_the_consoles_pace(api, fake, looks, folder):
    games = [{"game": g["id"]} for g in fake.core._data["games"]]
    spread = (games[:1] + [None] * 3) * 9
    api.memory.set("wiiu.grid", json.dumps([{"folder": "All", "color": 0, "items": spread}] if folder else spread))
    look = looks()
    home = look.home() if not folder else look.shown_home()
    grid = look.find("homeGrid")
    until(lambda: home.property("activeFocus"))
    if folder:
        look.press(Qt.Key.Key_Return)
        until(lambda: home.property("inFolder") and not home.property("moving"))
    grid.setProperty("index", 0)
    walked = []
    grid.indexChanged.connect(lambda: walked.append(grid.property("index")))

    def hold(key, repeats):
        for n in range(repeats + 1):
            QCoreApplication.sendEvent(look.window, QKeyEvent(QEvent.Type.KeyPress, key, Qt.KeyboardModifier.NoModifier, "", n > 0))
            pump(90)
        QCoreApplication.sendEvent(look.window, QKeyEvent(QEvent.Type.KeyRelease, key, Qt.KeyboardModifier.NoModifier))

    began = time.monotonic()
    hold(Qt.Key.Key_Right, 9)
    assert 3 <= len(walked) <= (time.monotonic() - began) / 0.14 + 1, "one step for each console beat, not for each repeat of the pad"
    hold(Qt.Key.Key_Right, 40)
    assert grid.property("page") == grid.property("pages") - 1 and grid.property("column") == 4, "pages turn under it, and it stops at the end"
    hold(Qt.Key.Key_Down, 6)
    assert grid.property("row") == 2 and home.property("zone") == "grid", "held, it stops at the bottom row"
    hold(Qt.Key.Key_Up, 6)
    assert grid.property("row") == 0 and home.property("zone") == "grid"


def thousand_game_grid(fake, request):
    games = fake.core._data["games"]
    templates = [g for g in games if not g.get("hidden")]
    games += [{**templates[n % len(templates)], "id": f"copy-{n}", "title": f"Copy {n}"} for n in range(len(games), 1044)]
    # The api reads the library as it is built: after the thousand are in it.
    look = request.getfixturevalue("looks")(1920, 1080)
    look.home()
    grid = look.find("homeGrid")
    until(lambda: grid.property("pages") >= 70, timeout_ms=30000)
    grid.setProperty("index", 4)
    until(lambda: grid.property("settled"))
    pump(500)
    return grid


def turned(grid, to):
    invoke(grid, "go", to)
    until(lambda: grid.property("settled") and abs(grid.property("slide") - grid.property("page") * grid.property("pitchPage")) < 1)
    pump(150)


# Across a page's edge, back, and the long jump to the last page.
TURNS = (15, 4, 1040)


@pytest.mark.slow
def test_a_page_turn_on_a_thousand_games_builds_only_the_pages_it_meets(fake, request):
    grid = thousand_game_grid(fake, request)
    built = []
    grid.slideChanged.connect(lambda: built.append(len(descendants(grid, "gridIcon"))))
    for to in TURNS:
        turned(grid, to)
        assert grid.property("page") == to // 15
        art = until(lambda: landed_art(grid), "the page it lands on shows its pictures")
        until(lambda art=art: all(a.property("progress") == 1 for a in art), "and they are drawn")
    assert built and max(built) <= 4 * 15, "never the whole library's icons"


@pytest.mark.slow
@pytest.mark.speed
def test_a_page_turn_on_a_thousand_games_keeps_each_frame_within_its_budget(fake, request, speed_limit):
    grid = thousand_game_grid(fake, request)
    # Offscreen draws on the GUI thread: a tick that comes late is a frame that did.
    ticks = []
    timer = QTimer(timerType=Qt.TimerType.PreciseTimer, interval=2)
    timer.timeout.connect(lambda: ticks.append(time.monotonic()))
    timer.start()
    worst = []
    for to in TURNS:
        ticks.clear()
        pump(20)
        turned(grid, to)
        worst.append(max(b - a for a, b in itertools.pairwise(ticks)))
    timer.stop()
    assert max(worst) < speed_limit(0.05, 1), f"a frame took {max(worst) * 1000:.0f} ms"


def landed_art(grid):
    """The pictures the icons of the page on screen show."""
    out = []
    for icon in descendants(grid, "gridIcon"):
        if icon.property("slot") // 15 == grid.property("page"):
            out += [i for i in descendants(icon, "iconArt") if str(i.property("source").toString()) and i.property("visible")]
    return out


def test_the_icon_under_the_cursor_is_named_from_the_start_and_its_art_makes_room_for_the_word(fake, request):
    for game in fake.core._data["games"]:
        game["title"] = "Xenoblade Chronicles X: Definitive Edition"
    look = request.getfixturevalue("looks")()
    look.home()
    grid = look.find("homeGrid")
    tile = until(lambda: (t := grid.property("currentTile")) is not None and t.property("lift") == 1 and t)
    [frame], [word] = descendants(tile, "iconFrame"), until(lambda: descendants(tile, "iconWord"))
    art, start = (item.mapRectToItem(tile, QRectF(0, 0, item.width(), item.height())) for item in (frame, word))
    assert art.bottom() < start.center().y() - start.height() / 4, "the word stands on the plate, under the picture"
    [name] = descendants(grid, "nameBubble")
    assert name.isVisible() and until(lambda: name.opacity() == 1, "with no move made")
    look.press(Qt.Key.Key_Down)
    button = look.find("userButton")
    until(lambda: grid.property("index") == 5 and name.opacity() == 1)
    plate, corner = (item.mapRectToScene(QRectF(0, 0, item.width(), item.height())) for item in (name, button))
    assert not plate.intersects(corner), "the name is not read through the user button"


def test_a_click_on_the_page_arrow_turns_the_page(api, looks):
    api.memory.set("wiiu.grid", json.dumps([None] * 15 + [{"app": "settings"}]))
    look = looks()
    look.home()
    grid = look.find("homeGrid")
    [arrow] = until(lambda: descendants(grid, "pageNext"))
    middle = arrow.mapToScene(QPointF(arrow.property("width") / 2, arrow.property("height") / 2))
    QTest.mouseClick(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, middle.toPoint())
    until(lambda: grid.property("page") == 1)


@pytest.mark.slow
def test_games_leaving_the_library_leave_the_plaza_and_its_last_one_brings_the_menu_back(api, fake, looks):
    look = looks()
    home = look.home()
    look.send(Qt.Key.Key_I)
    until(lambda: home.property("screen") == "plaza" and not home.property("moving"))

    def standing():
        return [g.property("id") for g in read(home, "plazaGames")]

    def remove(ids):
        for ident in ids:
            assert fake.remove(ident, False)
        fake.libraryChanged.emit(ids)

    gone = standing()[0]
    remove([gone])
    until(lambda: gone not in standing(), "a removed game stands there no more")
    remove([g["id"] for g in fake.core._data["games"] if not g.get("removed")])
    until(lambda: home.property("screen") == "grid", "an empty plaza has no way out: the menu shows")
    assert api.memory.get("wiiu.view") == "plaza"


def test_the_cursor_on_a_page_that_goes_returns_to_the_last_icon(api, fake, looks):
    first, game = [g["id"] for g in fake.core._data["games"][:2]]
    api.memory.set("wiiu.grid", json.dumps([{"game": first}] + [None] * 14 + [{"game": game}]))
    look = looks()
    home = look.home()
    grid = look.find("homeGrid")
    grid.setProperty("index", [bool(s and s.get("game") == game) for s in kept(api)].index(True))
    assert grid.property("page") == 1
    assert fake.remove(game, False)
    fake.libraryChanged.emit([game])
    until(lambda: grid.property("page") == 0 and home.property("focusedEntry") is not None)


@pytest.mark.slow
def test_close_software_on_the_home_menu_asks_before_the_game_stops(api, fake, looks, monkeypatch):
    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    look = looks()
    overlay = host.create_overlay(look.engine, look.window.size())
    api.home.attachOverlay(overlay)
    overlay.show()
    settle(overlay)
    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game")
    menu = overlay.findChild(QObject, "quickSettings")
    top, seen = menu.findChild(QObject, "homeMenuTop"), []
    top.yChanged.connect(lambda: seen.append(top.property("y")))
    api.home.openDock()
    overlay.requestActivate()
    until(lambda: menu.property("activeFocus"))
    until(lambda: top.property("y") == 0)
    assert len(seen) > 2 and seen == sorted(seen) and seen[0] < 0, "the top half slides down into place"

    def press(*keys):
        for k in keys:
            QTest.keyClick(overlay, k)

    def cursor():
        return read(menu, "rows")[menu.property("index")]["id"]

    press(Qt.Key.Key_Down, *[Qt.Key.Key_Right] * 8)
    assert cursor() == "sleep"
    fake.core.outputs_list = fake.core.outputs_list[:1]
    api.home.loadOutputs()
    until(lambda: "output" not in [r["id"] for r in read(menu, "rows")])
    assert cursor() == "sleep", "the cursor keeps its icon when another goes"
    press(Qt.Key.Key_Up, Qt.Key.Key_Up, Qt.Key.Key_Left, Qt.Key.Key_Left)
    assert cursor() == "quit"
    press(Qt.Key.Key_Return)
    assert cursor() == "keep", "the question opens on the safe answer"
    press(Qt.Key.Key_Return)
    assert api.universe.currentSession is not None and cursor() == "quit"
    press(Qt.Key.Key_Return, Qt.Key.Key_Right)
    assert cursor() == "quit"
    press(Qt.Key.Key_Return)
    until(lambda: api.universe.currentSession is None, "the second yes closes the game")
    overlay.close()


def test_the_home_menus_buttons_are_not_shrunk_at_the_largest_text(api, fake, looks, monkeypatch):
    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    look = looks(1280, 800)
    layout_screens.ACCESSIBLE.apply(look)
    overlay = host.create_overlay(look.engine, look.window.size())
    api.home.attachOverlay(overlay)
    overlay.show()
    settle(overlay)
    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game")
    api.home.openDock()
    overlay.requestActivate()
    menu = overlay.findChild(QObject, "quickSettings")
    until(lambda: menu.property("activeFocus"))
    settle(overlay)
    button = until(lambda: descendants(menu, "quickRow-menu"))[0]
    items = [button]
    for item in items:
        items.extend(item.childItems())
    label = next(i for i in items if type_name(i) == "QQuickText")
    drawn = QQmlExpression(QQmlEngine.contextForObject(label), label, "fontInfo.pixelSize").evaluate()[0]
    assert drawn >= label.property("font").pixelSize() - 1
    api.home.stop()
    until(lambda: api.universe.currentSession is None)
    overlay.close()


def test_controller_settings_on_the_home_menu_opens_the_controllers_page(api, fake, looks, monkeypatch):
    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    look = looks()
    overlay = host.create_overlay(look.engine, look.window.size())
    api.home.attachOverlay(overlay)
    overlay.show()
    settle(overlay)
    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game")
    menu = overlay.findChild(QObject, "quickSettings")
    api.home.openDock()
    overlay.requestActivate()
    until(lambda: menu.property("activeFocus"))
    menu.setProperty("index", [r["id"] for r in read(menu, "rows")].index("controller"))
    QTest.keyClick(overlay, Qt.Key.Key_Return)
    look.page("controllersPage")
    api.home.stop()
    until(lambda: api.universe.currentSession is None)
    overlay.close()
