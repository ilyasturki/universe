import pytest
from looks import Look, invoke, put_pad_offer_aside, read, settle
from PySide6.QtCore import QObject, QPointF, Qt
from PySide6.QtQml import QQmlEngine, QQmlExpression
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest
from uitest import descendant, until

from universe_ui import gamepad, host
from universe_ui.screens.controller import FakeWatcher


@pytest.fixture
def deck(api):
    shown = Look(api, "steam", height=800)
    settle(shown.window)
    yield shown.window, shown.root
    shown.close()


def hold(window, key, repeats):
    gamepad.post_key(key, True, window=window, now=True)
    for _ in range(repeats):
        gamepad.post_key(key, True, True, window=window, now=True)
    gamepad.post_key(key, False, window=window, now=True)


def test_a_on_a_collections_game_opens_its_page_and_start_its_options(deck):
    window, root = deck
    root.menuPick("library")
    library = until(lambda: descendant(window.contentItem(), "allSoftwarePage"), "the library")
    until(lambda: descendant(library, "grid").property("activeFocus"), "the grid has the cursor")
    QTest.keyClick(window, Qt.Key.Key_E)
    settle(window)
    QTest.keyClick(window, Qt.Key.Key_Return)
    group = until(lambda: (p := root.property("topPage")) and p.objectName() == "groupPage" and p, "the collection")
    settle(window)

    QTest.keyClick(window, Qt.Key.Key_F1)
    until(lambda: root.findChild(QQuickItem, "picker").property("open"), "Start opens the game's options")
    QTest.keyClick(window, Qt.Key.Key_Escape)
    until(lambda: group.property("activeFocus"), "back on the collection")
    settle(window)

    QTest.keyClick(window, Qt.Key.Key_Return)
    until(lambda: root.property("topPage").objectName() == "gamePage", "A opens the game's page")
    assert root.property("launching") is False


def test_the_magnifier_of_home_searches_games_and_settings(deck):
    window, root = deck

    def page():
        return root.property("topPage")

    def shown(name):
        return until(lambda: page() is not None and page().objectName() == name and page(), f"{name} is not shown")

    QTest.keyClick(window, Qt.Key.Key_Up)
    QTest.keyClick(window, Qt.Key.Key_Return)
    search = shown("searchPage")
    settle(window)
    until(lambda: search.property("search").property("ready"), "the settings are indexed")
    search.property("search").setProperty("query", "technomancer")
    grid = descendant(search, "searchGames")
    until(lambda: grid.property("count") == 1, "the game is found")
    QTest.keyClick(window, Qt.Key.Key_F1)
    until(lambda: grid.property("activeFocus"), "Start goes to the hits")
    QTest.keyClick(window, Qt.Key.Key_Return)
    assert shown("gamePage").property("game").property("id") == "the-technomancer"
    QTest.keyClick(window, Qt.Key.Key_Escape)
    until(lambda: grid.property("activeFocus"), "back on the hit")

    search.property("search").setProperty("query", "mangohud")
    until(lambda: grid.property("count") == 0, "no game of that name")
    QTest.keyClick(window, Qt.Key.Key_E)
    until(lambda: search.property("hits") > 0 and search.property("tab") == 1, "the settings tab")
    until(lambda: search.property("rows").property("activeFocus"), "the cursor is on a setting")
    QTest.keyClick(window, Qt.Key.Key_Return)
    until(lambda: page().objectName() != "searchPage", "the hit opens its page")


def test_the_side_bar_of_settings_touches_the_screens_edge(deck):
    _, root = deck
    invoke(root, "push", "pages/SettingsPage.qml", {})
    rail = until(lambda: root.property("topPage") and descendant(root.property("topPage"), "sectionRail"), "settings are open")
    until(lambda: rail.mapToScene(QPointF(0, 0)).x() == 0, "the rail starts at the screen's left edge")


def test_nothing_shows_through_the_footer(deck):
    _, root = deck
    assert descendant(root, "hintBar").property("color").alpha() == 255


