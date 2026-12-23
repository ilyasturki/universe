import os
import re
import shutil
from pathlib import Path

import layout_screens
import pytest
from looks import Look, invoke, read, settle
from PySide6.QtCore import QCoreApplication, QObject, QPoint, QPointF, Qt
from PySide6.QtGui import QWheelEvent
from PySide6.QtQml import QQmlEngine, QQmlExpression
from PySide6.QtTest import QTest
from test_stats import played_today
from uitest import descendant, descendants, pump, until

from universe_ui import gamepad, host


@pytest.fixture
def ps3(api):
    shown = Look(api, "ps3", activate=False)
    overlay = host.create_overlay(shown.engine, shown.window.size())
    api.home.attachOverlay(overlay)
    overlay.show()
    settle(overlay)
    yield shown, overlay
    api.home.stop()
    until(lambda: api.universe.currentSession is None)
    overlay.close()
    shown.close()


def open_xmb(api, fake, overlay, game):
    fake.launch(game, "")
    until(lambda: api.home.shown == "game")
    api.home.openDock()
    overlay.requestActivate()
    until(overlay.isActive)
    xmb = overlay.findChild(QObject, "inGameXmb")
    until(lambda: xmb.property("open") is True)
    until(lambda: current(xmb) is not None)
    settle(overlay)
    return xmb


def current(xmb):
    column = xmb.property("column")
    return current_of(column) if column else None


def current_of(column):
    entry = column.property("current")
    if entry is None:
        return None
    return entry.toVariant() if hasattr(entry, "toVariant") else entry


def key(overlay, k):
    QTest.keyClick(overlay, k)
    settle(overlay)


def to(overlay, xmb, wanted):
    categories = [c["key"] for c in read(xmb, "categories")]
    steps = categories.index(wanted) - xmb.property("cat")
    for _ in range(abs(steps)):
        key(overlay, Qt.Key.Key_Right if steps > 0 else Qt.Key.Key_Left)


def shot(overlay, name):
    if where := os.environ.get("UNIVERSE_TEST_SHOTS"):
        QTest.qWait(700)
        overlay.grabWindow().save(os.path.join(where, name + ".png"))


@pytest.mark.slow
def test_the_cross_over_a_game_opens_on_it_and_asks_before_quitting(api, fake, ps3):
    _shown, overlay = ps3
    xmb = open_xmb(api, fake, overlay, "mirrors-edge")
    assert current(xmb)["key"] == "resume"
    shot(overlay, "ingame-game")
    key(overlay, Qt.Key.Key_F)
    until(lambda: xmb.property("menuUp") is True)
    shot(overlay, "ingame-options")
    key(overlay, Qt.Key.Key_Backspace)
    key(overlay, Qt.Key.Key_Down)
    assert current(xmb)["key"] == "quit"
    key(overlay, Qt.Key.Key_Return)
    shot(overlay, "ingame-quit")
    key(overlay, Qt.Key.Key_Return)
    assert api.universe.currentSession is not None, "No is the answer under the cursor"
    key(overlay, Qt.Key.Key_Return)
    key(overlay, Qt.Key.Key_Right)
    key(overlay, Qt.Key.Key_Return)
    until(lambda: api.universe.currentSession is None)


@pytest.mark.slow
def test_left_and_right_change_the_volume_while_it_is_picked_up(api, fake, ps3):
    _shown, overlay = ps3
    xmb = open_xmb(api, fake, overlay, "mirrors-edge")
    to(overlay, xmb, "settings")
    assert current(xmb)["key"] == "vol"
    was = api.home.volumePercent
    key(overlay, Qt.Key.Key_Return)
    key(overlay, Qt.Key.Key_Left)
    until(lambda: api.home.volumePercent < was)
    assert xmb.property("cat") == 1
    shot(overlay, "ingame-volume")
    key(overlay, Qt.Key.Key_Backspace)
    assert api.home.open
    key(overlay, Qt.Key.Key_Right)
    until(lambda: xmb.property("cat") == 2)
    key(overlay, Qt.Key.Key_Backspace)
    until(lambda: not api.home.open)