def test_the_backdrop_of_a_choice_list_is_dark_in_one_frame(deck):
    window, root = deck
    picker = descendant(root, "picker")
    QTest.keyClick(window, Qt.Key.Key_F1)
    assert picker.property("open")
    assert descendant(picker, "modalScrim").property("opacity") == 1.0


def test_the_controllers_section_acts_on_the_pad_without_leaving_settings(deck, api):
    window, root = deck
    api.screens.controller.start(FakeWatcher("dualsense-edge"))
    invoke(root, "push", "pages/SettingsPage.qml", {"section": "controllers"})
    page = until(lambda: root.property("topPage"), "settings are open")

    def keys():
        return [r.get("key") for r in page.property("content").toVariant()]

    until(lambda: {"test", "walk", "buttons", "find"} <= set(keys()), "the pad's actions are listed")
    put_pad_offer_aside(window)
    settle(window)
    QTest.keyClick(window, Qt.Key.Key_Right)
    rows = page.property("content").toVariant()
    for _ in range(keys().index("test")):
        QTest.keyClick(window, Qt.Key.Key_Down)
    assert rows[keys().index("test")]["key"] == "test"
    QTest.keyClick(window, Qt.Key.Key_Return)
    pads = until(lambda: (p := root.property("topPage")) and p.objectName() == "controllersPage" and p, "the test's page")
    until(lambda: pads.property("testing"), "the test runs at once")


def test_the_menu_over_a_game_has_its_column_beside_the_places(deck, fake):
    window, root = deck
    menu = root.findChild(QQuickItem, "mainMenu")

    def open_menu():
        root.openDrawer("menu")
        until(lambda: menu.property("slide") == 1, "the menu is in")

    def on():
        return menu.property("entries").toVariant()[menu.property("index")]

    fake.launch("batman-arkham-origins", "")
    until(lambda: root.property("sessionRunning"), "a game runs")
    settle(window)
    open_menu()
    assert on()["id"] == "resume"
    for _ in range(8):
        QTest.keyClick(window, Qt.Key.Key_Down)
    assert on()["id"] == "close", "down stays in the game's column"
    QTest.keyClick(window, Qt.Key.Key_Left)
    assert on()["id"] == "home", "left reaches the places, on the one the menu lies over"
    QTest.keyClick(window, Qt.Key.Key_Down)
    assert on()["id"] == "library"
    QTest.keyClick(window, Qt.Key.Key_Right)
    assert on()["id"] == "resume"
    for act, page in [("padSettings", "controllersPage"), ("details", "gamePage"), ("achievements", "achievementsPage")]:
        open_menu()
        while on()["id"] != act:
            QTest.keyClick(window, Qt.Key.Key_Down)
        QTest.keyClick(window, Qt.Key.Key_Return)
        until(lambda page=page: (p := root.property("topPage")) and p.objectName() == page, page)
        settle(window)
        root.goHome()
        settle(window)


def test_a_held_direction_walks_the_row_the_grid_and_the_menu(deck):
    window, root = deck
    home = root.findChild(QQuickItem, "homePage")
    hold(window, Qt.Key.Key_Right, 4)
    assert home.property("index") == 5
    hold(window, Qt.Key.Key_Left, 2)
    assert home.property("index") == 2

    root.menuPick("library")
    until(lambda: root.property("depth") == 1, "the library")
    grid = until(lambda: descendant(window.contentItem(), "grid"), "the library grid")
    until(lambda: grid.property("activeFocus"), "the grid has the cursor")
    settle(window)
    hold(window, Qt.Key.Key_Right, 3)
    assert grid.property("index") == 4
    hold(window, Qt.Key.Key_Left, 2)
    assert grid.property("index") == 1

    root.openDrawer("menu")
    menu = root.findChild(QQuickItem, "mainMenu")
    until(lambda: menu.property("slide") == 1, "the menu is in")
    before = menu.property("index")
    hold(window, Qt.Key.Key_Down, 3)
    assert menu.property("index") == before + 4