@pytest.mark.slow
def test_setup_is_left_below_its_last_row_for_the_answers(api):
    look = Look(api, "ps3")
    try:
        page = layout_screens._setup(look, "games")
        nav, rows = page.findChild(QObject, "setupNav"), page.findChild(QObject, "setupRows")
        look.press(Qt.Key.Key_Up)
        until(lambda: rows.property("activeFocus") is True)
        look.press(Qt.Key.Key_Down, len(read(rows, "model")))
        until(lambda: nav.property("activeFocus") is True)
    finally:
        look.close()


@pytest.mark.slow
def test_a_recording_picked_on_the_cross_opens_the_gallery_on_it(api):
    look = Look(api, "ps3")
    try:
        home = until(look.shown_home)
        keys = [c["key"] for c in read(home, "categories")]
        steps = keys.index("video") - home.property("cat")
        look.press(Qt.Key.Key_Right if steps > 0 else Qt.Key.Key_Left, abs(steps))
        here = lambda: read(home, "currentEntry") or {}
        until(lambda: here().get("key") == "all")
        look.press(Qt.Key.Key_Down)
        picked = here()
        look.press(Qt.Key.Key_Return)
        page = look.page("mediaGalleryPage")
        grid = page.findChild(QObject, "galleryGrid")
        until(lambda: (current_of(grid) or {}).get("key") == picked["key"], "the gallery lands on the recording")
    finally:
        look.close()


@pytest.mark.slow
def test_an_unlock_is_announced_by_the_consoles_own_banner(api, fake, ps3):
    _, overlay = ps3
    fake.launch("the-technomancer", "")
    until(lambda: api.home.shown == "game")
    api.home._unlocked({"name": "First Steps", "description": "", "icon": "", "rarityText": "", "grade": "gold"})
    name = until(lambda: descendants(overlay.contentItem(), "unlockName"))[0]
    assert name.property("text") == "First Steps"


# Seconds of a pad's d-pad held, from press to release, through the pad's own repeat and posting.
def hold(pad, button, seconds):
    now = [0.0]
    pad.mapper._clock = lambda: now[0]
    for event in pad.mapper.button(button, True):
        pad._post(*event)
    while now[0] < seconds:
        now[0] += 0.02
        for event in pad.mapper.tick():
            pad._post(*event)
        pump(5)
    for event in pad.mapper.button(button, False):
        pad._post(*event)
    pump(30)


@pytest.mark.slow
def test_a_direction_held_walks_the_cross_and_its_columns_at_the_consoles_pace(api):
    look = Look(api, "ps3")
    pad = gamepad.GamepadThread()
    pad.follow(api.theme)
    try:
        assert pad.mapper.pace == (0.3, pytest.approx(1 / 15, abs=0.001))
        home = until(look.shown_home)
        last = len(read(home, "categories")) - 1
        hold(pad, gamepad.BTN_DPAD_LEFT, 2.5)
        assert home.property("cat") == 0
        hold(pad, gamepad.BTN_DPAD_RIGHT, 2.5)
        assert home.property("cat") == last
        hold(pad, gamepad.BTN_DPAD_LEFT, 0.31)
        assert home.property("cat") == last - 2, "a press, then the first repeat at 300 ms"
        hold(pad, gamepad.BTN_DPAD_LEFT, 2.5)
        hold(pad, gamepad.BTN_DPAD_RIGHT, 0.01)
        assert home.property("cat") == 1
        column = home.property("currentColumn")
        hold(pad, gamepad.BTN_DPAD_DOWN, 2.5)
        assert column.property("index") == column.property("count") - 1
        hold(pad, gamepad.BTN_DPAD_UP, 2.5)
        assert column.property("index") == 0

        page = look.open("pages/ChangelogPage.qml")
        hold(pad, gamepad.BTN_DPAD_LEFT, 1.5)
        assert look.root.property("topPage") != page
        assert home.property("cat") == 1, "the hold that closed the page walks no further"
    finally:
        look.close()


@pytest.mark.slow
def test_accept_on_every_row_of_the_cross_opens_it(api):
    look = Look(api, "ps3")
    try:
        home = until(look.shown_home)
        for cat in range(len(read(home, "categories"))):
            invoke(home, "move", cat - home.property("cat"), False)
            until(lambda c=cat: home.property("cat") == c and home.property("currentColumn").property("activeFocus"))
            column = home.property("currentColumn")
            for i, entry in enumerate(read(column, "entries")):
                if entry.get("wide") or entry.get("heading"):
                    continue
                invoke(column, "jumpTo", i)
                look.press(Qt.Key.Key_Return)
                until(lambda: not home.property("activeFocus"), f"{entry['title']} opens nothing")
                for _ in range(3):
                    look.press(Qt.Key.Key_Backspace)
                    pump(50)
                    if home.property("activeFocus"):
                        break
                until(lambda c=column: c.property("activeFocus"), f"{entry['title']} does not come back")
    finally:
        look.close()


def test_a_column_that_shrinks_under_its_pick_raises_nothing(api):
    look = Look(api, "ps3")
    try:
        home = until(look.shown_home)
        column = home.property("currentColumn")
        invoke(column, "jumpTo", column.property("count") - 1)
        pump(100)
        column.setProperty("entries", read(column, "entries")[:2])
        pump(100)
        assert column.property("count") == 2
    finally:
        look.close()


def test_a_tap_on_a_pages_icon_goes_back_even_as_it_slides_in(api):
    look = Look(api, "ps3")
    try:
        home = until(look.shown_home)
        page = look.open("pages/StatsPage.qml")
        icon = until(lambda: descendants(page, "trailBack"))[0]
        until(icon.isVisible)
        at = icon.mapToScene(QPointF(icon.width() / 2, icon.height() / 2)).toPoint()
        QTest.mousePress(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, at)
        pump(400)
        QTest.mouseRelease(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, at)
        until(lambda: home.property("activeFocus"), "the icon does not go back")
    finally:
        look.close()


def test_the_play_records_stay_above_the_foots_rule_at_the_largest_text(api, fake):
    played_today(fake, ("the-technomancer", 40))
    look = Look(api, "ps3", 1280, 720)
    try:
        layout_screens.ACCESSIBLE.apply(look)
        page = look.open("pages/PlayRecordsPage.qml", {"gameId": "the-technomancer"})
        settle(look.window)
        rows = until(lambda: page.findChild(QObject, "playRecords"))
        frame = next(i for i in page.childItems() if i.property("contentBottom") is not None)
        assert rows.y() + rows.height() <= frame.property("contentBottom")
    finally:
        look.close()


def test_a_tap_on_a_rows_words_picks_it_and_the_next_one_opens_it(api):
    look = Look(api, "ps3")

    def tap():
        words = next(t for t in descendants(look.home(), "rowTitle") if t.property("text") == folder["title"] and seen_through(t) > 0.2)
        at = words.mapToScene(QPointF(words.width() / 2, words.height() / 2))
        gamepad.touch(look.window, [(at.x(), at.y())])

    try:
        column = look.home().property("currentColumn")
        folder = next(e for e in read(column, "entries") if e.get("act") == "library" or e["title"] == "All Games")
        tap()
        until(lambda: column.property("index") == read(column, "entries").index(folder))
        until(lambda: column.property("pos") == column.property("index"))
        tap()
        until(lambda: not look.root.property("onHome"), "the second tap opens nothing")
        assert look.page("libraryPage")
    finally:
        look.close()


@pytest.mark.slow
def test_the_cross_over_a_game_is_left_by_touch_and_by_the_mouse(api, fake, ps3):
    _shown, overlay = ps3
    xmb = open_xmb(api, fake, overlay, "mirrors-edge")
    pump(400)
    gamepad.touch(overlay, [(40, overlay.height() - 40)])
    until(lambda: xmb.property("open") is False, "a tap outside leaves the cross up")
    api.home.openDock()
    until(lambda: xmb.property("open") is True)
    pump(400)
    QTest.mouseClick(overlay, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, QPointF(40, overlay.height() - 40).toPoint())
    until(lambda: xmb.property("open") is False, "a click outside leaves the cross up")