@pytest.mark.slow
@pytest.mark.parametrize("place", ["home", "library", "install", "journal", "media", "downloads", "stats", "controllers", "settings", "power", "quick"])
def test_accept_on_a_places_controls_raises_nothing(deck, place):
    window, root = deck
    for down in range(4):
        root.setProperty("drawer", "")
        root.goHome()
        root.menuPick(place)
        QTest.qWait(50)
        settle(window)
        for _ in range(down):
            QTest.keyClick(window, Qt.Key.Key_Down)
        QTest.keyClick(window, Qt.Key.Key_Return)
        QTest.qWait(50)
        settle(window)
        for _ in range(3):
            QTest.keyClick(window, Qt.Key.Key_Escape)


def test_sleep_from_the_quick_access_leaves_the_keys_to_the_page_under_it(deck, api, fake):
    window, root = deck
    until(lambda: "suspend" in api.system.actions, "the system can sleep")
    root.openDrawer("quick")
    quick = root.findChild(QQuickItem, "quickAccess")
    until(lambda: quick.property("activeFocus") and quick.property("slide") == 1, "the quick access has the keys")
    until(lambda: quick.property("current").property("id").toString() == "sleep" or QTest.keyClick(window, Qt.Key.Key_Down), "the cursor on Sleep")
    QTest.keyClick(window, Qt.Key.Key_Return)
    until(lambda: fake.core.powered == ["suspend"], "the console sleeps")
    until(lambda: descendant(window.contentItem(), "homePage").property("activeFocus"), "home has the keys back")
    QTest.keyClick(window, Qt.Key.Key_Escape)
    until(lambda: root.property("drawer") == "menu", "B on home opens the menu")


def test_quick_settings_over_a_game_has_the_header_and_hints_and_only_what_the_game_has(api, fake):
    look = Look(api, "steam", activate=False)
    overlay = host.create_overlay(look.engine, look.window.size())
    api.home.attachOverlay(overlay)
    overlay.show()
    try:
        fake.launch("mirrors-edge", "")
        until(lambda: api.home.shown == "game")
        api.home.openDock()
        overlay.requestActivate()
        panel = overlay.findChild(QObject, "quickSettings")
        until(lambda: panel.property("activeFocus"))
        assert "achievements" not in [e["id"] for e in read(panel, "entries")], "the game has none"
        header, footer = panel.findChild(QQuickItem, "topBar"), panel.findChild(QQuickItem, "hintBar")
        until(lambda: header.isVisible() and footer.isVisible(), "the header and the hints, as over the launcher")
        assert {"A", "B"} <= {h["glyph"] for h in read(footer, "hints")}
    finally:
        api.home.stop()
        until(lambda: api.universe.currentSession is None)
        overlay.close()
        look.close()


def test_a_long_name_heads_the_options_menu_on_two_lines_not_in_small_print(api):
    look = Look(api, "steam")
    try:
        api.theme.textSize = "larger"
        settle(look.window)
        invoke(look.root, "menu", "The Elder Scrolls V: Skyrim Special Edition, Anniversary Upgrade", [{"label": "One", "act": "one"}], None)
        heading = until(lambda: descendant(look.window.contentItem(), "pickerTitle"))
        until(heading.isVisible)
        until(lambda: heading.property("lineCount") == 2, "the name on two lines")
        assert QQmlExpression(QQmlEngine.contextForObject(heading), heading, "fontInfo.pixelSize === font.pixelSize").evaluate()[0]
    finally:
        look.close()


def test_the_home_scrolled_down_gives_the_header_its_own_ground(deck):
    window, root = deck
    bar, band = (root.findChild(QQuickItem, name) for name in ("topBar", "homeBand"))
    for zone in ("tabs", "cards"):
        QTest.keyClick(window, Qt.Key.Key_Down)
        until(lambda: band.isVisible() and band.opacity() == 1.0, f"a ground under the {zone}")
        settle(window)
        assert band.mapRectToScene(band.boundingRect()).contains(bar.mapRectToScene(bar.boundingRect())), "the whole header is on it, off the art"