SHIPPED = Path(__file__).resolve().parents[2]


def test_no_shipped_file_of_the_look_uses_the_console_makers_own_names():
    files = [f for f in (host.QML_DIR / "ps3").rglob("*") if f.suffix in (".qml", ".js")]
    files += [SHIPPED / "site/media/takes/ps3.toml", SHIPPED / "site/src/content/docs/docs/using/looks.mdx", SHIPPED / "README.md"]
    names = re.compile(r"\bXMB\b|XrossMediaBar|Rodin|\bSCE\b|PlayStation|DualShock")
    allowed = re.compile(r"trademark|controllers/supported")
    found = [
        f"{f.name}: {line.strip()}" for f in files if f.is_file() for line in f.read_text().splitlines() if names.search(line) and not allowed.search(line)
    ]
    assert found == []


def test_a_picture_has_the_focus_back_once_its_control_panel_goes(api):
    look = Look(api, "ps3")
    try:
        home = until(look.shown_home)
        look.press(Qt.Key.Key_Left, home.property("cat") - [c["key"] for c in read(home, "categories")].index("photo"))
        until(lambda: (read(home, "currentEntry") or {}).get("key") == "all")
        look.press(Qt.Key.Key_Down)
        look.press(Qt.Key.Key_Return)
        page = look.page("mediaGalleryPage")
        viewer = page.findChild(QObject, "galleryViewer")
        until(lambda: viewer.property("open"), "the picture never opened")
        look.press(Qt.Key.Key_F)
        until(lambda: look.window.activeFocusItem().objectName() == "viewerPanel", "the panel never took the keys")
        look.press(Qt.Key.Key_Escape)
        until(lambda: look.window.activeFocusItem().objectName() == "galleryViewer", "the hidden panel kept the focus")
    finally:
        look.close()


def test_accept_on_information_opens_the_screenshot_selected_and_starts_the_game_otherwise(api):
    look = Look(api, "ps3")
    try:
        look.home()
        look.press(Qt.Key.Key_I)
        page = look.page("softwareInfoPage")
        assert len(read(page, "screenshots")) > 1
        look.press(Qt.Key.Key_Down)
        look.press(Qt.Key.Key_Right)
        look.press(Qt.Key.Key_Right)
        look.press(Qt.Key.Key_Return)
        until(lambda: page.property("viewerOpen") is True, "the screenshot does not open")
        assert (page.property("shotIndex"), look.root.property("launching")) == (1, False)
        look.press(Qt.Key.Key_Escape)
        until(lambda: page.property("viewerOpen") is False)
        look.press(Qt.Key.Key_Up)
        look.press(Qt.Key.Key_Return)
        until(lambda: look.root.property("launching") is True, "the game does not start")
    finally:
        look.close()


def test_the_photo_column_follows_the_captures(api, fake, ps3):
    media = api.screens.media
    home = until(ps3[0].shown_home)

    def column():
        return [e["key"] for e in read(home, "entries")["photo"]][1:]

    def newest():
        return [r["key"] for r in media.latest("shot", 30)]

    until(lambda: not media.loading and newest())
    until(lambda: column() == newest())
    before = column()
    taken = fake.screenshots("")[0]
    shutil.copy(taken["path"], os.path.join(os.path.dirname(taken["path"]), "20991231-235959.png"))
    media.load()
    until(lambda: column() != before and column() == newest())


def test_a_long_text_is_edited_over_several_lines(api):
    look = Look(api, "ps3")
    try:
        until(look.shown_home)
        invoke(look.root, "prompt", {"title": "Prompt", "value": "word " * 80, "max": 4000}, None)
        field = until(lambda: next((f for f in descendants(look.window.contentItem(), "fieldValue") if f.isVisible()), None))
        until(lambda: field.property("lineCount") > 1)
    finally:
        look.close()


@pytest.mark.slow
def test_the_waves_settings_change_it_live_and_a_running_game_stops_it(api, fake):
    look = Look(api, "ps3")
    try:
        page = look.settings("themes")
        wave = look.find("wave")
        assert wave.property("sparkling") is True and wave.property("running") is True

        parts = read(page, "parts")
        at = next(i for i, part in enumerate(parts) if any(r.get("key") == "ps3Sparkles" for r in part["rows"]))
        look.press(Qt.Key.Key_Down, at)
        look.press(Qt.Key.Key_Return)
        rows = until(lambda: (f := look.window.activeFocusItem()) and f.property("currentRow") is not None and f, "in the wave's rows")

        def pick(key):
            keys = [r.get("key") for r in read(rows, "model")]
            look.press(Qt.Key.Key_Down if keys.index(key) > rows.property("index") else Qt.Key.Key_Up, abs(keys.index(key) - rows.property("index")))
            assert read(rows, "currentRow")["key"] == key
            look.press(Qt.Key.Key_Return)

        pick("ps3Sparkles")
        until(lambda: wave.property("sparkling") is False)
        pick("wave_original")
        until(lambda: wave.property("sparkling") is True)
        fake.launch("control", "")
        until(lambda: wave.property("running") is False)
    finally:
        api.home.stop()
        until(lambda: api.universe.currentSession is None)
        look.close()


def in_look(item, script):
    expression = QQmlExpression(QQmlEngine.contextForObject(item), item, script)
    value = expression.evaluate()
    assert not expression.hasError(), expression.error().toString()
    return value[0] if isinstance(value, tuple) else value


def seen_through(item):
    alpha = 1.0
    while item is not None:
        alpha *= item.opacity()
        item = item.parentItem()
    return alpha


def linear(channel):
    return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4


def light(rgb):
    return sum(w * linear(c) for w, c in zip((0.2126, 0.7152, 0.0722), rgb, strict=True))


def least_contrast(text, backdrop):
    """The text's own colour against the brightest point of the wave under it."""
    at, ink, alpha = text.mapToScene(QPointF(0, 0)), text.property("color"), seen_through(text)
    alpha *= ink.alphaF()
    points = [
        backdrop.pixelColor(int(at.x() + x), int(at.y() + y))
        for x in range(0, int(text.property("contentWidth")), 6)
        for y in range(0, int(text.height()), 4)
        if 0 <= at.y() + y < backdrop.height()
    ]
    worst = 99.0
    for point in points:
        under = (point.redF(), point.greenF(), point.blueF())
        over = [alpha * i + (1 - alpha) * u for i, u in zip((ink.redF(), ink.greenF(), ink.blueF()), under, strict=True)]
        a, b = sorted((light(over), light(under)), reverse=True)
        worst = min(worst, (a + 0.05) / (b + 0.05))
    return worst


@pytest.mark.slow
def test_titles_at_rest_read_on_the_wave_of_every_month_at_noon(api):
    look = Look(api, "ps3")
    try:
        page = look.home()
        titles = [
            t
            for t in descendants(page, "rowTitle")
            if t.isVisible() and t.property("text") and 0 <= t.mapToScene(QPointF(0, 0)).y() < look.window.height() and seen_through(t) > 0.2
        ]
        assert len(titles) >= 2
        for contrast, floor in ((False, 3), (True, 4.5)):
            api.theme.highContrast = contrast
            for month in range(1, 13):
                in_look(look.root, f'Theme.setWave("waveColour", "ps3Colour", {month})')
                pump(60)
                page.setVisible(False)
                settle(look.window)
                backdrop = look.window.grabWindow()
                page.setVisible(True)
                found = {t.property("text"): round(least_contrast(t, backdrop), 2) for t in titles}
                assert min(found.values()) >= floor, (contrast, month, found)
    finally:
        look.close()


def accept_hint(look):
    return next((h["label"] for h in read(look.root, "hints") if h["glyph"] == "A"), None)


@pytest.mark.slow
def test_a_row_that_does_nothing_offers_no_accept(api):
    look = Look(api, "ps3")
    try:
        look.open("pages/StoragePage.qml")
        page = look.page("storagePage")
        rows = until(lambda: page.findChild(QObject, "settingsRows"))
        until(lambda: len(read(rows, "model")) > 3)
        kinds = {}
        for at, row in enumerate(read(rows, "model")):
            if not row.get("heading"):
                rows.setProperty("index", at)
                kinds[row["key"].split(":")[0]] = accept_hint(look)
        assert kinds["root"] is None
        assert kinds["game"] is not None
        assert kinds["trash"] == api.screens.storage.question("trash:x")["confirm"]

        page = look.settings("doctor")
        rows = page.findChild(QObject, "settingsRows")
        until(lambda: any(r.get("type") == "info" for r in read(rows, "model")))
        look.press(Qt.Key.Key_Right)
        for at, row in enumerate(read(rows, "model")):
            if not row.get("heading"):
                rows.setProperty("index", at)
                assert (accept_hint(look) is None) == (row["type"] == "info"), row
    finally:
        look.close()


def test_the_options_panel_says_when_rows_lie_out_of_sight(api):
    look = Look(api, "ps3")
    try:
        page = look.library()
        until(lambda: in_look(page, "column.current ? column.current.key : ''"), "no game under the cursor")
        look.press(Qt.Key.Key_F)
        menu = look.menu()
        until(lambda: menu.property("open") is True)
        above, below = (until(lambda name=name: next(iter(descendants(menu, name)), None)) for name in ("moreAbove", "moreBelow"))
        until(lambda: below.isVisible() and not above.isVisible(), "no sign of the rows under the fold")
        menu.setProperty("index", len(read(menu, "items")) - 1)
        until(lambda: above.isVisible() and not below.isVisible(), "the last row leaves nothing below")
        look.press(Qt.Key.Key_Escape)
        until(lambda: menu.property("open") is False)

        invoke(look.root, "menu", "Options", [{"label": "One", "act": "one"}], None)
        until(lambda: menu.property("open") is True)
        assert not above.isVisible() and not below.isVisible()
    finally:
        look.close()


def test_one_back_leaves_an_entry_read_to_its_end_from_the_gallery_whose_rows_say_accept(api):
    look = Look(api, "ps3")
    try:
        look.home()
        gallery = look.open("pages/MediaGalleryPage.qml", {"tab": "journal"})
        until(lambda: read(gallery, "current"), "no entry under the cursor")
        assert "A" in [h["glyph"] for h in read(gallery, "hints")]
        look.press(Qt.Key.Key_Return)
        article = look.page("articlePage")
        until(lambda: read(article, "row"))
        look.press(Qt.Key.Key_Return)
        assert article.property("zone") != "text", "A goes on to what follows the text"
        look.press(Qt.Key.Key_Escape)
        until(lambda: look.root.property("topPage") == gallery, "B takes a second press")
    finally:
        look.close()


def test_the_wheel_moves_the_options_panel(api):
    look = Look(api, "ps3")
    try:
        page = look.library()
        until(lambda: in_look(page, "column.current ? column.current.key : ''"), "no game under the cursor")
        look.press(Qt.Key.Key_F)
        menu = look.menu()
        until(lambda: menu.property("open") is True)
        # A notch sent while the panel still slides in reaches nothing.
        pump(600)
        at = QPointF(look.window.width() - 100, look.window.height() / 2)
        turn = QWheelEvent(at, at, QPoint(), QPoint(0, -120), Qt.MouseButton.NoButton, Qt.KeyboardModifier.NoModifier, Qt.ScrollPhase.NoScrollPhase, False)
        before = menu.property("index")
        QCoreApplication.sendEvent(look.window, turn)
        until(lambda: menu.property("index") == before + 1, "a notch moved nothing")
    finally:
        look.close()


def test_the_information_page_points_at_screenshots_below_the_fold(api):
    look = Look(api, "ps3")
    try:
        look.home()
        page = look.open("pages/SoftwareInfoPage.qml", {"gameId": "the-technomancer"})
        cue = until(lambda: next(iter(descendants(page, "shotsBelow")), None))
        until(cue.isVisible, "nothing says the screenshots are below")
        look.press(Qt.Key.Key_Right)
        until(lambda: not cue.isVisible(), "they are on screen now")
    finally:
        look.close()


@pytest.mark.slow
def test_a_value_on_two_lines_keeps_off_the_hint_under_the_title(api, fake):
    fake.core._game("cyberpunk-2077").setdefault("launch", {})["prefix"] = "/mnt/games/prefixes/" + "a-very-long-game-name-" * 4
    look = Look(api, "ps3", 1280, 720)
    try:
        look.home()
        page = look.open("pages/GameSettingsPage.qml", {"gameId": "cyberpunk-2077"})
        until(lambda: in_look(page, "rows.count > 0"))
        sections = in_look(page, "form.groups.findIndex(g => g.rows.some(i => form.rows[i].key === 'launch.prefix'))")
        look.press(Qt.Key.Key_Down, int(sections))
        look.press(Qt.Key.Key_Return)
        look.press(Qt.Key.Key_F)
        at = until(lambda: in_look(page, "rows.model.findIndex(r => r.key === 'launch.prefix') + 1"), "no prefix row")
        in_look(page, f"rows.jumpTo({int(at) - 1})")

        def picked(name):
            row = descendant(read(page, "rows"), "crossCurrent")
            return row and descendant(row, name)

        value, desc = (until(lambda name=name: picked(name)) for name in ("rowValue", "rowDesc"))
        until(lambda: desc.isVisible() and value.property("lineCount") == 2, "the hint under a value on two lines")
        pump(600)
        assert value.mapToScene(QPointF(0, value.height())).y() <= desc.mapToScene(QPointF()).y()
        for row in (int(at) - 6, int(at) - 1):
            in_look(page, f"rows.jumpTo({row})")
            until(lambda row=row: abs(read(page, "rows").property("pos") - row) < 0.01)
    finally:
        look.close()


def test_the_wave_colours_are_picked_by_eye(api):
    look = Look(api, "ps3")
    try:
        page = look.settings("themes")
        colour = next(r for part in read(page, "parts") for r in part["rows"] if r.get("key") == "ps3Colour")
        invoke(page, "pickWave", colour["wave"])
        menu = look.menu()
        until(lambda: menu.property("open") is True)
        swatches = until(lambda: [s for s in descendants(menu, "menuSwatch") if s.isVisible()], "no colour is shown")
        shown = [s.property("color").name() for s in swatches]
        assert len(shown) == len(set(shown)) == len(read(menu, "items"))
    finally:
        look.close()


def test_a_long_word_on_a_settings_group_never_runs_into_its_name(api):
    look = Look(api, "ps3", width=1280, height=720)
    try:
        page = look.settings("runners")
        parts = page.findChild(QObject, "partList")
        until(lambda: len(read(parts, "entries")) > 2)
        settle(look.window)
        values = [v for v in descendants(parts, "rowValue") if v.isVisible()]
        assert all(v.property("lineCount") == 1 for v in values), [v.property("text") for v in values]
        whole = [(e["value"], e["desc"]) for e in read(parts, "entries")]
        assert [v or d for v, d in whole] == [p.get("detail") or "" for p in read(page, "parts")], "the words are kept"
    finally:
        look.close()


def test_the_pin_pad_is_drawn_in_the_looks_own_hand(api):
    look = Look(api, "ps3")
    try:
        api.lock.ask("Set a PIN", "set")
        lock = look.find("lockScreen")
        title = until(lambda: next((t for t in descendants(lock, "lockTitle") if t.isVisible()), None))
        assert title.property("font").family() == in_look(look.root, "Theme.family")
        assert len([k for k in descendants(lock, "lockKey") if k.isVisible()]) == 12
    finally:
        look.close()


def test_return_is_said_to_launch_only_what_it_would(api):
    look = Look(api, "ps3")
    try:
        page = look.home()
        game = page.property("currentGame").property("id")
        until(lambda: look.root.property("returnLaunches") == game)
        look.press(Qt.Key.Key_F)
        until(lambda: look.root.property("returnLaunches") is None, "a menu is up")
        look.press(Qt.Key.Key_Escape)
        until(lambda: look.root.property("returnLaunches") == game)
        look.press(Qt.Key.Key_Up)
        until(lambda: look.root.property("returnLaunches") == "", "a folder launches nothing")
    finally:
        look.close()
