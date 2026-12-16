import os
import shutil

import layout
import pytest
from layout_screens import args_for
from looks import (
    LOOKS,
    MENU,
    FocusTrace,
    Look,
    activate,
    call,
    content_rows,
    current_row,
    focus_names,
    held_notices,
    invoke,
    lit_fraction,
    lit_rows,
    loaded,
    notices,
    read,
    render,
    settle,
)
from PySide6.QtCore import QCoreApplication, QDeadlineTimer, QEvent, QObject, QRectF, Qt, QUrl
from PySide6.QtGui import QKeyEvent
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest
from uitest import descendant, descendants, own, pump, record, scaled, until

from universe_ui import host
from universe_ui.errors import UniverseError
from universe_ui.screens.settings import runner_logo
from universe_ui.themes import THEMES


def count_frames(window, ms):
    frames = []
    window.frameSwapped.connect(lambda: frames.append(1))
    pump(ms)
    window.frameSwapped.disconnect()
    return len(frames)


# QML's Image.Ready.
IMAGE_READY = 1


def game_id(page):
    game = page.property("currentGame")
    return game.property("id") if game is not None else None


@pytest.mark.slow
def test_the_scene_holds_still_behind_the_game(api, fake, monkeypatch):
    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    _engine, window = render(api)
    fake.launch("mirrors-edge", "")
    until(lambda: api.home.shown == "game")
    until(lambda: count_frames(window, 200) == 0, "the scene goes still under the game")
    covered = count_frames(window, 600)
    api.home.toLauncher()
    until(lambda: api.home.shown == "launcher")
    shown = count_frames(window, 600)
    assert covered <= 3 < shown, f"{covered} frames under the game, {shown} with the launcher up: the badge pulses and the hero drifts only when seen"


@pytest.mark.parametrize("name", LOOKS)
def test_a_switch_lands_once_on_the_new_look_s_themes_section(api, name):
    shown = Look(api, next(other for other in LOOKS if other != name))
    shown.switch(name)
    page = shown.page("settingsPage")
    until(lambda: page.property("sectionId") == "themes", "a switch lands on the new look's Themes")
    assert page.property("level") in (None, "section"), "on the section itself, not the list of sections"
    content = read(page, "content")
    rows = content["rows"] if isinstance(content, dict) else content
    keys = {r.get("key") for r in rows}
    assert "sound_dir" in keys
    assert ("affiliation" in keys) == (name != "reprise"), "the console look-alikes alone say they are not the consoles'"
    if name == "reprise":
        groups = {g["title"]: [rows[i]["key"] for i in g["rows"]] for g in content["groups"]}
        assert groups == {"Look": ["theme", "more"], "Sounds": ["sound_dir"], "Startup": ["boot_intro"]}
    assert api.theme.landing == "", "taken once"
    shown.close()


reprise = pytest.mark.parametrize("look", ["reprise"], indirect=True)
switch2 = pytest.mark.parametrize("look", ["switch2"], indirect=True)
stacked = pytest.mark.parametrize("look", ["switch2", "ps5"], indirect=True)


@pytest.mark.slow
@reprise
def test_a_look_picked_on_switch2_then_left_at_once_runs_nothing_its_settings_queued(look, api):
    look.settings("themes")
    settle(look.window)
    trace = FocusTrace(look.window)
    look.switch("switch2")
    until(lambda: look.page("settingsPage").property("shownId") == "themes")
    settle(look.window)
    assert trace.stop().foreign("settingsPage") == []
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Escape)
    look.home()
    settle(look.window)
    assert trace.stop().foreign("settingsPage", "homePage") == []
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Down)
    look.press(Qt.Key.Key_Right, 4)
    look.press(Qt.Key.Key_Return)
    look.page("controllersPage")
    settle(look.window)
    assert trace.stop().foreign("homePage", "bottomBar", "controllersPage") == []
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Return)
    page = look.page("settingsPage")
    look.press(Qt.Key.Key_Up, 2)
    look.press(Qt.Key.Key_Return)
    until(lambda: page.property("shownId") == "themes" and page.property("zone") == "rows", "the crawl's path ends on the Themes rows")
    assert trace.stop().foreign("controllersPage", "settingsPage") == []
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Down, 3)
    look.press(Qt.Key.Key_Return)
    assert api.theme.current == "reprise", "A on the first look picks Universe, whose Settings lands on Themes"
    look.switch("ps5")
    page = look.page("settingsPage")
    until(lambda: page.property("sectionId") == "themes", "the next look lands on its own Themes")
    assert api.theme.landing == ""
    until(lambda: page.property("activeFocus") is True and page.property("zone") == "parts")
    before = look.window.activeFocusItem()
    look.press(Qt.Key.Key_Right)
    until(lambda: page.property("zone") == "rows" and look.window.activeFocusItem() != before, "Right after landing moves focus from the parts to their rows")
    settle(look.window)
    assert trace.stop().foreign("settingsPage", "tabKeyHold") == []


@pytest.mark.parametrize("skip", [pytest.param(True, id="skipped"), pytest.param(False, id="played", marks=pytest.mark.slow)])
@pytest.mark.parametrize("name", LOOKS)
def test_the_intro_plays_then_leaves_home_the_focus_and_no_press(fake, tmp_path, name, skip):
    from PySide6.QtTest import QTest

    from universe_ui.api import Api
    from universe_ui.screens.network import FAKE as FAKE_NET
    from universe_ui.screens.power import FAKE

    def has_focus(item):
        at = look.window.activeFocusItem()
        while at is not None and at != item:
            at = at.parentItem()
        return at is not None

    api = Api(fake, memory_path=str(tmp_path / "memory.json"), theme=name, power_root=FAKE, net_root=FAKE_NET, boot=True)
    try:
        look = Look(api, name)
        boot = look.find("boot")
        home = look.home()
        start = until(lambda: game_id(home))
        assert api.boot.running and boot.property("visible")
        accent = next(t["accent"] for t in THEMES if t["id"] == name)
        assert boot.property("accent").name() == api.theme.accent == accent, "the look's accent reaches the intro"
        until(lambda: boot.property("t") > 0, "it plays from the first frame")
        if skip:
            QTest.keyClick(look.window, Qt.Key.Key_Right)
            until(lambda: not api.boot.running, "a press skips it", 1000)
        else:
            until(lambda: not api.boot.running, "it ends by itself", 3000)
        assert game_id(home) == start, "the press that skipped stays the intro's"
        until(lambda: has_focus(home), "home holds the focus")
        QTest.keyClick(look.window, Qt.Key.Key_Right)
        until(lambda: game_id(home) != start, "the next press moves home")
        assert not boot.property("visible")
        look.switch("ps5" if name != "ps5" else "reprise")
        assert not api.boot.running and not boot.property("visible"), "a switch does not replay it"
        look.close()
    finally:
        api.shutdown()


@reprise
def test_the_media_tab_and_the_screenshots_page(look, api):
    root = look.root
    root.goToTab(root.property("mediaTab"))
    page = look.page("mediaPage")
    until(lambda: not api.screens.media.loading and read(page, "rows"))
    rows = read(page, "rows")
    assert root.property("tabIndex") == root.property("mediaTab") and read(page, "current")["kind"] in ("shot", "recording", "journal")
    assert {r["kind"] for r in rows} == {r["kind"] for r in read(page, "shown")} == {"shot", "recording", "journal"}, "one grid, every kind on at first"

    until(
        lambda: any(
            c.property("kind") == "journal" and descendants(c, "mediaPicture")[0].property("source").toString() for c in descendants(page, "mediaCard")
        ),
        "a journal entry's card shows its first picture",
    )

    def kinds_shown():
        return {r["kind"] for r in read(page, "shown")}

    page.setProperty("index", 0)
    settle(look.window)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Up)
    until(lambda: "mediaFilters" in focus_names(look.window), "▲ from the first row: the filters")
    assert [f["kind"] for f in read(page, "filters")] == ["shot", "recording", "journal"] and page.property("filterIndex") == 0
    assert {h["glyph"] for h in read(page, "hints")} == {"A", "B"}
    look.press(Qt.Key.Key_Return)
    until(lambda: kinds_shown() == {"recording", "journal"}, "A hides the screenshots")
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Return)
    until(lambda: kinds_shown() == {"journal"})
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Return)
    assert kinds_shown() == {"journal"}, "the last kind on stays on"
    assert read(page, "current")["key"] == read(page, "shown")[0]["key"] and read(page, "current")["kind"] == "journal"
    look.press(Qt.Key.Key_Left, 2)
    look.press(Qt.Key.Key_Return)
    until(lambda: kinds_shown() == {"shot", "journal"}, "several kinds at once")
    look.press(Qt.Key.Key_Up)
    until(lambda: "tabBar" in focus_names(look.window), "▲ again: the tab bar")
    look.press(Qt.Key.Key_Down)
    until(lambda: "mediaFilters" in focus_names(look.window))
    look.press(Qt.Key.Key_Down)
    until(lambda: focus_names(look.window)[-1] == "mediaPage", "▼ to the grid")
    settle(look.window)
    assert trace.stop().foreign("mediaPage", "tabBar") == [], "every frame of the way: the focus on the page or the tab bar"
    page.setProperty("kinds", ["shot", "recording", "journal"])
    until(lambda: len(read(page, "shown")) == len(rows))
    for i, r in enumerate(rows):
        page.setProperty("index", i)
        journal = ["Y"] if r.get("hasJournal") and r["kind"] != "journal" else []
        assert {h["glyph"] for h in read(page, "hints")} == {"A", "X", *journal, "Start", "B"}, "Y reads the item's journal entry when it has one"
    assert any(r.get("hasJournal") and r["kind"] != "journal" for r in rows) and not all(r.get("hasJournal") for r in rows)
    shots = [r["key"] for r in read(page, "shotRows")]
    picked = next(r["key"] for r in rows if r["kind"] == "shot" and r["gameId"] == "the-technomancer" and r["key"] not in (shots[0], shots[-1]))
    page.setProperty("index", [r["key"] for r in rows].index(picked))
    page.open()
    until(lambda: page.property("lightbox") is True and page.property("modal") is True)
    assert page.property("shotIndex") == shots.index(picked), "the lightbox opens on the shot picked"
    look.press(Qt.Key.Key_Right)
    assert read(page, "current")["key"] == shots[shots.index(picked) + 1], "▶ steps to the next shot"
    look.press(Qt.Key.Key_Left)
    page.setProperty("lightbox", False)
    game = page.property("currentGame")
    assert game is not None and game.property("id") == "the-technomancer"
    look.open("pages/ScreenshotsPage.qml", {"game": game, "name": read(page, "current")["name"]})
    assert root.property("subOpen") is True
    shots = api.screens.shots
    until(lambda: shots.gameId == "the-technomancer" and shots.count > 0, "the sub-page loaded the game's shots")
    root.closeSub()
    until(lambda: root.property("subOpen") is False)


@pytest.fixture(params=["core", "rows"])
def unreadable_media(request, fake, monkeypatch):
    """The media read failing from the first look on: the core's read, or the rows built from it off the UI thread."""
    from universe_ui.screens import media as screen

    failing = [True]
    real = fake.core.media if request.param == "core" else screen._build_media

    def failed(arg):
        if failing:
            if request.param == "core":
                raise UniverseError("Io", "the recordings folder could not be read")
            raise OSError("the recordings folder could not be read")
        return real(arg)

    if request.param == "core":
        monkeypatch.setattr(fake.core, "media", failed)
    else:
        monkeypatch.setattr(screen, "_build_media", failed)
    return failing


@pytest.mark.parametrize("look", ["reprise", "ps5"], indirect=True)
def test_a_media_tab_that_cannot_read_says_why_and_a_reads_again(unreadable_media, look, api):
    store = api.screens.media
    if look.stacked:
        page = look.open("pages/MediaGalleryPage.qml")
    else:
        look.root.goToTab(look.root.property("mediaTab"))
        page = look.page("mediaPage")
    until(lambda: store.error == "the recordings folder could not be read" and not store.loading, "the read fails, and stops loading")
    settle(look.window)
    assert read(page, "shown") == []
    if not look.stacked:
        assert next(h for h in read(page, "hints") if h["glyph"] == "A")["label"] == "Try again"
    unreadable_media.clear()
    look.press(Qt.Key.Key_Return)
    until(lambda: read(page, "shown") and store.error == "" and not store.loading, "A reads the media again")

    shown = notices(look.engine)
    unreadable_media.append(True)
    store.load()
    failed = until(lambda: (n := shown()) and n.get("error") and n, "a failed read over the rows says so in a notice")
    assert failed["text"] == "the recordings folder could not be read"
    until(lambda: not store.loading)
    assert read(page, "shown") and store.error == "", "and the rows stay"


@reprise
def test_the_media_tab_removes_a_recording_and_a_journal_entry_alone(look, api, fake):
    root = look.root
    root.goToTab(root.property("mediaTab"))
    page = look.page("mediaPage")
    menu = page.findChild(QObject, "mediaMenu")
    until(lambda: not api.screens.media.loading and read(page, "rows"))

    def actions():
        return [i.get("action") for i in read(menu, "items") or []] if menu.property("open") else []

    def choose(action):
        until(lambda: action in actions(), f"no {action} in the menu")
        step = actions().index(action) - menu.property("index")
        look.press(Qt.Key.Key_Down if step > 0 else Qt.Key.Key_Up, abs(step))
        look.press(Qt.Key.Key_Return)

    def recorded(game, session):
        return any(line["session"] == session and line.get("recording") for line in fake.sessions(game))

    def journaled(game, session):
        return any(e["session"] == session for e in fake.journal(game))

    def keys():
        return [r["key"] for r in read(page, "rows")]

    def remove(key, question):
        page.setProperty("index", keys().index(key))
        look.press(Qt.Key.Key_F1)
        choose("remove")
        until(lambda: actions() == question, f"{key}: {actions()}")
        choose("remove!")

    recording = next(r for r in read(page, "rows") if r["kind"] == "recording")
    game, session = recording["gameId"], recording["session"]
    assert recorded(game, session) and journaled(game, session), "the fixture's newest recording has its entry"
    remove(recording["key"], ["", "remove!", "remove-both!"])
    until(lambda: recording["key"] not in keys(), "the recording leaves the grid")
    assert not recorded(game, session) and journaled(game, session), "trashed alone: its entry stays"
    remove(f"journal:{game}:{session}", ["", "remove!"])
    until(lambda: not journaled(game, session), "the entry, its recording gone, is asked about alone")


def test_trash_both_keeps_the_entry_and_its_page_when_the_recording_stays(look, api, fake, monkeypatch):
    from universe_ui.fake_core import UniverseError

    def refused(ident, session_id):
        raise UniverseError("Io", "the trash refused the file")

    game = "the-technomancer"

    def recorded():
        return {line["session"] for line in fake.sessions(game) if line.get("recording")}

    session = next(e["session"] for e in fake.journal(game) if e.get("state", "written") == "written" and e["session"] in recorded())

    def journaled():
        return any(e["session"] == session for e in fake.journal(game))

    def trash_both():
        if look.stacked:
            top = look.root.property("topPage")
            look.press(Qt.Key.Key_F1)
            if look.name == "ps5":
                menu = look.menu()
                until(lambda: menu.property("open") is True)
                look.press(Qt.Key.Key_Down, [i["act"] for i in read(menu, "items")].index("remove") - menu.property("index"))
                look.press(Qt.Key.Key_Return)
            dialog = look.dialog()
            until(lambda: dialog.property("open") is True, "Trash both asks first")
            look.press(Qt.Key.Key_Right, 2)
            look.press(Qt.Key.Key_Return)
            until(lambda: dialog.property("open") is False)
            settle(look.window)
            return look.root.property("topPage") == top
        menu = page.findChild(QObject, "journalMenu")
        look.press(Qt.Key.Key_F1)
        for action in ("remove", "remove-both!"):
            until(lambda action=action: menu.property("open") and action in [i.get("action") for i in read(menu, "items")], f"no {action}")
            look.press(Qt.Key.Key_Down, [i.get("action") for i in read(menu, "items")].index(action) - menu.property("index"))
            look.press(Qt.Key.Key_Return)
        until(lambda: not menu.property("open"))
        settle(look.window)
        return page.property("activeFocus") and page.property("mode") == 1

    if look.stacked:
        page = look.open("pages/ArticlePage.qml", {"gameId": game, "session": session})
        until(lambda: read(page, "row"))
    else:
        page = look.open("pages/JournalPage.qml", {"game": api.allGames.byId(game), "session": session})
        until(lambda: (read(page, "current") or {}).get("session") == session)
        look.press(Qt.Key.Key_Return)
        until(lambda: page.property("mode") == 1, "A reads the entry")
    monkeypatch.setattr(fake.core, "remove_recording", refused)
    assert trash_both(), "the page stays on the entry"
    assert journaled() and session in recorded(), "the recording stayed: so does its entry"
    monkeypatch.undo()
    assert not trash_both(), "trashed: the page leaves the entry"
    until(lambda: not journaled() and session not in recorded(), "both go once the trash takes the file")


def test_the_top_bar_marks_an_entry_being_written_and_the_notices_follow_it(look, api, fake, monkeypatch):
    look.home()
    mark = look.find("journalMark")
    shown = notices(look.engine)
    assert mark.property("visible") is False
    entries = fake.core._data["journal"]["the-technomancer"]
    pending = {
        "session": "20260912-200000",
        "game": "the-technomancer",
        "state": "pending",
        "started_at": "2026-09-12T20:00:00+02:00",
        "title": "",
        "paragraphs": [],
        "images": [],
    }
    entries.insert(0, dict(pending))
    fake.entryWritten.emit("20260912-200000", "the-technomancer")
    until(lambda: mark.property("visible"), "a pending entry shows the mark")
    until(lambda: (n := shown()) and n["key"] == "journal:20260912-200000" and not n["error"])
    entries[0].update(state="failed", paragraphs=["codex timed out"])
    fake.entryWritten.emit("20260912-200000", "the-technomancer")
    until(lambda: not mark.property("visible"), "resolved, the mark goes")
    until(lambda: (n := shown()) and n["key"] == "journal:20260912-200000" and n["error"], "the failure is told")

    # A run whose unit died is no longer listed, its file still pending: put off and retried, so nothing is told.
    entries.insert(0, dict(pending, session="20260913-100000"))
    fake.entryWritten.emit("20260913-100000", "the-technomancer")
    until(lambda: mark.property("visible"))
    told = record(api.screens.pendingJournals.resolved)
    monkeypatch.setattr(fake.core, "pending_journals", list)
    fake.entryWritten.emit("", "the-technomancer")
    until(lambda: not mark.property("visible"))
    assert told == []


@reprise
def test_the_tab_bar_search_finds_the_settings_under_the_games(look, api):
    root = look.root
    root.openSearch()
    overlay = look.find("searchOverlay")
    search = api.screens.search
    until(lambda: search.ready)
    assert {"install", "controller"} <= {s["id"] for s in search.sections}, "indexed with Reprise's sections before Settings ever opened"
    overlay.setProperty("query", "techno")
    until(lambda: overlay.property("hasGames") is True and overlay.property("hasSettings") is False, "a title alone: the cover, not the game's every setting")
    overlay.setProperty("query", "quit")
    until(
        lambda: {"page": "section", "id": "about", "key": "", "module": ""} in [r["target"] for r in search.results],
        "Quit lives in About: its word finds About",
    )
    overlay.setProperty("query", "")
    for ch in "dolphin":
        QTest.keyClick(look.window, ch)
    until(lambda: overlay.property("query") == "dolphin")
    logo = runner_logo("dolphin")

    def images(item):
        for child in item.childItems():
            if child.property("progress") is not None and child.property("source") is not None:
                yield child
            yield from images(child)

    until(lambda: any(i.property("source").toString() == logo and i.property("progress") == 1 for i in images(overlay)), "a runner's hit shows its logo")
    overlay.setProperty("query", "vrr")
    until(lambda: overlay.property("hasSettings") is True and overlay.property("hasGames") is False)
    overlay.toResults()
    until(lambda: overlay.property("zone") == "settings")
    assert {h["glyph"] for h in read(overlay, "hints")} == {"A", "B"}
    look.press(Qt.Key.Key_Return)
    page = look.page("settingsPage")
    assert root.property("searchOpen") is False and root.property("tabIndex") == root.property("settingsTab")
    cards = page.findChild(QObject, "settingsCards")
    until(
        lambda: page.property("sectionId") == "launch" and (read(cards, "currentRow") or {}).get("key") == "launch.gamescope_adaptive_sync",
        "the hit's row, on its section",
    )


@reprise
def test_the_screenshots_page_puts_the_running_sessions_shots_first(look, api, fake):
    page = look.open("pages/ScreenshotsPage.qml", {"game": api.allGames.byId("the-technomancer")})
    earlier = until(lambda: read(page, "rows"))
    assert page.property("since") == "" and page.property("mine") == 0, "no session: one run, no headings"
    grid = next(c for c in page.findChildren(QObject) if c.property("cellHeight") is not None)
    card = until(lambda: call(grid, "currentCard"))
    picture = card.property("height") - card.property("captionHeight")
    assert abs(picture - card.property("width") * 9 / 16) < 1, "the cell makes room for the date line: the picture stays 16:9, whole"
    fake.launch("the-technomancer", "")
    until(lambda: api.universe.currentSession)
    api.home.screenshot()
    until(lambda: page.property("mine") == 1, "the playing game's page splits at the session's start")
    assert page.property("since") != ""
    rows = read(page, "rows")
    assert len(rows) == len(earlier) + 1 and rows[0]["name"] not in {r["name"] for r in earlier}, "the new shot leads"
    api.universe.stop(api.universe.currentSession["session_id"])
    until(lambda: page.property("since") == "", "the session over, one run again")


@reprise
def test_the_right_stick_pages_the_screenshots_by_whole_lines(look, api):
    warnings = record(look.engine.warnings)
    page = look.open("pages/ScreenshotsPage.qml", {"game": api.allGames.byId("the-technomancer")})
    rows = until(lambda: read(page, "rows"))
    grid = next(c for c in page.findChildren(QObject) if c.property("cellHeight") is not None)
    columns = grid.property("columns")
    assert len(rows) > columns, "the fixture's shots run past one line"
    look.press(Qt.Key.Key_BracketRight)
    until(lambda: page.property("index") >= columns, "a screenful down")
    assert page.property("index") % columns == 0, "in the same column"
    look.press(Qt.Key.Key_BracketLeft)
    until(lambda: page.property("index") == 0, "and back up")
    assert warnings == []


def held(window, key):
    QCoreApplication.sendEvent(window, QKeyEvent(QEvent.Type.KeyPress, key, Qt.KeyboardModifier.NoModifier, "", True))


@reprise
@pytest.mark.parametrize("source", ["pages/RecordingsPage.qml", "pages/JournalPage.qml"])
def test_a_held_arrow_keeps_stepping_down_a_game_s_list(look, api, source):
    page = look.open(source, {"game": api.allGames.byId("the-technomancer"), "session": ""})
    until(lambda: len(read(page, "rows")) > 1)
    held(look.window, Qt.Key.Key_Down)
    until(lambda: page.property("index") == 1, "the repeat of a held ▼ steps as its press did")


@reprise
def test_the_journal_s_screenshots_sit_above_its_text(look, api):
    page = look.open("pages/JournalPage.qml", {"game": api.allGames.byId("the-technomancer"), "session": ""})
    rows = until(lambda: read(page, "rows"))
    page.setProperty("index", next(i for i, r in enumerate(rows) if r["state"] == "written" and len(r["images"]) > 1 and r.get("hasRecording")))
    look.press(Qt.Key.Key_Return)
    until(lambda: page.property("mode") == 1, "A reads the entry, from its top")
    held(look.window, Qt.Key.Key_Up)
    assert page.property("mode") == 1, "a held ▲ stops at the top of the text"
    look.press(Qt.Key.Key_Up)
    until(lambda: page.property("mode") == 2, "▲ from the top of the text: the screenshots")
    assert page.property("shotIndex") == 0
    look.press(Qt.Key.Key_Right)
    assert page.property("shotIndex") == 1
    look.press(Qt.Key.Key_Up)
    assert page.property("mode") == 2, "nothing above the screenshots"
    look.press(Qt.Key.Key_Down)
    until(lambda: page.property("mode") == 1, "▼ back to the text")
    look.press(Qt.Key.Key_Return)
    until(lambda: page.property("mode") == 3, "the recording card stays below the text")
    look.press(Qt.Key.Key_Up)
    until(lambda: page.property("mode") == 1)


@reprise
def test_a_held_arrow_keeps_stepping_down_the_game_menu(look):
    menu = look.find("gameMenu")
    look.home()
    look.press(Qt.Key.Key_F1)
    until(lambda: menu.property("open") is True)
    at = menu.property("index")
    held(look.window, Qt.Key.Key_Down)
    until(lambda: menu.property("index") == at + 1, "the repeat of a held ▼ steps as its press did")


@switch2
def test_a_switch2_move_leaves_the_old_ring_fading_while_the_new_one_is_whole(look):
    home = look.home()
    row = home.findChild(QQuickItem, "homeRow")
    settle(look.window)
    rings = descendants(row, "focusOutline")
    old = next(r for r in rings if r.property("shown"))
    look.send(Qt.Key.Key_Right)
    new = next(r for r in rings if r.property("shown"))
    assert new is not old and home.property("index") == 1
    assert new.property("opacity") == 1 and not new.property("fading"), "the new ring is there at once"
    assert old.property("visible") and old.property("fading"), "the old ring fades rather than pops off"
    until(lambda: not old.property("visible"), "the old ring is gone once faded")


@switch2
def test_the_switch2_add_tile_sits_in_the_grid_cell_after_the_last_game(look):
    page = look.open("pages/AllSoftwarePage.qml")
    grid = page.findChild(QQuickItem, "grid")
    add = descendant(grid, "addCell")
    settle(look.window)
    count, columns = grid.property("count"), grid.property("columns")
    cell = grid.mapToScene(grid.boundingRect().topLeft())
    at = add.mapToScene(add.boundingRect().topLeft())
    assert at.x() == pytest.approx(cell.x() + count % columns * grid.property("pitch"), abs=1)
    assert at.y() == pytest.approx(cell.y() + count // columns * grid.property("cellHeight"), abs=1)


@switch2
def test_the_switch2_software_tabs_swap_without_the_focus_leaving_the_page(look):
    page = look.open("pages/AllSoftwarePage.qml")
    settle(look.window)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_E)
    until(lambda: page.property("tab") == 1, "RB opens the groups")
    settle(look.window)
    look.press(Qt.Key.Key_Q)
    until(lambda: page.property("tab") == 0, "LB returns to the software")
    settle(look.window)
    assert trace.stop().foreign("allSoftwarePage") == [], "the focus stays on the page through both swaps"


@switch2
def test_the_switch2_software_tabs_show_the_shoulder_buttons_that_switch_them(look):
    page = look.open("pages/AllSoftwarePage.qml")
    settle(look.window)
    bumpers = descendants(page, "tabBumper")
    assert [b.property("glyph") for b in bumpers] == ["LB", "RB"]
    assert all(b.property("fill").alpha() > 0 and b.property("ink").alpha() > 0 for b in bumpers), "the keys read under a keyboard and a pad alike"


@pytest.mark.parametrize("look", ["ps5"], indirect=True)
@pytest.mark.parametrize("source", ["LibraryPage", "StatsPage", "MediaGalleryPage"])
def test_the_ps5_pages_that_switch_by_the_shoulder_buttons_say_so(look, source):
    page = look.open(f"pages/{source}.qml")
    settle(look.window)
    hint = descendant(page, "tabHint")
    assert hint is not None and hint.isVisible(), "L1 and R1 are named where they switch"


@switch2
def test_the_switch2_player_hides_its_own_hints_while_a_dialog_shows_the_dialogs(look):
    page = look.open("pages/PlayerPage.qml", args_for(look, "PlayerPage"))
    hints = descendant(page, "playerHints")
    until(lambda: hints.property("visible"), "the player shows its hints")
    invoke(look.root, "dialogAsk", {"message": "Remove this recording?", "buttons": ["Cancel", "Remove"]}, None)
    until(lambda: not hints.property("visible"), "the dialog's hints take the bar")


@switch2
def test_a_switch2_heading_wraps_a_long_note_beside_its_title(look):
    page = look.open("pages/PlayRecordsPage.qml", args_for(look, "PlayRecordsPage"))
    rows = descendant(page, "playRecords")
    until(page.isVisible, "the page is shown")
    note = "Install these from your distribution: upstream ships no build Universe can fetch"
    rows.setProperty("width", 560)
    rows.setProperty("model", [{"heading": True, "label": "No download", "display": note}, {"label": "MAME", "type": "info"}])
    settle(look.window)
    until(lambda: rows.property("width") == 560, "the list is narrowed")
    assert [f for f in layout.check(look.window) if f.kind in ("text-over-text", "text-overflow")] == []


@switch2
def test_each_switch2_news_card_offers_what_its_state_allows(look, fake):
    game = "the-technomancer"
    failed = next(e for e in fake.core._data["journal"][game] if e["session"] == "20260907-224100")
    failed.update(state="failed", title="", paragraphs=["codex timed out after 30 min"])
    lines = {s["session"]: s for s in fake.core._data["sessions"][game]}
    lines[failed["session"]]["recording"] = None
    lines["20260901-200000"]["recording"] = "/mnt/recordings/games/the-technomancer/20260901-200000.mkv"
    page = look.open("pages/NewsPage.qml")
    grid = page.findChild(QObject, "newsGrid")
    picker = look.find("picker")

    def row(state):
        return next(r for r in read(page, "articles") if r["state"] == state)

    def pick(session):
        grid.setProperty("index", [r["session"] for r in read(page, "articles")].index(session))
        until(lambda: read(page, "current")["session"] == session)

    def options():
        look.press(Qt.Key.Key_F1)
        until(lambda: picker.property("open") is True, "Start opens the card's options")
        return [a["act"] for a in read(page, "actions")]

    def pending(session):
        return until(
            lambda: (r := next(r for r in read(page, "articles") if r["session"] == session))["state"] == "pending" and r, f"{session} goes to the journal"
        )

    until(lambda: {r["state"] for r in read(page, "articles")} == {"written", "failed", "none", "deferred"})
    titles = [t.property("text") for t in descendants(page, "newsTitle")]
    assert titles and all(titles), "every card built has a title"

    pick(row("written")["session"])
    acts = options()
    assert {"read", "rewrite", "remove"} <= set(acts) and "write" not in acts
    look.press(Qt.Key.Key_Escape)
    until(lambda: picker.property("open") is False)

    session = row("none")["session"]
    pick(session)
    acts = options()
    assert "write" in acts and not {"read", "remove"} & set(acts), f"none: {acts}"
    look.press(Qt.Key.Key_Down, acts.index("write") - picker.property("index"))
    look.press(Qt.Key.Key_Return)
    pending(session)

    def why(state):
        entry = row(state)
        pick(entry["session"])
        acts = options()
        assert {"read", "write", "remove"} <= set(acts), f"{state}: {acts}"
        look.press(Qt.Key.Key_Down, acts.index("read") - picker.property("index"))
        look.press(Qt.Key.Key_Return)
        article = until(lambda: (top := look.root.property("topPage")) != page and top, f"Read opens the {state} entry")
        said = until(lambda: (s := descendant(article, "articleState")) and s.isVisible() and s.property("text"), "the article says why it has no text")
        assert entry["reason"] in said and entry["retryText"] in said
        settle(look.window)
        assert row(state)["session"] == entry["session"], "reading the reason starts no write"
        return entry["session"]

    session = why("failed")
    look.press(Qt.Key.Key_Return)
    pending(session)
    look.press(Qt.Key.Key_Escape)
    until(lambda: look.root.property("topPage") == page)

    session = why("deferred")
    assert row("deferred")["retryText"], "a deferred entry names its next try"
    look.press(Qt.Key.Key_Escape)
    until(lambda: look.root.property("topPage") == page)
    pick(session)
    look.press(Qt.Key.Key_Return)
    pending(session)
    assert look.root.property("topPage") == page, "A on an unwritten entry asks for it, with no blank article"
    settle(look.window)
    assert all(t.property("text") for t in descendants(page, "newsTitle")), "an entry being written has a title too"


@switch2
def test_a_switch2_article_opened_from_the_album_while_news_holds_another_game_shows_its_entry(look, api, fake):
    game, session = "the-technomancer", "20260907-224100"
    other = dict(fake.core._data["journal"][game][0], session="20260101-100000")
    fake.core._data["journal"]["dishonored"] = [other]
    news = api.screens.news
    news.load("dishonored")
    until(lambda: news.count > 0 and {r["gameId"] for r in news.rows} == {"dishonored"})
    album = look.open("pages/AlbumPage.qml", {"gameId": game})
    grid, picker = album.findChild(QObject, "albumGrid"), look.menu()
    until(lambda: ("recording", session) in [(r["kind"], r["session"]) for r in read(album, "shown")])
    grid.setProperty("index", [(r["kind"], r["session"]) for r in read(album, "shown")].index(("recording", session)))
    until(lambda: (r := read(album, "current") or {}).get("session") == session and r["hasJournal"])
    settle(look.window)
    look.press(Qt.Key.Key_F1)
    until(lambda: picker.property("open") is True)
    look.press(Qt.Key.Key_Down, 1 - picker.property("index"))
    look.press(Qt.Key.Key_Return)
    article = until(lambda: (top := look.root.property("topPage")) != album and top, "the album opens the entry")
    until(lambda: (read(article, "row") or {}).get("session") == session, "its entry, not a blank page")


@switch2
def test_a_retry_from_an_article_opened_after_news_closed_shows_the_entry_being_written(look, fake):
    game, session = "the-technomancer", "20260907-224100"
    entry = next(e for e in fake.core._data["journal"][game] if e["session"] == session)
    entry.update(state="failed", title="", paragraphs=["codex timed out after 30 min"])
    news = look.open("pages/NewsPage.qml")
    until(lambda: any(r["session"] == session for r in read(news, "articles")))
    look.press(Qt.Key.Key_Escape)
    until(lambda: look.root.property("topPage") != news, "B leaves News")
    album = look.open("pages/AlbumPage.qml", {"gameId": game})
    grid, picker = album.findChild(QObject, "albumGrid"), look.menu()
    until(lambda: ("recording", session) in [(r["kind"], r["session"]) for r in read(album, "shown")])
    grid.setProperty("index", [(r["kind"], r["session"]) for r in read(album, "shown")].index(("recording", session)))
    until(lambda: (r := read(album, "current") or {}).get("session") == session and r["hasJournal"])
    settle(look.window)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_F1)
    until(lambda: picker.property("open") is True)
    # Play, then the journal entry.
    look.press(Qt.Key.Key_Down, 1 - picker.property("index"))
    look.press(Qt.Key.Key_Return)
    article = until(lambda: (top := look.root.property("topPage")) != album and top, "the album opens the entry")
    until(lambda: (read(article, "row") or {}).get("state") == "failed")
    settle(look.window)
    assert trace.stop().foreign("albumPage", "picker", "articlePage") == [], "the focus goes from the album through its menu to the entry"
    assert "A" in [h["glyph"] for h in read(article, "hints")]
    look.press(Qt.Key.Key_Return)
    until(lambda: read(article, "row")["state"] == "pending", "the article follows the retry it asked for")
    assert "A" not in [h["glyph"] for h in read(article, "hints")], "a second A would ask again while the first runs"


@stacked
def test_removing_an_unwritten_session_s_recording_keeps_the_session_and_says_why_it_has_nothing_to_write(look, fake):
    game, session = "the-technomancer", "20260909-213045"
    fake.core._data["journal"][game] = [e for e in fake.core._data["journal"][game] if e["session"] != session]
    for shot in fake.core.screenshots(game):
        if shot["session"] == session:
            os.unlink(shot["path"])
    errors = []
    fake.error.connect(lambda kind, message: errors.append(kind))
    page = look.open("pages/NewsPage.qml")
    menu, dialog = look.menu(), look.dialog()
    shown = notices(look.engine)
    rows = "articles" if look.name == "switch2" else "entries"
    cursor = page.findChild(QObject, "newsGrid") if look.name == "switch2" else page

    def entry():
        return next((r for r in read(page, rows) if r["session"] == session), None)

    def acts():
        return [a["act"] for a in read(page, "actions")] if look.name == "switch2" else [i["act"] for i in read(menu, "items")]

    until(lambda: (r := entry()) and r["state"] == "none" and r["hasRecording"], "the session has a recording and no entry")
    cursor.setProperty("index", [r["session"] for r in read(page, rows)].index(session))
    until(lambda: read(page, "current")["session"] == session)
    settle(look.window)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_F1)
    until(lambda: menu.property("open") is True)
    removal = {"switch2": "remove-recording", "ps5": "remove"}[look.name]
    assert removal in acts() and not (look.name == "switch2" and "remove" in acts()), acts()
    look.press(Qt.Key.Key_Down, acts().index(removal) - menu.property("index"))
    look.press(Qt.Key.Key_Return)
    until(lambda: dialog.property("open") is True, "the recording's removal asks first")
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Return)
    until(lambda: dialog.property("open") is False and page.property("activeFocus") is True)
    until(lambda: (r := entry()) and not r["hasRecording"], "the recording goes")
    settle(look.window)
    assert trace.stop().foreign("newsPage", MENU[look.name], "dialog") == [], "the focus stays on the page, its menu or its question"
    assert errors == [], "nothing else is asked to go"
    assert entry()["state"] == "none", "the session stays"
    look.press(Qt.Key.Key_Return)
    until(lambda: errors == ["Invalid"], "with no recording and no screenshot, the journal has nothing to write from")
    until(lambda: (n := shown()) and n["error"], "and the player is told so")
    settle(look.window)
    assert entry()["state"] == "none", "no write was started"


@stacked
def test_trash_both_from_a_recording_keeps_both_and_the_cursor_when_the_trash_refuses(look, fake, monkeypatch):
    from universe_ui.fake_core import UniverseError

    def refused(ident, session_id):
        raise UniverseError("Io", "the trash refused the file")

    game, session = "the-technomancer", "20260907-224100"
    source, name, grid = {
        "switch2": ("pages/AlbumPage.qml", "albumPage", "albumGrid"),
        "ps5": ("pages/MediaGalleryPage.qml", "mediaGalleryPage", "galleryGrid"),
    }[look.name]
    page = look.open(source, {"gameId": game})
    grid = page.findChild(QObject, grid)
    menu, dialog = look.menu(), look.dialog()

    def recorded():
        return any(line["session"] == session and line.get("recording") for line in fake.sessions(game))

    def journaled():
        return any(e["session"] == session for e in fake.journal(game))

    def at():
        return [(r["kind"], r["session"]) for r in read(page, "shown")].index(("recording", session))

    def trash_both():
        trace = FocusTrace(look.window)
        look.press(Qt.Key.Key_F1)
        until(lambda: menu.property("open") is True, "Start opens the recording's options")
        # Switch 2's picker holds labels alone; Remove closes its list.
        at = [i["act"] for i in read(menu, "items")].index("remove") if look.name == "ps5" else len(read(menu, "choices")) - 1
        look.press(Qt.Key.Key_Down, at - menu.property("index"))
        look.press(Qt.Key.Key_Return)
        until(lambda: dialog.property("open") is True, "Remove asks first")
        look.press(Qt.Key.Key_Right, 2)
        look.press(Qt.Key.Key_Return)
        until(lambda: dialog.property("open") is False and page.property("activeFocus") is True)
        settle(look.window)
        return trace.stop()

    until(lambda: ("recording", session) in [(r["kind"], r["session"]) for r in read(page, "shown")])
    grid.setProperty("index", at())
    until(lambda: (read(page, "current") or {}).get("session") == session)
    assert journaled() and recorded()
    monkeypatch.setattr(fake.core, "remove_recording", refused)
    trace = trash_both()
    assert trace.foreign(name, MENU[look.name], "dialog") == [], "the focus stays on the page, its menu or its question"
    assert journaled() and recorded(), "the recording stayed: so does its entry"
    current = read(page, "current")
    assert (current["kind"], current["session"]) == ("recording", session) and grid.property("index") == at(), "the cursor stays on the recording"
    monkeypatch.undo()
    trash_both()
    until(lambda: not journaled() and not recorded(), "both go once the trash takes the file")


@switch2
def test_the_switch2_album_holds_the_shots_too(look):
    top = look.open("pages/AlbumPage.qml")
    shown = until(lambda: read(top, "shown"))
    assert {r["kind"] for r in shown} == {"shot", "recording"} and [r["when"] for r in shown] == sorted((r["when"] for r in shown), reverse=True)
    if shutil.which("ffmpeg"):
        until(
            lambda: any(look.api.screens.media.image(r["session"]) for r in read(top, "shown") if r["kind"] == "recording"),
            "a recording shows a frame of its own",
            15000,
        )
    top.setProperty("kindFilter", "shot")
    until(lambda: (shown := read(top, "shown")) and all(r["kind"] == "shot" for r in shown))
    top.play()
    until(lambda: top.property("viewing") is True)


@switch2
def test_the_switch2_bar_s_journal_opens_the_journal(look):
    look.home()
    settle(look.window)
    bar = look.find("bottomBar")
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Down)
    until(lambda: bar.property("activeFocus") is True, "▼ from the row reaches the bar")
    look.press(Qt.Key.Key_Right, [i["id"] for i in read(bar, "items")].index("news") - bar.property("index"))
    look.press(Qt.Key.Key_Return)
    page = look.page("newsPage")
    settle(look.window)
    assert trace.stop().foreign("homePage", "bottomBar", "newsPage") == [], "the focus goes from the bar to the journal"
    assert page.findChild(QObject, "newsGrid").property("activeFocus") is True


@switch2
@pytest.mark.parametrize(("source", "grid"), [("pages/NewsPage.qml", "newsGrid"), ("pages/AlbumPage.qml", "albumGrid")], ids=["journal", "album"])
def test_a_switch2_card_grid_and_its_rings_stop_above_the_hint_bar_s_line(look, source, grid):
    from PySide6.QtCore import QPointF

    page = look.open(source)
    grid = page.findChild(QQuickItem, grid)
    bar = look.find("hintBar")
    settle(look.window)
    assert bar.property("hairline") is True
    reach = grid.mapToScene(QPointF(0, grid.height())).y() + grid.property("room")
    assert reach <= bar.mapToScene(QPointF(0, 0)).y(), "a card's ring, at the grid's last row, stays above the line"


def test_switch2_settings_side_list_draws_the_feet_of_its_second_lines_to_the_font_s_depth(api):
    from looks import Look
    from PySide6.QtCore import QPointF
    from PySide6.QtGui import QColor, QFontMetricsF

    look = Look(api, "switch2", 1280, 800)
    api.theme.textSize = "larger"
    page = look.settings("sources")
    status = until(lambda: next((d for d in descendants(page, "sectionDetail") if d.isVisible() and d.property("text")), None), "Updates says what is pending")
    pump(900)
    shot = look.window.grabWindow()
    top, left = status.mapToScene(QPointF(0, 0)).y(), status.mapToScene(QPointF(0, 0)).x()
    width, height, font = status.width(), status.height(), status.property("font")
    look.close()
    ground = QColor(shot.pixel(int(left) - 8, int(top) + 2))

    def inked(x, y):
        c = QColor(shot.pixel(x, y))
        return abs(c.red() - ground.red()) + abs(c.green() - ground.green()) + abs(c.blue() - ground.blue()) > 120

    rows = [y for y in range(int(top) - 4, int(top) + int(height) + 14) if any(inked(x, y) for x in range(int(left), int(left) + int(width)))]
    digit = [y for y in rows if any(inked(x, y) for x in range(int(left), int(left) + 14))]
    foot = QFontMetricsF(font).tightBoundingRect("p").bottom()
    assert rows[-1] - digit[-1] >= foot - 1.5, "the feet of p and g go down as far as the font draws them, not cut flat at the line"


def test_switch2_game_page_fades_a_long_description_out_at_the_bottom_of_its_pane_at_larger_text(api):
    from looks import Look
    from PySide6.QtCore import QPointF
    from PySide6.QtGui import QColor

    look = Look(api, "switch2", 1280, 800)
    api.theme.textSize = "larger"
    page = look.open("pages/SoftwareInfoPage.qml", {"gameId": "the-technomancer"})
    fade = until(lambda: next((d for d in descendants(page, "textFade") if d.isVisible()), None), "a description longer than its pane fades out")
    pump(600)
    shot = look.window.grabWindow()
    pane = fade.parentItem()
    left, bottom, width = int(pane.mapToScene(QPointF(0, 0)).x()), int(pane.mapToScene(QPointF(0, pane.height())).y()), int(pane.width())
    look.close()
    ground = QColor(shot.pixel(left - 8, bottom - 2))
    last = [QColor(shot.pixel(x, y)) for y in range(bottom - 3, bottom) for x in range(left, left + width)]
    assert max(abs(c.red() - ground.red()) + abs(c.green() - ground.green()) + abs(c.blue() - ground.blue()) for c in last) < 40, (
        "the last line is faded out, never cut through"
    )


@switch2
def test_switch2_settings_hang_a_row_s_caption_under_its_rule_and_a_section_s_status_on_one_line(look):
    from PySide6.QtCore import QPointF

    page = look.settings("sources")
    settle(look.window)
    details = until(lambda: [d for d in descendants(page, "rowDetail") if d.isVisible()], "the stores describe themselves")
    title = descendants(page, "sectionLabel")[0].property("font").pixelSize()
    for detail in details:
        rule = next(c for c in detail.parentItem().childItems() if c.objectName() == "rowRule")
        assert rule.mapToScene(QPointF(0, rule.height())).y() <= detail.mapToScene(QPointF(0, 0)).y(), "the rule runs between a row's title and its caption"
        assert detail.property("font").pixelSize() < title, "a caption, smaller than a title"
    statuses = [d for d in descendants(page, "sectionDetail") if d.isVisible()]
    assert statuses, "Updates says what is pending"
    for status in statuses:
        label = next(c for c in status.parentItem().childItems() if c.objectName() == "sectionLabel")
        assert status.property("lineCount") == 1
        assert status.mapToScene(QPointF(0, 0)).y() > label.mapToScene(QPointF(0, label.height())).y(), "a status is spaced under its section's name"

    game = look.open("pages/GameSettingsPage.qml", look.game("the-technomancer"))
    until(lambda: game.property("activeFocus") is True)
    look.press(Qt.Key.Key_Return, 2)
    until(lambda: read(game, "sections")[0]["changed"] is True, "Gamescope set on the game: Display shows its dot")
    settle(look.window)
    display = until(
        lambda: next((d for d in descendants(game, "sectionDetail") if d.isVisible() and " @ " in d.property("text")), None), "Display names the screen's mode"
    )
    assert display.property("truncated") is False, "the mode wraps to a second line, never cut or shrunk"


@switch2
def test_the_switch2_album_samples_a_recording_s_frames_on_a_not_as_the_cursor_moves(look, monkeypatch):
    from universe_ui.screens import media

    asked = []
    monkeypatch.setattr(media.RecordingsList, "_extract", lambda self, job, frames, vaapi: asked.append(job))
    page = look.open("pages/AlbumPage.qml")
    grid = page.findChild(QObject, "albumGrid")
    until(lambda: not look.api.screens.media.property("loading") and read(page, "shown"), "the album's rows have landed")
    settle(look.window)
    shown = read(page, "shown")
    assert any(r["kind"] == "recording" for r in shown)
    look.press(Qt.Key.Key_Right, len(shown) - 1)
    settle(look.window)
    assert grid.property("index") == len(shown) - 1
    assert [j for j in asked if j[1] != media.THUMB] == [], "the cursor crossed every recording and sampled none"
    at = next(i for i, r in enumerate(shown) if r["kind"] == "recording")
    session = shown[at]["session"]
    grid.setProperty("index", at)
    until(lambda: read(page, "current")["kind"] == "recording")
    until(lambda: session in look.api.screens.media._recordings._frames, "the recording's frames are known, which A picks from")
    frames = look.api.screens.media._recordings._frames[session]
    shutil.rmtree(frames.dir, ignore_errors=True)
    frames.extracted.clear()
    look.press(Qt.Key.Key_Return)
    until(lambda: {i for s, i in asked if s == session} - {media.THUMB}, "A plays the recording and samples its frames")


def _record_a_thousand_sessions(fake, tmp_path, game="the-technomancer", cold=0):
    import hashlib
    from datetime import datetime, timedelta

    from universe_ui.screens import media

    # One file for every recording, its thumbnail cached: no ffmpeg runs, and every card has a picture to ask for.
    # The newest `cold` have a file each and no thumbnail yet, as a cache missing the latest recordings has.
    clip = tmp_path / "clip.mkv"
    clip.write_bytes(b"")
    frames = os.path.join(media._cache_dir(), hashlib.sha1(str(clip).encode()).hexdigest())
    os.makedirs(frames, exist_ok=True)
    shutil.copy(fake.game(game)["media"]["banner"], os.path.join(frames, f"{media.THUMB:02d}.jpg"))
    start = datetime(2025, 1, 1, 20, 0, tzinfo=datetime.now().astimezone().tzinfo)
    for n in range(1000):
        began = start + timedelta(hours=n)
        recording = clip
        if n >= 1000 - cold:
            recording = tmp_path / f"cold-{n}.mkv"
            recording.write_bytes(b"")
        fake.core._data["sessions"][game].append(
            {
                "session": f"{began:%Y%m%d-%H%M%S}",
                "game": game,
                "started_at": began.isoformat(),
                "ended_at": (began + timedelta(minutes=30)).isoformat(),
                "duration_s": 1800,
                "recording": str(recording),
            }
        )


# A card grid's view, once its scroll has stopped: longer than a scroll's ease, as two frames can swap within one tick of it.
def _at_rest(grid, message):
    view = next(v for v in grid.findChildren(QQuickItem) if v.inherits("QQuickGridView"))

    def still():
        y = view.property("contentY")
        pump(250)
        return view.property("contentY") == y

    until(still, message)
    return view


# An ffmpeg that writes the game's banner as the frame asked for, once `gate` exists when one is named.
def _ffmpeg_shim(fake, tmp_path, monkeypatch, game="the-technomancer", gate=None):
    shims = tmp_path / "bin"
    shims.mkdir()
    ffmpeg = shims / "ffmpeg"
    wait = f'while [ ! -e "{gate}" ]; do sleep 0.02; done\n' if gate else ""
    ffmpeg.write_text(f'#!/bin/sh\nfor out; do :; done\n{wait}exec cp "{fake.game(game)["media"]["banner"]}" "$out"\n')
    ffmpeg.chmod(0o755)
    monkeypatch.setenv("PATH", f"{shims}:{os.environ['PATH']}")


@switch2
@pytest.mark.parametrize(("source", "picture"), [("pages/NewsPage.qml", "newsPicture"), ("pages/AlbumPage.qml", "albumPicture")], ids=["journal", "album"])
def test_a_thousand_card_switch2_page_opens_within_its_budget(look, fake, tmp_path, source, picture, speed_limit):
    import time

    _record_a_thousand_sessions(fake, tmp_path)
    begun = time.perf_counter()
    page = look.open(source)
    grid = page.findChild(QObject, "newsGrid" if "News" in source else "albumGrid")
    columns = grid.property("columns")
    asked = until(
        lambda: len(p := [i for i in descendants(page, picture) if i.property("source").toString()]) >= columns and p, "the first cards ask for their pictures"
    )
    took = time.perf_counter() - begun
    assert took < speed_limit(0.5, 3), f"{source} took {took:.2f} s to show its first pictures"
    in_sight = (int(grid.property("height") // grid.property("pitchY")) + 2) * columns
    assert len(asked) <= len(descendants(page, picture)) <= in_sight, "only the cards in sight are built"


@pytest.mark.parametrize("look", ["ps5"], indirect=True)
def test_a_thousand_card_ps5_gallery_opens_and_moves_on_a_cold_cache_within_its_budget(look, fake, tmp_path, monkeypatch, speed_limit):
    import time

    _record_a_thousand_sessions(fake, tmp_path, cold=50)
    _ffmpeg_shim(fake, tmp_path, monkeypatch)
    look.home()
    trace = FocusTrace(look.window)
    begun = time.perf_counter()
    page = look.open("pages/MediaGalleryPage.qml")
    grid = page.findChild(QObject, "galleryGrid")
    columns = grid.property("columns")
    until(lambda: grid.property("count") > 1000, "the recordings are listed")
    until(lambda: len([i for i in descendants(page, "galleryPicture") if i.property("progress") == 1]) >= columns, "the first cards show their pictures")
    opened = time.perf_counter() - begun
    rows = 12
    look.press(Qt.Key.Key_Down, rows)
    look.press(Qt.Key.Key_Right)
    assert grid.property("index") == rows * columns + 1
    settle(look.window)
    took = time.perf_counter() - begun
    assert took < speed_limit(0.8, 4), f"the gallery took {opened:.2f} s to show its first pictures and {took:.2f} s to move {rows} rows down"

    def ringed():
        cards = []
        for picture in descendants(page, "galleryPicture"):
            card = picture
            while card.property("row") is None:
                card = card.parentItem()
            if card.property("focused"):
                cards.append(read(card, "row")["key"])
        return cards

    until(lambda: ringed() == [read(page, "current")["key"]], "the card under the cursor is built and ringed once the scroll rests")
    # The rows the view touches, the one it builds past each edge, and the card it keeps as its current one.
    in_sight = (int(grid.property("height") // grid.property("pitchY")) + 3) * columns + 1
    assert len(descendants(page, "galleryPicture")) <= in_sight, "only the cards in sight are built"
    look.press(Qt.Key.Key_E, 2)
    assert page.property("tab") == 2 and grid.property("index") == 0
    look.press(Qt.Key.Key_Down, 20)
    until(lambda: ringed() == [read(page, "current")["key"]], "a tab's deep card is built and ringed")
    look.press(Qt.Key.Key_Left)
    assert page.property("zone") == "rail"
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_BracketLeft, 30)
    look.press(Qt.Key.Key_Up)
    assert page.property("zone") == "tabs"
    look.press(Qt.Key.Key_Down)
    until(lambda: ringed() == [read(page, "current")["key"]] and grid.property("index") == 0, "back on the first card")
    settle(look.window)
    frames = [focus for focus, _ in trace.stop().frames]
    shown = next(i for i, focus in enumerate(frames) if "mediaGalleryPage" in focus)
    assert all("homePage" in focus for focus in frames[:shown]), "the focus leaves home for the gallery alone"
    assert [focus for focus in frames[shown:] if "mediaGalleryPage" not in focus] == [], "and stays in it through every move"


@pytest.mark.parametrize(
    ("look", "source", "grid"),
    [("ps5", "pages/MediaGalleryPage.qml", "galleryGrid"), ("switch2", "pages/AlbumPage.qml", "albumGrid"), ("switch2", "pages/NewsPage.qml", "newsGrid")],
    indirect=["look"],
    ids=["ps5-gallery", "switch2-album", "switch2-journal"],
)
def test_a_reload_leaves_a_card_grid_s_cursor_and_view_where_they_were(look, fake, tmp_path, source, grid):
    _record_a_thousand_sessions(fake, tmp_path)
    page = look.open(source)
    grid = page.findChild(QObject, grid)
    store, sessions = page.property("store"), fake.core._data["sessions"]["the-technomancer"]
    # The journal reads every game's sessions; the media timeline has no other read.
    reload = store.loadAll if source.endswith("NewsPage.qml") else store.load
    until(lambda: grid.property("count") > 1000, "the sessions are listed")
    look.press(Qt.Key.Key_Down, 20)
    view = _at_rest(grid, "the grid rests on a deep card")
    at, count, rest, landed = grid.property("index"), grid.property("count"), view.property("contentY"), record(store.rowsChanged)
    drawn = []
    look.window.frameSwapped.connect(lambda: drawn.append(view.property("contentY")))
    sessions[0]["duration_s"] = 60
    reload()
    until(lambda: len(landed) == 1 and not store.loading, "the rows land again, as many, one changed")
    sessions.pop()
    reload()
    until(lambda: len(landed) == 2 and grid.property("count") == count - 1, "the rows land again, the newest gone")
    _at_rest(grid, "the grid rests")
    look.window.frameSwapped.disconnect()
    assert drawn and set(drawn) == {rest} and grid.property("index") == at, "the cursor and the view stay where they were"


@stacked
def test_a_thumbnail_landing_on_a_thousand_card_album_repaints_its_card_within_its_budget(look, fake, tmp_path, monkeypatch, speed_limit):
    import hashlib
    import time
    from datetime import datetime

    import shiboken6

    from universe_ui.screens import media

    game = "the-technomancer"
    _record_a_thousand_sessions(fake, tmp_path, game)
    cold = tmp_path / "cold.mkv"
    cold.write_bytes(b"")
    began = datetime(2025, 3, 1, 20, 0, tzinfo=datetime.now().astimezone().tzinfo)
    session = f"{began:%Y%m%d-%H%M%S}"
    fake.core._data["sessions"][game].append(
        {"session": session, "game": game, "started_at": began.isoformat(), "ended_at": began.isoformat(), "duration_s": 1800, "recording": str(cold)}
    )
    # The shim holds its frame until the gate opens, so it lands on a page already showing its cards.
    gate = tmp_path / "gate"
    _ffmpeg_shim(fake, tmp_path, monkeypatch, game, gate)
    took = []
    extracted = media.RecordingsList._extracted

    def timed(self, *args):
        begun = time.perf_counter()
        extracted(self, *args)
        took.append(time.perf_counter() - begun)

    monkeypatch.setattr(media.RecordingsList, "_extracted", timed)

    source, grid, picture = {
        "switch2": ("pages/AlbumPage.qml", "albumGrid", "albumPicture"),
        "ps5": ("pages/MediaGalleryPage.qml", "galleryGrid", "galleryPicture"),
    }[look.name]
    page = look.open(source)
    grid = page.findChild(QObject, grid)
    at = until(lambda: next((i for i, r in enumerate(read(page, "shown")) if r.get("session") == session), None), "the cold recording is listed")
    grid.setProperty("index", at)
    until(lambda: read(page, "current")["session"] == session)
    _at_rest(grid, "the grid comes to rest on the cold card")
    cards = {shiboken6.getCppPointer(c)[0] for c in descendants(page, picture)}
    resent = record(look.api.screens.media.rowsChanged)
    frame = QUrl.fromLocalFile(os.path.join(media._cache_dir(), hashlib.sha1(str(cold).encode()).hexdigest(), f"{media.THUMB:02d}.jpg")).toString()
    assert frame not in {c.property("source").toString() for c in descendants(page, picture)}
    gate.touch()
    until(lambda: frame in {c.property("source").toString() for c in descendants(page, picture)}, "the cold card shows its frame")
    assert resent == [], "the rows were not sent again"
    assert {shiboken6.getCppPointer(c)[0] for c in descendants(page, picture)} == cards, "no card was rebuilt"
    assert grid.property("index") == at
    assert took[0] < speed_limit(0.008, 0.025), f"a thumbnail landing took {took[0] * 1000:.0f} ms on the GUI thread"


def test_a_session_running_at_startup_is_home_with_the_game_pinned(api, fake):
    fake.launch("mirrors-edge", "")
    until(lambda: fake.currentSession)
    look = Look(api, "reprise")
    overlay = look.find("launchOverlay")
    assert overlay.property("running") is False
    root = look.root
    assert root.property("playingId") == "mirrors-edge"
    until(lambda: game_id(look.home()) == "mirrors-edge")
    fake.core.end_session()
    until(lambda: root.property("playingId") == "")
    assert fake.currentSession is None
    look.close()


def test_the_cursor_lands_on_the_game_just_played_once_its_session_ends(look, fake):
    home = look.home()
    until(lambda: game_id(home) == "the-technomancer")
    look.launch("dead-cells")
    until(lambda: fake.currentSession and look.root.property("launching") is False)
    assert game_id(home) == "the-technomancer", "the cursor stays put under the game"
    fake.stop("")
    until(lambda: fake.currentSession is None and game_id(home) == "dead-cells", "back from the game, on the game")


@reprise
def test_a_launch_holds_the_poster_until_the_window_is_shown(look, fake, monkeypatch):
    import threading

    root, window = look.root, look.window
    overlay = look.find("launchOverlay")
    mapped, shown = threading.Event(), record(fake.sessionShown)
    wait_session_window = fake.core.wait_session_window
    monkeypatch.setattr(fake.core, "wait_session_window", lambda *args: (mapped.wait(5), wait_session_window(*args))[1])
    look.launch("control")
    assert overlay.property("running") is True and root.property("launching") is True
    assert look.find("launchFrame").property("heroSource").toLocalFile().endswith("/media/wallpaper.png"), "the 16:9 wallpaper over the 3:1 hero"
    until(lambda: fake.currentSession)
    until(lambda: overlay.property("waiting") is True)
    assert fake.currentSession["id"] == "control"
    assert fake.core.last_splash.endswith("splash-control.bgrx")
    with open(fake.core.last_splash, "rb") as f:
        header = f.readline().decode().split()
        assert [int(v) for v in header] == [round(window.width() * window.devicePixelRatio()), round(window.height() * window.devicePixelRatio())]
        assert len(f.read()) == int(header[0]) * int(header[1]) * 4
    mapped.set()
    assert until(lambda: shown)[0][1] is True
    until(lambda: overlay.property("running") is False)
    assert root.property("launching") is False
    assert root.property("playingId") == "control"


def test_each_look_draws_its_volume_level_over_the_game_and_keeps_it_under_the_mute(api, fake, monkeypatch, look):
    from PySide6.QtCore import QRectF, QSize

    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    monkeypatch.setattr(fake.core, "nest_overlay", lambda window, input, opacity: None)
    overlay = host.create_overlay(look.engine, QSize(1280, 720))
    assert api.home.attachOverlay(overlay)
    settle(overlay)
    card = until(lambda: descendant(overlay.contentItem(), "osdCard"))
    band = card.parentItem().mapRectToScene(QRectF(card.x(), card.y(), card.width(), card.height())).toRect()
    assert overlay.contentItem().boundingRect().contains(band) and band.top() > overlay.height() / 2, "above the bottom edge, inside the frame"
    assert lit_fraction(overlay.grabWindow().copy(band), "#000000") < 0.05
    api.screens.controller._on_event({"event": "volume", "percent": 60, "muted": False, "output": "Speakers"})
    until(lambda: lit_fraction(overlay.grabWindow().copy(band), "#000000") > 0.8, "the level's card drawn where it rests")
    if where := os.environ.get("UNIVERSE_SHOT_DIR"):
        overlay.grabWindow().save(os.path.join(where, f"overlay-osd-{look.name}.png"))
    fill, glyph, percent = descendant(card, "osdFill"), descendant(card, "osdGlyph"), descendant(card, "osdPercent")

    def at_level():
        return abs(fill.property("width") - fill.parentItem().width() * 0.6) < 1

    def shade():
        return percent.property("color"), percent.property("opacity")

    until(at_level, "the bar fills to the level")
    assert glyph.property("kind") != "mute"
    full = shade()
    api.screens.controller._on_event({"event": "volume", "percent": 60, "muted": True, "output": "Speakers"})
    until(lambda: glyph.property("kind") == "mute" and fill.property("opacity") < 1, "the mute glyph, the level dimmed")
    until(lambda: shade() != full, "the number dimmed with the bar")
    assert at_level(), "the level stays under the mute"
    assert "60" in percent.property("text"), "the number is the level's, not a word for the mute"
    api.screens.controller._on_event({"event": "volume", "percent": 0, "muted": False, "output": "Speakers"})
    until(lambda: fill.property("width") < 1 and fill.property("opacity") == 1 and shade() == full, "nothing left, at full brightness")
    assert glyph.property("kind") == "mute", "an empty level shows the mute glyph without being a mute"
    assert api.home.osd
    overlay.close()


def test_signals_end_the_loop_while_it_idles(app):
    import signal
    import threading

    from PySide6.QtCore import QEventLoop, QTimer

    loop = QEventLoop()
    got = []
    notifier = host.quit_on_signals(app, on_signal=lambda: (got.append(True), loop.quit()))
    try:
        # From another thread, so the main thread is asleep in Qt when the signal lands.
        threading.Timer(0.3, os.kill, (os.getpid(), signal.SIGTERM)).start()
        QTimer.singleShot(4000, loop.quit)
        loop.exec()
        assert got
    finally:
        signal.set_wakeup_fd(-1)
        signal.signal(signal.SIGINT, signal.default_int_handler)
        signal.signal(signal.SIGTERM, signal.SIG_DFL)
        notifier.setEnabled(False)
        notifier.deleteLater()


def install_page(look):
    """The look's install page: Reprise's is a Settings section, the others' a page of its own."""
    if look.stacked:
        return look.open("pages/InstallPage.qml")
    return look.settings("install")


def install_titles(look, page):
    if look.name == "reprise":
        content = read(page, "content")
        return [r["label"] for r in content["rows"] if r.get("key") == "game"] if content else []
    if look.name == "switch2":
        return [c["game"]["title"] for c in read(page, "cells") or [] if not c.get("heading")]
    rows = look.api.screens.sources.rows
    return sorted({rows[int(i)]["title"] for c in read(page, "collections") or [] for i in c["items"]})


def test_a_second_store_switches_the_install_page_to_its_games(look, api, fake):
    fake.core._source("epic").update(enabled=True, logged_in=True)
    fake.core._data["source_library"]["epic"] = [{"id": "Min", "title": "Hades", "owned": True, "installed": False}]
    sources = api.screens.sources
    page = install_page(look)
    until(lambda: sources.rows and install_titles(look, page), "the first store's games")
    assert "Hades" not in install_titles(look, page)
    sources.pick("epic")
    until(lambda: [r["id"] for r in sources.rows] == ["Min"] and install_titles(look, page) == ["Hades"], "the second store's own")


def test_an_installed_game_the_library_lacks_offers_to_add_it_or_delete_it(look, api):
    asylum = "Batman: Arkham Asylum Game of the Year Edition"
    sources = api.screens.sources
    page = install_page(look)
    until(lambda: any(r["title"] == asylum for r in sources.rows))
    at = next(i for i, r in enumerate(sources.rows) if r["title"] == asylum)
    menu = page.findChild(QObject, "settingsMenu") if look.name == "reprise" else look.menu()
    if look.name == "reprise":
        until(lambda: any(r.get("key") == "game" and r["row"] == at for r in content_rows(page)))
        until(lambda: any("/media/banner.png" in a.property("source").toString() for a in descendants(page, "rowArt")), "a library game's row draws its banner")
        activate(page, content_rows(page), key="game", row=at)
        until(lambda: menu.property("open") is True and [i["action"] for i in read(menu, "items")] == ["adopt", "trash"], "add it, or delete its files")
    elif look.name == "ps5":
        invoke(page, "openCard", sources.rows[at])
        until(lambda: [i["act"] for i in read(page, "cardActions")] == ["adopt", "more"], "add it, or more")
        page.setProperty("cardIndex", 1)
        look.press(Qt.Key.Key_Return)
        until(lambda: menu.property("open") is True and [i["act"] for i in read(menu, "items")] == ["trash"], "more: delete its files")
    else:
        invoke(page, "activate", sources.rows[at], at)
        until(lambda: menu.property("open") is True and len(read(menu, "choices")) == 2, "add it, or delete its files")
    look.press(Qt.Key.Key_Escape)
    until(lambda: menu.property("open") is False)


def test_the_component_bar_hides_and_the_job_goes_on(look, api, fake):
    from PySide6.QtCore import QPointF

    from universe_ui import gamepad

    hide = {"reprise": Qt.Key.Key_F, "switch2": Qt.Key.Key_I, "ps5": Qt.Key.Key_I}[look.name]
    form = api.screens.components
    finished = record(fake.jobFinished)
    page = look.settings("components")
    until(lambda: page.property("sectionId") == "runners", "a landing on Components opens Runners")

    def install(ident):
        until(form.listing)
        assert form.act(ident, "install")
        until(lambda: page.property("componentsBar") is True)
        settle(look.window)

    def hidden():
        return form.job is None and page.property("componentsBar") is False

    install("wine")
    look.press(hide)
    until(hidden, "its button hides it")
    until(lambda: len(finished) == 1, "the job goes on")
    install("umu-run")
    closer = until(lambda: (c := page.findChild(QQuickItem, "hideJob")) and c.isVisible() and c)
    p = closer.mapToScene(QPointF(closer.width() / 2, closer.height() / 2))
    if look.stacked:
        gamepad.touch(look.window, [(p.x(), p.y())], 0)
    else:
        QTest.mouseClick(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, p.toPoint())
    until(hidden, "so does its ×")
    until(lambda: len(finished) == 2)
    if look.stacked:
        invoke(look.root, "componentAction", "xemu", "uninstall")
        dialog = look.dialog()
        until(lambda: dialog.property("open") is True, "the uninstall asks first")
        assert dialog.property("dangerIndex") == 1, "Uninstall is the red button"


def test_an_install_runs_one_at_a_time_and_x_cancels_it_keeping_its_files(look, api, fake, monkeypatch):
    from universe_ui import fake_core

    monkeypatch.setattr(fake_core, "STEP_S", 0.15)
    sources = api.screens.sources
    finished = record(fake.jobFinished)
    page = install_page(look)
    until(lambda: sources.rows)
    stardew = next(i for i, r in enumerate(sources.rows) if r["title"] == "Stardew Valley")
    witcher = next(i for i, r in enumerate(sources.rows) if r["title"] == "The Witcher 3: Wild Hunt")
    ident = sources.rows[stardew]["id"]
    sources.install(stardew)
    until(lambda: sources.job and sources.job["game"] == ident)
    said = record(sources.message)
    assert sources.install(witcher) == "" and len(said) == 1, "one job at a time: the second is refused, with a word why"
    assert sources.job["game"] == ident
    if look.stacked:
        until(lambda: "X" in [h["glyph"] for h in read(page, "hints")], "X cancels while a job runs")
        look.press(Qt.Key.Key_I)
    else:
        assert sources.cancel()
    until(lambda: finished and sources.job["cancelled"])
    until(lambda: next(r for r in sources.rows if r["id"] == ident)["partial"], "the files stay for a later resume")


def test_a_refused_install_shows_the_stores_words_whole(look, api, fake, tmp_path):
    import json
    import subprocess
    import sys
    from pathlib import Path

    title = "Warhammer 40,000: Space Marine 2 - Ultra Edition Bonus Pack!"
    steam = tmp_path / "steam"
    (steam / "steamapps").mkdir(parents=True)
    (steam / "steamapps" / "appmanifest_480.acf").write_text(f'"AppState" {{ "appid" "480" "name" "{title}" "StateFlags" "4" "installdir" "Missing" }}')
    source = Path(__file__).resolve().parents[2] / "sources" / "steam" / "bin" / "source"
    result = subprocess.run(
        [sys.executable, str(source), "install", "480"],
        env={**os.environ, "SOURCE_DATA_DIR": str(tmp_path / "source-data"), "SOURCE_SETTINGS_JSON": json.dumps({"steam_root": str(steam)})},
        capture_output=True,
        text=True,
        timeout=5,
        check=False,
    )
    assert result.returncode == 1 and title in result.stderr, "the store refuses the long-titled game's missing files"
    refusal = result.stderr.splitlines()[-1].removeprefix("steam: ")
    sources = api.screens.sources
    install_page(look)
    until(lambda: sources.rows)
    witcher = next(i for i, r in enumerate(sources.rows) if r["title"] == "The Witcher 3: Wild Hunt")
    look.window.resize(1280, 800)
    fake.core._data.setdefault("refusals", {})[sources.rows[witcher]["id"]] = refusal
    sources.install(witcher)
    shown = lambda: next((n for n in look.root.findChildren(QObject, "notice") if n.property("text") == refusal and n.property("visible")), None)
    notice = until(shown, "the store's own words, as the core hands them")
    settle(look.window)
    assert notice.property("truncated") is False, "whole on screen"


@reprise
def test_the_reprise_library_runs_in_homes_order_and_y_hearts_the_game_under_the_cursor(look, api):
    def title():
        game = page.property("currentGame")
        return game.property("title") if game is not None else None

    root = look.root
    root.goToTab(root.property("libraryTab"))
    page = look.page("libraryPage")
    until(lambda: title() == "The Technomancer", "the last played first, as on Home")
    look.press(Qt.Key.Key_Right, 2)
    until(lambda: title() == "Mini Metro", "a game just added sits among the played by its arrival")
    assert {h["glyph"] for h in read(page, "hints")} == {"A", "X", "Y", "Start", "B"}
    look.press(Qt.Key.Key_F)
    until(lambda: api.allGames.byId("mini-metro").favorite is True)
    look.press(Qt.Key.Key_Right)
    until(lambda: title() == "Dead Cells", "a heart leaves the order as it was")
    look.press(Qt.Key.Key_End)
    look.press(Qt.Key.Key_Left)
    until(lambda: title() == "Mirror's Edge", "the never played last")


@reprise
def test_the_reprise_detail_page_reads_as_scrolling_and_keeps_its_text_clear_of_the_hint_bar_at_larger_text(look, api):
    api.theme.textSize = "larger"
    settle(look.window)
    root = look.root
    invoke(root, "openDetail", api.allGames.byId("the-technomancer"))
    page = until(lambda: loaded(root.findChild(QObject, "detailPage")))
    until(lambda: page.property("activeFocus") is True)
    settle(look.window)
    bar = descendant(page, "detailScrollbar")
    assert bar.property("needed") is True, "a page longer than the screen shows that it scrolls, before a key is pressed"

    hints = descendant(page, "hintBar")

    def about():
        text = next(n for n in layout.Tree(look.window).texts() if n.name.endswith('"Two hundred years after "'))
        return text, hints.mapRectToScene(QRectF(0, 0, hints.width(), hints.height()))

    text, hint_rect = about()
    assert text.seen().bottom() <= hint_rect.top() + 1, "nothing of the description is drawn under the hint bar"
    look.press(Qt.Key.Key_Down)
    until(lambda: page.property("section") == 1)
    for _ in range(8):
        look.press(Qt.Key.Key_Down)
    settle(look.window)
    text, hint_rect = about()
    assert text.rect.bottom() <= hint_rect.top() + 1, "Down brings the rest of the description above the hint bar"


@reprise
def test_the_reprise_detail_page_has_one_line_of_play_and_the_screenshots_beside_the_description(look, api):
    def facts():
        page = until(lambda: loaded(root.findChild(QObject, "detailPage")))
        row = until(lambda: descendant(page, "stats"))
        return [f["key"] for f in read(row, "facts")] if row.isVisible() else []

    root = look.root
    game = api.allGames.byId("the-technomancer")
    invoke(root, "openDetail", game)
    until(lambda: facts() == ["playTime", "lastPlayed"], "one line: the play time and the last session, no sessions count")
    page = root.findChild(QObject, "detailPage")
    until(lambda: page.property("hasShots") is True and page.property("activeFocus") is True, "the store's screenshots, the page focused")
    look.press(Qt.Key.Key_Down)
    until(lambda: page.property("section") == 1 and page.property("scrollY") > 0, "down to the description")
    look.press(Qt.Key.Key_Right)
    assert (page.property("section"), page.property("shotIndex")) == (2, 0), "Right: the screenshots beside it"
    look.press(Qt.Key.Key_Down)
    assert page.property("shotIndex") == 1, "Down runs through them"
    pump(400)
    scrolled = page.property("scrollY")
    api.library.refresh("the-technomancer")
    pump(100)
    assert page.property("scrollY") == scrolled, "a refresh that moves no picture leaves the page where it stands"
    look.press(Qt.Key.Key_Left)
    assert page.property("section") == 1, "Left: back to the description"
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Return)
    until(lambda: page.property("lightbox") is True, "A on a screenshot views it")
    look.press(Qt.Key.Key_Escape)
    until(lambda: page.property("lightbox") is False and page.property("section") == 2)
    look.press(Qt.Key.Key_Escape)
    assert root.property("detailOpen") is False and page.property("scrollY") > 0, "B fades the page out where it stands"
    invoke(root, "openDetail", game)
    assert page.property("scrollY") == 0 and page.property("section") == 0, "the same game opened again starts at the top"
    invoke(root, "closeDetail")
    invoke(root, "openDetail", api.allGames.byId("mirrors-edge"))
    until(lambda: facts() == [], "never played: no line")


@reprise
def test_a_key_pressed_while_a_reprise_page_loads_reaches_it_once_loaded(look, api):
    from universe_ui import gamepad

    root = look.root
    game = api.allGames.byId("the-technomancer")
    home = look.home()
    shown = game_id(home)

    def b_as_it_loads(loader, pad=False):
        def b():
            loader.loaded.disconnect(b)
            if pad:
                # Posted, as the pad's keys are: it comes in right after the replay of the keys the page held.
                gamepad.post_key(Qt.Key.Key_Escape, True, window=look.window)
                gamepad.post_key(Qt.Key.Key_Escape, False, window=look.window)
            else:
                QTest.keyClick(look.window, Qt.Key.Key_Escape)

        loader.loaded.connect(b)

    invoke(root, "openDetail", game)
    detail = next(c for c in look.window.activeFocusItem().childItems() if c.inherits("QQuickLoader"))
    b_as_it_loads(detail)
    look.press(Qt.Key.Key_Right)
    until(lambda: root.property("detailOpen") is False, "B pressed as the Game page ends loading closes it")
    invoke(root, "openSub", "pages/SessionsPage.qml", {"game": game})
    b_as_it_loads(look.find("subLoader"))
    look.press(Qt.Key.Key_Right)
    until(lambda: root.property("subOpen") is False, "B pressed as a sub page ends loading closes it")
    until(lambda: detail.property("active") is False, "the Game page faded out")
    invoke(root, "openDetail", game)
    b_as_it_loads(detail, pad=True)
    look.press(Qt.Key.Key_Right)
    until(lambda: root.property("detailOpen") is False, "the pad's B as the Game page ends loading closes it")
    pump(100)
    assert game_id(home) == shown, "the Right held for each page reached it before the B that closed it"

    until(lambda: detail.property("active") is False, "the Game page faded out")
    invoke(root, "openDetail", game)
    look.press(Qt.Key.Key_Escape)
    until(lambda: root.property("detailOpen") is False, "B pressed as the Game page loads closes it")
    invoke(root, "openSub", "pages/GameSettingsPage.qml", {"game": game})
    look.press(Qt.Key.Key_Escape)
    until(lambda: root.property("subOpen") is False, "B pressed as a sub page loads closes it")
    settle(look.window)
    trace = FocusTrace(look.window)
    look.send(Qt.Key.Key_E, root.property("settingsTab"))
    assert root.property("tabIndex") == root.property("settingsTab")
    assert "tabKeyHold" in focus_names(look.window)
    look.send(Qt.Key.Key_Right)
    page = look.page("settingsPage")
    until(lambda: page.findChild(QObject, "settingsCards").property("activeFocus") is True, "Right while the tab loads enters its cards once loaded")
    settle(look.window)
    assert trace.stop().foreign("homePage", "tabKeyHold", "settingsPage") == []


@reprise
@pytest.mark.qt_log_ignore(r"Broken\.qml", extend=True)
def test_a_sub_page_that_fails_to_load_says_so_and_gives_the_keys_back(look, api, tmp_path):
    broken = tmp_path / "Broken.qml"
    broken.write_text("import QtQuick\nItem {\n")
    root = look.root
    home = look.home()
    shown = game_id(home)
    posted, clear = held_notices(look.engine)
    for opened in ("cold", "again, its loader gone"):
        clear()
        invoke(root, "openSub", QUrl.fromLocalFile(str(broken)).toString(), {"game": api.allGames.byId("the-technomancer")})
        look.press(Qt.Key.Key_Escape)
        until(lambda: root.property("subOpen") is False, f"{opened}: the page that never loaded is left")
        until(lambda: [n["error"] for n in posted()] == [True], f"{opened}: and says so")
        until(lambda: "homePage" in focus_names(look.window) and not look.find("subLoader").property("active"))
    look.press(Qt.Key.Key_Right)
    until(lambda: game_id(home) != shown, "the keys reach Home again")


@reprise
def test_keys_pressed_as_a_reprise_tab_swaps_reach_the_new_tab_in_order(look, api):
    root = look.root
    look.home()
    look.press(Qt.Key.Key_Up, 2)
    until(lambda: root.property("focusOwner") == "chrome")
    look.press(Qt.Key.Key_Right)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Down)
    until(lambda: look.page("libraryPage").property("activeFocus") is True, "Down from the bar onto a loading tab enters it once loaded")
    settle(look.window)
    assert trace.stop().foreign("tabKeyHold", "libraryPage") == []

    tabs = []
    root.tabIndexChanged.connect(lambda: tabs.append(root.property("tabIndex")))
    look.send(Qt.Key.Key_E)
    hold = look.window.activeFocusItem()
    assert hold.objectName() == "tabKeyHold"
    # RB once more as the load ends, before the held keys are replayed.
    hold.parentItem().loaded.connect(lambda: QTest.keyClick(look.window, Qt.Key.Key_E))
    look.send(Qt.Key.Key_Escape)
    look.send(Qt.Key.Key_E)
    media, library = root.property("mediaTab"), root.property("libraryTab")
    until(lambda: tabs == [media, 0, library, media], f"B pressed as a tab loads takes it home, then each RB a tab on: {tabs}")
    look.page("mediaPage")

    look.press(Qt.Key.Key_Q, 2)
    look.home()
    settle(look.window)
    trace = FocusTrace(look.window)
    look.send(Qt.Key.Key_Q)
    assert "tabKeyHold" in focus_names(look.window)
    look.send(Qt.Key.Key_Return)
    page = look.page("settingsPage")
    until(lambda: page.findChild(QObject, "settingsCards").property("activeFocus") is True, "A pressed with LB enters the first section of the tab LB reached")
    settle(look.window)
    assert trace.stop().foreign("tabKeyHold", "settingsPage") == []
    assert root.property("launching") is False and root.property("detailOpen") is False

    look.press(Qt.Key.Key_E)
    look.home()
    QTest.keyPress(look.window, Qt.Key.Key_Return)
    look.press(Qt.Key.Key_E)
    pump(600)
    QTest.keyRelease(look.window, Qt.Key.Key_Return)
    look.page("libraryPage")
    assert root.property("menuOpen") is False and root.property("launching") is False, "an A held on home does nothing once RB leaves it"


@reprise
def test_rb_after_a_question_answered_over_a_loading_tab_goes_through_at_once(look):
    root = look.root
    look.home()
    confirm = look.find("confirm")
    settle(look.window)
    look.send(Qt.Key.Key_E)
    assert "tabKeyHold" in focus_names(look.window), "the Library tab is still loading"
    invoke(confirm, "ask", {"message": "?"}, None)
    assert confirm.property("open") is True
    look.send(Qt.Key.Key_Return)
    assert "tabKeyHold" in focus_names(look.window), "the answer gives the focus back to the loading tab"
    trace = FocusTrace(look.window)
    look.send(Qt.Key.Key_E)
    assert root.property("tabIndex") == root.property("mediaTab"), "the release of the A that answered holds no RB back"
    look.page("mediaPage")
    settle(look.window)
    assert trace.stop().foreign("tabKeyHold", "mediaPage") == []


@pytest.mark.parametrize("look", LOOKS, indirect=True)
def test_a_at_once_after_a_settings_hit_in_a_cold_tab_acts_on_the_hit(look, api, fake):
    look.home()
    search = look.find_setting("mangohud")
    assert (fake.config()["launch"] or {}).get("mangohud") in (None, False)
    settle(look.window)
    trace = FocusTrace(look.window)
    # Reprise's cold tab holds both As as it loads; the consoles focus a pushed page a tick later, so their second A needs that tick.
    (look.press if look.stacked else look.send)(Qt.Key.Key_Return, 2)
    until(lambda: fake.config()["launch"].get("mangohud") is True, "the A pressed with the hit toggles its row")
    settle(look.window)
    assert trace.stop().foreign(search, "tabKeyHold", "settingsPage") == [], "no frame on the hidden home"
    assert not look.root.property("launching") and api.universe.currentSession is None
    assert not look.root.property("detailOpen")


@reprise
def test_the_reprise_game_page_holds_the_games_tools_and_the_hero_its_page_and_menu(look, api):
    def glyphs(hints):
        return {h["glyph"] for h in hints}

    root = look.root
    menu = look.find("gameMenu")
    home = look.home()
    until(lambda: game_id(home) == "the-technomancer")
    assert glyphs(read(home, "hints")) == {"A", "X", "Y", "Start"}, "the rail names every button that acts on the game"
    look.press(Qt.Key.Key_Up)
    until(lambda: home.property("onHero") is True)
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Return)
    until(lambda: root.property("detailOpen") is True, "the hero's Game page")
    page = until(lambda: loaded(root.findChild(QObject, "detailPage")))
    bar = until(lambda: descendant(page, "hintBar"))
    until(lambda: read(page, "pills") == ["play", "favourite", "more"], "Play, the heart and ···: the game's other tools are in its menu")
    until(lambda: page.property("activeFocus") is True)
    assert glyphs(read(bar, "hints")) == {"A", "Y", "Start", "B"}
    look.press(Qt.Key.Key_Right)
    assert page.property("action") == "favourite" and glyphs(read(bar, "hints")) == {"A", "Start", "B"}, "on the heart A favourites: no Y"
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Return)
    until(lambda: menu.property("open") is True and read(menu, "items")[0]["action"] == "play", "··· is the game menu")
    actions = [i["action"] for i in read(menu, "items")]
    assert {"settings", "media"} <= set(actions), "Game settings at its top, Media as the game has some"
    assert read(bar, "hints") == read(menu, "hints"), "the menu over the page has the bar"
    look.press(Qt.Key.Key_Down, actions.index("settings"))
    look.press(Qt.Key.Key_Return)
    sub = look.page("gameSettingsPage")
    until(lambda: sub.property("activeFocus") is True)
    look.press(Qt.Key.Key_Escape)
    until(lambda: root.property("subOpen") is False and page.property("activeFocus") is True)
    look.press(Qt.Key.Key_F1)
    until(lambda: menu.property("open") is True)
    look.press(Qt.Key.Key_Down, actions.index("media"))
    look.press(Qt.Key.Key_Right)
    until(lambda: [i["action"] for i in read(menu, "items")] == ["screenshots", "recordings", "journal"])
    look.press(Qt.Key.Key_Return)
    sub = look.page("screenshotsPage")
    until(lambda: sub.property("activeFocus") is True)
    look.press(Qt.Key.Key_Escape)
    until(lambda: root.property("subOpen") is False and page.property("activeFocus") is True)
    look.press(Qt.Key.Key_Escape)
    until(lambda: root.property("detailOpen") is False)
    until(lambda: home.property("onHero") is True)
    look.press(Qt.Key.Key_Right, 2)
    look.press(Qt.Key.Key_Return)
    until(lambda: menu.property("open") is True and read(menu, "items")[1]["action"] == "details", "the hero's More is the game menu")
    look.press(Qt.Key.Key_Escape)
    page = look.game_page("batman-arkham-origins")
    look.press(Qt.Key.Key_F1)
    until(lambda: menu.property("open") is True)
    look.press(Qt.Key.Key_Down, [i["action"] for i in read(menu, "items")].index("achievements"))
    look.press(Qt.Key.Key_Return)
    look.page("achievementsPage")


@reprise
def test_the_reprise_bar_holds_the_library_and_power(look, api, fake):
    root = look.root
    confirm = look.find("confirm")
    bar = look.find("tabBar")
    assert all(tab["icon"] for tab in read(bar, "tabs")), "every tab carries its glyph"
    look.home()
    title = look.find("barTitle")
    assert not (title.property("visible") and title.property("truncated")), "Home names nothing there, and nothing shows cut"
    look.press(Qt.Key.Key_E)
    page = look.page("libraryPage")
    assert root.property("tabIndex") == root.property("libraryTab") and bar.property("currentIndex") == root.property("libraryTab"), "a tab of its own, lit"
    first = until(lambda: game_id(page))
    until(lambda: bar.property("title") == api.allGames.byId(first).title, "the bar names the focused game")
    look.press(Qt.Key.Key_Right)
    until(lambda: game_id(page) != first and bar.property("title") == api.allGames.byId(game_id(page)).title, "and follows the cursor")
    long = "Batman: Arkham Asylum Game of the Year Edition"
    fake.set(game_id(page), "title", long)
    api.universe.libraryChanged.emit([])
    until(lambda: title.property("text") == long)
    assert title.property("truncated") is False, "a long name shrinks to fit the bar, never cut"
    look.press(Qt.Key.Key_Up)
    until(lambda: bar.property("activeFocus") is True)
    look.press(Qt.Key.Key_Right, bar.property("powerIndex") - bar.property("index"))
    assert bar.property("onPower") is True
    look.press(Qt.Key.Key_Return)
    until(lambda: confirm.property("open") is True and read(confirm, "items")[0]["action"] == "quit", "the bar's power button asks Power")
    look.press(Qt.Key.Key_Escape)
    until(lambda: confirm.property("open") is False and bar.property("activeFocus") is True, "Stay leaves the focus on the bar")
    look.press(Qt.Key.Key_Escape)
    home = look.home()
    until(lambda: root.property("tabIndex") == 0 and home.property("activeFocus") is True, "B on another tab's bar goes home, not back to that tab")


@reprise
def test_the_reprise_bar_shows_a_title_at_a_readable_size_or_not_at_all_at_larger_text(look, api, fake):
    api.theme.textSize = "larger"
    settle(look.window)
    look.home()
    look.press(Qt.Key.Key_E)
    page = look.page("libraryPage")
    first = until(lambda: game_id(page))
    title = look.find("barTitle")
    fake.set(first, "title", "Batman: Arkham Asylum Game of the Year Edition")
    api.universe.libraryChanged.emit([])
    until(lambda: title.property("text").startswith("Batman"))
    settle(look.window)
    shown = title.property("visible")
    drawn, asked = layout._facts(title)[8], title.property("font").pixelSize()
    assert not shown or (not title.property("truncated") and drawn >= asked * 0.75 - 0.5), "a title is drawn at a readable size or left out"
    assert not shown, "a name this long has no room beside the tabs at larger text"
    fake.set(first, "title", "Doom")
    api.universe.libraryChanged.emit([])
    until(lambda: title.property("text") == "Doom" and title.property("visible") is True, "a short title comes back whole")


def nine_games(api, fake):
    """The fixture's hidden game shown too: nine games and the add tile, past the Universe look's first row of nine."""
    fake.set("cyberpunk-2077", "hidden", "false")
    api.universe.libraryChanged.emit([])
    until(lambda: api.allGames.count == 9)


def library(look):
    if look.stacked:
        return look.open({"switch2": "pages/AllSoftwarePage.qml", "ps5": "pages/LibraryPage.qml"}[look.name])
    look.root.goToTab(look.root.property("libraryTab"))
    return look.page("libraryPage")


@reprise
def test_a_long_title_on_a_cover_without_art_keeps_its_lines_apart(look, api, fake):
    nine_games(api, fake)
    fake.set("cyberpunk-2077", "title", "Batman: Arkham Asylum Game of the Year Edition")
    api.universe.libraryChanged.emit([])
    library(look)
    until(lambda: any("Batman: Arkham Asylum" in n.name for n in layout.Tree(look.window).texts()), "the title drawn on a cover without art")
    settle(look.window)
    assert [f for f in layout.check(look.window) if f.kind == "text-cramped"] == []


@reprise
def test_the_reprise_library_s_covers_come_in_reading_order(look, api):
    # Each test's fake profile is fresh, and Home decodes these files at another size: the pixmap cache has none of them.
    root, came, watched = look.root, [], []

    def place(cover):
        at = cover.mapToScene(cover.boundingRect().topLeft())
        return round(at.y()), round(at.x())

    def arrived(cover):
        if cover.property("status") == IMAGE_READY:
            came.append([cover])

    root.goToTab(root.property("libraryTab"))
    deadline = QDeadlineTimer(int(scaled(5000)))
    while sum(map(len, came)) < api.allGames.count:
        assert not deadline.hasExpired(), f"{sum(map(len, came))} of {api.allGames.count} covers came in"
        page = root.property("activePage")
        found = [c for c in descendants(page, "cover") if c not in watched] if page is not None and page.objectName() == "libraryPage" else []
        # Already in when first seen: within the last millisecond, in an order no longer known.
        early = [c for c in found if c.property("status") == IMAGE_READY]
        if early:
            came.append(early)
        for cover in found:
            cover.statusChanged.connect(lambda cover=cover: arrived(cover))
            watched.append(cover)
        pump(1)
    settle(look.window)
    # The grid places a cover once it is built, so the places are read after it has settled, not as each cover came in.
    order = [place(c) for batch in came for c in sorted(batch, key=place)]
    assert order == sorted(order), "top row first, left to right"


def test_the_right_stick_pages_the_library_from_a_clamp_at_its_top(look, api, fake):
    def cursor():
        if not look.stacked:
            return game_id(page)
        current = grid.property("current")
        return current.property("id") if isinstance(current, QObject) else (read(grid, "current") or {}).get("id")

    warnings = record(look.engine.warnings)
    nine_games(api, fake)
    page = library(look)
    grid = page.findChild(QObject, "grid")
    first = until(cursor)
    look.press(Qt.Key.Key_BracketLeft)
    assert cursor() == first, "the first row is a clamp"
    look.press(Qt.Key.Key_BracketRight)
    until(lambda: cursor() != first, "a screenful down")
    look.press(Qt.Key.Key_BracketLeft)
    until(lambda: cursor() == first, "and back up")
    assert warnings == []


@reprise
def test_down_past_the_last_reprise_library_row_lands_on_the_add_tile_and_back_on_its_column(look, api, fake):
    nine_games(api, fake)
    page = library(look)
    first = until(lambda: game_id(page))
    look.press(Qt.Key.Key_Right, 3)
    look.press(Qt.Key.Key_BracketRight)
    until(lambda: page.property("onAddTile") is True, "down past the last game's row lands on the last cell")
    look.press(Qt.Key.Key_BracketRight, 3)
    assert page.property("onAddTile") is True
    look.press(Qt.Key.Key_BracketLeft)
    until(lambda: game_id(page) == first, "back up from the last cell: its own column, the first")


@reprise
def test_the_reprise_artwork_page_opens_on_a_slot_and_lists_its_candidates(look, api):
    root = look.root
    game = api.allGames.byId("the-technomancer")
    page = look.open("pages/ArtworkPage.qml", {"game": game, "slot": "logo"})
    form = api.screens.artwork
    until(lambda: form.gameId == "the-technomancer")
    assert page.property("level") == "browser", "opened on a slot, the page went straight to its candidates"
    until(lambda: form.candidatesSlot == "logo" and form.candidates)
    page.back()
    until(lambda: root.property("subOpen") is False, "opened on a slot, B leaves the page rather than showing the cards")
    page = look.open("pages/ArtworkPage.qml", {"game": game})
    until(lambda: page.property("level") == "slots")
    page.setProperty("index", 0)
    page.moveAcross(1)
    page.moveDown()
    page.moveAcross(-1)
    page.moveAcross(1)
    assert page.property("index") == 4, "the box front remembers the row it was left from"
    assert all(read(page, "uses").get(s["slot"]) for s in read(page, "slots")), "every slot says where it shows"
    page.openMenu()
    until(lambda: page.property("modal") is True)


@reprise
def test_a_long_candidate_name_leaves_room_for_its_badge_and_ids(look, api, fake):
    fake.set("dead-cells", "title", "Batman: Arkham Asylum Game of the Year Edition")
    api.universe.libraryChanged.emit([])
    page = look.open("pages/ArtworkPage.qml", {"game": api.allGames.byId("dead-cells"), "slot": "logo"})
    page.searchFor("")
    form = api.screens.artwork
    until(lambda: form.hits and not page.property("searching"), "the candidates of the game")
    form.pin(form.hits[1]["id"])
    until(lambda: form.hits[1]["current"] and not page.property("searching"), "the longer name is the current one")
    settle(look.window)
    layout.calm(look.window)
    assert [f.items for f in layout.check(look.window) if f.kind in ("text-over-text", "text-overflow")] == []


@reprise
def test_a_background_too_tall_for_the_home_is_marked(look, api):
    form = api.screens.artwork
    page = look.open("pages/ArtworkPage.qml", {"game": api.allGames.byId("dead-cells"), "slot": "background"})
    until(lambda: form.candidatesSlot == "background" and form.candidates and not form.candidatesBusy)
    narrow = [c["narrow"] for c in form.candidates]
    assert True in narrow and False in narrow
    until(lambda: sum(m.isVisible() for m in descendants(page, "tooTall")) == sum(narrow), "each too tall is marked, the rest not")


@stacked
def test_an_artwork_slot_lists_what_shows_then_the_candidates_and_a_pick_puts_the_default_under_it(look, api, fake):
    form = api.screens.artwork
    page = look.open("pages/ArtworkPage.qml", {"gameId": "dead-cells"})
    until(lambda: form.gameId == "dead-cells" and [s["slot"] for s in read(page, "slots")][:2] == ["box_front", "square"])
    page.setProperty("index", 1)
    look.press(Qt.Key.Key_Return)
    top = look.page("artworkSlotPage")
    until(lambda: top.property("slot") == "square" and form.candidatesSlot == "square" and form.candidates)
    cells = until(lambda: (cells := read(top, "cells")) and len(cells) == 2 + len(form.candidates) and cells)
    assert cells[0]["kind"] == "now" and cells[1]["kind"] == "candidate" and cells[-1]["kind"] == "key"
    top.setProperty("cellIndex", 2)
    picked = record(fake.mediaChanged)
    look.press(Qt.Key.Key_Return)
    until(lambda: picked)
    until(lambda: read(top, "cells")[1]["kind"] == "under" and form.slot("square")["kind"] == "picked", "a pick puts the default under it")
    until(lambda: top.property("cellIndex") == 3, "the ring stays on the candidate that was picked")


@reprise
def test_the_settings_artwork_button_asks_then_fetches_and_stops(look, api, fake, monkeypatch):
    from universe_ui import fake_core

    monkeypatch.setattr(fake_core, "STEP_S", 0.15)
    fake.core._game("control")["metadata"]["description"] = ""
    page = look.settings("artwork")
    store = api.screens.artworkOverview
    until(lambda: store.missingGames == 1, "a description alone missing still offers the fetch")
    assert all(s["kind"] != "missing" for r in store.rows for s in r["slots"])
    overview = until(lambda: page.findChild(QObject, "artworkOverview"))
    settle(look.window)
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Up)
    until(lambda: overview.property("onButton") is True)
    look.press(Qt.Key.Key_Return)
    until(lambda: page.findChild(QObject, "dialog").property("open") is True, "the fetch asks first")
    assert store.job is None, "nothing runs before the confirm"
    look.press(Qt.Key.Key_Return)
    until(lambda: store.job is not None and store.job["total"] > 0)
    look.press(Qt.Key.Key_Return)
    until(lambda: store.job["cancelled"] and overview.property("buttonDim") is True, "A again stops it")
    until(lambda: store.job["ok"] is not None and overview.property("buttonDim") is False)


@reprise
def test_the_settings_artwork_opened_again_names_no_pick_removed_meanwhile(look, api, fake):
    store = api.screens.artworkOverview
    page = look.settings("artwork")
    first = until(lambda: store.rows and store.rows[0]["id"])
    fake.mediaSetSlot(first, "box_front", fake.game(first)["media"]["logo"])
    until(lambda: slot_kind(store, first, "box_front") == "picked")
    picked = fake.core._game(first)["overrides"]["box_front"]
    look.press(Qt.Key.Key_Escape)
    look.press(Qt.Key.Key_Up)
    until(lambda: page.property("sectionId") != "artwork")
    assert fake.mediaUnset(first, "box_front") and not os.path.exists(picked)
    until(lambda: all(not s["url"] or os.path.exists(QUrl(s["url"]).toLocalFile()) for r in store.rows for s in r["slots"]), "a row names the pick removed")
    look.press(Qt.Key.Key_Down)
    until(lambda: page.property("sectionId") == "artwork" and page.findChild(QObject, "artworkOverview"))
    until(lambda: slot_kind(store, first, "box_front") == "default")
    settle(look.window)


def slot_kind(store, game, slot):
    return next((s["kind"] for r in store.rows if r["id"] == game for s in r["slots"] if s["slot"] == slot), None)


POWER_MENU = {"reprise": "confirm", "switch2": "picker", "ps5": "popup"}


def test_b_held_opens_the_power_menu_and_power_off_asks_again_cancel_first(look, api):
    def hold(ms=0, until_shown=None):
        QTest.keyPress(look.window, Qt.Key.Key_Escape)
        if until_shown:
            until(until_shown, "held past the hold: the power menu")
        else:
            pump(ms)
        QTest.keyRelease(look.window, Qt.Key.Key_Escape)

    until(lambda: api.system.actions)
    menu = look.find(POWER_MENU[look.name])
    dialog = look.dialog()
    keys = [i.get("action", i.get("act")) for i in call(look.root, "powerItems")]
    hold(100)
    assert menu.property("open") is False, "a tap is a tap"
    hold(until_shown=lambda: menu.property("open") is True)
    hold(500)
    assert menu.property("open") is False, "held on the menu: B closes it and the hold asks nothing more"
    hold(until_shown=lambda: menu.property("open") is True)
    look.press(Qt.Key.Key_Down, keys.index("power_off"))
    look.press(Qt.Key.Key_Return)
    until(
        lambda: dialog.property("open") is True and dialog.property("index") == 0 and not (dialog is not menu and menu.property("open")),
        "power off asks again, Cancel under the cursor",
    )
    look.press(Qt.Key.Key_Right if look.stacked else Qt.Key.Key_Down)
    look.press(Qt.Key.Key_Return)
    assert until(lambda: api.universe.core.powered) == ["power_off"]


@reprise
def test_reboot_and_power_off_close_the_game_first_and_suspend_leaves_it(look, api, fake):
    confirm = look.find("confirm")

    def pick(action):
        look.root.askPower()
        until(lambda: confirm.property("open") is True and read(confirm, "items")[0]["action"] == "quit")
        look.press(Qt.Key.Key_Down, [i["action"] for i in read(confirm, "items")].index(action))
        look.press(Qt.Key.Key_Return)

    def powered(n):
        until(lambda: len(fake.core.powered) >= n)
        return fake.core.powered

    failed = record(api.system.failed)
    until(lambda: api.system.actions)
    fake.launch("mirrors-edge", "")
    until(lambda: fake.currentSession)
    pick("suspend")
    assert powered(1) == ["suspend"]
    until(lambda: confirm.property("open") is False)
    assert fake.core.current(), "suspend leaves the game running"
    pick("power_off")
    title = api.allGames.byId("mirrors-edge").title
    until(
        lambda: confirm.property("open") is True and confirm.property("index") == 0 and title in confirm.property("note"),
        "the question names the game it closes",
    )
    look.press(Qt.Key.Key_Return)
    until(lambda: confirm.property("open") is False)
    assert fake.core.powered == ["suspend"], "Cancel under the cursor: one A too many powers nothing off"
    pick("reboot")
    until(lambda: confirm.property("open") is True and confirm.property("index") == 0)
    look.press(Qt.Key.Key_Down)
    look.press(Qt.Key.Key_Return)
    assert powered(2) == ["suspend", "reboot"]
    assert fake.core.current() is None, "the game is stopped before the reboot"
    fake.core.power_error = 'Operation inhibited by "nosleep"'
    api.system.run("suspend")
    assert until(lambda: failed)[0][0] == "suspend"


@reprise
def test_a_reprise_list_that_fits_shows_every_row_without_scrolling(look, api):
    def fits(menu, what):
        until(lambda: menu.property("open") is True and menu.property("slide") == 0, what)
        flick = menu.findChild(QObject, "scroll")
        settle(look.window)
        assert flick.property("contentHeight") <= flick.property("height") + 0.5, (
            f"{what}: the rows need {flick.property('contentHeight')}, the panel leaves {flick.property('height')}"
        )
        assert flick.property("contentY") == 0, what

    def closed(menu):
        look.press(Qt.Key.Key_Escape)
        until(lambda: menu.property("open") is False)

    confirm = look.find("confirm")
    look.home()
    api.screens.controller.walkOffered.emit("x", "8BitDo Ultimate 2C")
    fits(confirm, "a question with a note")
    closed(confirm)
    look.root.askPower()
    fits(confirm, "a question alone")
    closed(confirm)
    invoke(confirm, "ask", {"message": "A question that goes on " * 20, "detail": "A note that goes on and on. " * 200}, None)
    fits(confirm, "a question with an endless note")
    closed(confirm)
    menu = look.find("gameMenu")
    look.press(Qt.Key.Key_F1)
    fits(menu, "a list beside its row")
    look.press(Qt.Key.Key_Down, [i["action"] for i in read(menu, "items")].index("media"))
    look.press(Qt.Key.Key_Return)
    until(lambda: len(read(menu, "stack")) == 1)
    fits(menu, "a titled list beside its row")


@switch2
def test_the_switch2_picker_opens_on_a_late_choice_in_view(look):
    picker = look.find("picker")
    invoke(picker, "show", {"title": "Pick", "choices": [f"Choice {i}" for i in range(12)], "index": 11}, None)
    choices = picker.findChild(QObject, "choices")
    until(
        lambda: (
            choices.property("count") == 12
            and choices.property("contentY") + choices.property("height") == choices.property("originY") + choices.property("contentHeight")
        ),
        "the last row shows with the room under it",
    )


@stacked
def test_a_dialog_taller_than_the_screen_scrolls_its_text(look):
    dialog = look.dialog()
    flick = dialog.findChild(QObject, "scroll")

    def ask(spec):
        invoke(dialog, "show", spec, None)
        until(lambda: dialog.property("open") is True)
        settle(look.window)

    def closed():
        look.press(Qt.Key.Key_Escape)
        until(lambda: dialog.property("open") is False)

    def read_on():
        if flick.property("contentY") >= flick.property("contentHeight") - flick.property("height"):
            return True
        look.press(Qt.Key.Key_Down)
        return False

    ask({"message": "Delete the save?", "buttons": ["Cancel", "Delete"]})
    look.press(Qt.Key.Key_Down)
    assert flick.property("contentY") == 0, "a short question does not move"
    closed()
    ask({"message": "A question", "detail": "A detail that goes on and on. " * 100, "buttons": ["Cancel", "OK"]})
    until(lambda: flick.property("contentHeight") > flick.property("height"))
    assert flick.parentItem().property("height") <= look.window.height(), "the card stays on the screen"
    look.press(Qt.Key.Key_Down)
    until(lambda: flick.property("contentY") > 0, "Down reads on")
    until(read_on, "Down reaches the end")
    closed()
    ask({"message": "Again", "buttons": ["OK"]})
    until(lambda: flick.property("contentY") == 0, "a new question starts at its top")


@stacked
def test_the_folder_sheet_follows_the_chip_past_the_screen_edge(look, tmp_path, monkeypatch):
    from universe_ui.screens import paths

    drives = [tmp_path / f"Drive {i:02}" for i in range(30)]
    for d in drives:
        d.mkdir(parents=True)
    monkeypatch.setattr(paths, "_mounts", lambda: [str(d) for d in drives])
    invoke(look.root, "browse", {"path": str(drives[0])}, None)
    folder = look.find("folder")
    chips = until(lambda: (c := folder.findChild(QObject, "chips")) and (c.property("count") or 0) >= 30 and c)
    look.press(Qt.Key.Key_Up)
    look.press(Qt.Key.Key_Right, chips.property("count"))
    assert chips.property("currentIndex") == chips.property("count") - 1
    chip = chips.property("currentItem")
    until(lambda: chip.property("x") + chip.property("width") <= chips.property("contentX") + chips.property("width"), "the last chip is in view")


@stacked
def test_b_on_the_folder_chips_closes_the_sheet_however_deep_it_opened(look, tmp_path):
    page = look.open("pages/SettingsPage.qml")
    deep = tmp_path / "a" / "b" / "c"
    deep.mkdir(parents=True)
    invoke(look.root, "browse", {"path": str(deep)}, None)
    folder = until(lambda: (f := look.find("folder")).property("activeFocus") and f)
    look.press(Qt.Key.Key_Up)
    assert folder.property("zone") == "chips"
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Escape)
    until(lambda: folder.property("open") is False and page.property("activeFocus") is True, "one B gives the focus back to the page")
    settle(look.window)
    assert trace.stop().foreign("folder", "settingsPage") == [], "every frame of the way out: the focus in the sheet or on the page"


@reprise
def test_a_section_switch_lights_no_row_where_the_cursor_was(look, api):
    page = look.settings("sources")
    cards = page.findChild(QObject, "settingsCards")
    until(lambda: len(content_rows(page)) > 3)
    cards.setProperty("index", 3)
    page.setProperty("section", call(page, "sectionIndex", "install"))
    rows = content_rows(page)
    first = call(cards, "firstStop")["row"]
    assert cards.property("index") in (-1, first), "the new section's rows never show the cursor where the old one had it"
    until(lambda: cards.property("index") == first and len(rows) > first, "then it lands on the first row")


@reprise
def test_reprise_about_shows_the_build(look, fake):
    page = look.settings("quit")
    until(lambda: page.property("sectionId") == "about", "Quit lives in About now")
    content = read(page, "content")
    keys = [r["key"] for r in content["rows"]]
    assert keys == ["version", "changelog", "whats_new", "setup", "power"]
    assert content["rows"][0]["display"] == fake.version()
    assert content["rows"][0]["type"] == "action", "A on the version opens what's new"
    assert [s["id"] for s in read(page, "sections")][-4:] == ["sound", "storage", "doctor", "about"], "no Search, Updates or Quit section"
    power = keys.index("power")
    invoke(page, "activate", power, content["rows"][power])
    confirm = look.find("confirm")
    until(
        lambda: confirm.property("open") is True and [i["action"] for i in read(confirm, "items")] == [i["action"] for i in call(look.root, "powerItems")],
        "the row opens the menu B held opens",
    )


@reprise
def test_the_reprise_game_menu_hides_the_media_a_game_has_none_of(look, api, fake):
    def actions():
        return [i["action"] for i in read(menu, "items")]

    def depth():
        return len(read(menu, "stack") or [])

    menu = look.find("gameMenu")
    page = look.home()
    until(lambda: game_id(page) == "the-technomancer")
    look.press(Qt.Key.Key_F1)
    until(lambda: menu.property("open") is True)
    items = {i["action"]: i for i in read(menu, "items")}
    assert set(items) == {"play", "details", "favourite", "settings", "search", "media", "manage"}
    assert items["media"]["more"] is True and items["manage"]["more"] is True
    media = actions().index("media")
    look.press(Qt.Key.Key_Down, media)
    until(lambda: lit_rows(menu) == [media], "the cursor settles on Media")
    trace = FocusTrace(look.window, menu)
    look.press(Qt.Key.Key_Return)
    assert depth() == 1 and lit_rows(menu) == [0], "the list pushed is built lit on its cursor alone"
    until(lambda: menu.property("open") is True and depth() == 1)
    counts = {kind: len(getattr(fake, kind)("the-technomancer")) for kind in ("screenshots", "recordings", "journal")}
    assert all(counts.values()), "the fixture game has every kind"
    assert set(actions()) == set(counts), "the kinds the game has"
    look.press(Qt.Key.Key_Escape)
    assert depth() == 0 and lit_rows(menu) == [media], "the list B comes back to lights the row that opened it, none on the way"
    settle(look.window)
    trace.stop()
    assert trace.most_lit() == 1 and trace.foreign("gameMenu") == [], "every frame of the push and the pop: one row lit, the focus in the menu"
    assert menu.property("open") is True and actions()[menu.property("index")] == "media", "B comes back to the row that opened it"
    look.press(Qt.Key.Key_Escape)
    until(lambda: menu.property("open") is False)

    invoke(look.root, "openMenu", api.allGames.byId("mini-metro"), page.property("menuAnchor"))
    until(
        lambda: menu.property("open") is True and set(actions()) == {"play", "details", "favourite", "settings", "search", "manage"},
        "nothing to browse: no Media row",
    )
    look.press(Qt.Key.Key_Down, actions().index("manage"))
    look.press(Qt.Key.Key_Return)
    until(lambda: depth() == 1 and set(actions()) == {"artwork", "sessions", "data", "remove"})
    remove = actions().index("remove")
    assert read(menu, "items")[remove]["danger"] is True
    look.press(Qt.Key.Key_Down, remove)
    look.press(Qt.Key.Key_Return)
    assert depth() == 2 and lit_rows(menu) == [0], "the removal asks first, Keep it under the cursor"
    look.press(Qt.Key.Key_Down)
    look.press(Qt.Key.Key_Return)
    until(lambda: menu.property("open") is False)
    until(lambda: api.allGames.byId("mini-metro") is None)


@reprise
def test_back_from_a_runner_games_settings_lands_on_its_row(look, api):
    def row():
        """The game's row where it is now: the form's rows grow as its data comes in."""
        return next(k for k, r in enumerate(form.rows) if r.get("gameId") == game)

    page = look.open("pages/FormPage.qml", {"runner": "dolphin"})
    form = api.screens.runner
    game = until(lambda: next((r["gameId"] for r in form.rows if r.get("gameId")), None), "the Games card")
    menu = page.findChild(QObject, "menu")
    invoke(page, "activate", row(), form.rows[row()])
    until(lambda: menu.property("open") is True)
    look.press(Qt.Key.Key_End)
    look.press(Qt.Key.Key_Return)
    assert read(menu, "items")[1]["action"] == "yes" and lit_rows(menu) == [0], "the question asked in place: Keep it alone lit"
    look.press(Qt.Key.Key_Escape)
    until(lambda: menu.property("open") is False)
    body = page.findChild(QObject, "cardSections")
    invoke(body, "landOn", row())
    invoke(page, "activate", row(), form.rows[row()])
    until(lambda: menu.property("open") is True)
    look.press(Qt.Key.Key_Return)
    sub = look.page("gameSettingsPage")
    until(lambda: sub.property("activeFocus") is True)
    settle(look.window)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Escape)
    back = look.page("formPage")
    body = until(lambda: back.findChild(QObject, "cardSections"))
    cards = until(lambda: body.findChild(QObject, "settingsCards"))
    until(lambda: body.property("zone") == "rows" and form.rows[cards.property("index")].get("gameId") == game, "back on the game's row")
    settle(look.window)
    assert trace.stop().foreign("subLoader") == [], "no frame hands the focus to the tab under the pages on the way back"


@pytest.mark.parametrize("look", LOOKS, indirect=True)
def test_back_from_a_page_shows_the_focus_on_no_third_item(look):
    home = look.home()
    page = look.open("pages/GameSettingsPage.qml", look.game("the-technomancer"))
    until(lambda: page.property("activeFocus") is True)
    settle(look.window)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Escape)
    until(lambda: home.property("activeFocus") is True, "home has the focus back")
    settle(look.window)
    assert trace.stop().foreign("gameSettingsPage", "homePage") == [], "every frame of the way back: the focus on the page left or home"


def game_settings(look, key):
    """The game's settings page, landed on `key`."""
    page = look.open("pages/GameSettingsPage.qml", {**look.game("the-technomancer"), "key": key})
    until(lambda: current_row(page).get("key") == key, f"landed on {key}")
    settle(look.window)
    return page


def sheet_open(page, name):
    """Whether the value editor's `name` sheet is up: they load on first use."""
    found = page.findChild(QObject, name)
    return found is not None and found.property("open") is True


@reprise
def test_the_game_settings_page_applies_a_value_to_all_games(look, fake):
    page = game_settings(look, "launch.ntsync")
    messages = record(page.message)
    look.press(Qt.Key.Key_Return)
    until(lambda: fake.game("the-technomancer")["launch"]["ntsync"] is False and page.property("canPromote") is True)
    look.press(Qt.Key.Key_F1)
    look.press(Qt.Key.Key_Down, [i["action"] for i in read(page, "moreItems")].index("promote"))
    look.press(Qt.Key.Key_Return)
    until(lambda: fake.config()["set"]["launch"]["ntsync"] is False and own(fake, "ntsync") is None)
    until(lambda: current_row(page)["origin"] == "global" and page.property("canPromote") is False)
    assert len(messages) == 1, "the form's word on what came of it, once"


def test_game_settings_land_a_hit_behind_advanced_and_edit_it(look, api, fake):
    form = api.screens.gameSettings
    page = game_settings(look, "launch.ntsync")
    assert form.showAdvanced is True, "an advanced row: Advanced comes on"
    sections = read(page, "sections")
    look.press(Qt.Key.Key_Return)
    until(
        lambda: fake.game("the-technomancer")["launch"]["ntsync"] is False and current_row(page)["origin"] == "game",
        "changing the value is what sets it on the game",
    )
    look.press(Qt.Key.Key_I)
    until(lambda: own(fake, "ntsync") is None and current_row(page)["origin"] != "game", "X drops the game's own value")
    look.press(Qt.Key.Key_F)
    until(lambda: form.showAdvanced is False and read(page, "sections") == sections, "Y: the rows go, the cards stay")


@reprise
def test_the_game_settings_page_shows_an_advanced_change_with_advanced_off(look, api, fake):
    page = game_settings(look, "launch.proton")
    form = api.screens.gameSettings
    proton = page.findChild(QObject, "cardSections").property("section")
    for _ in range(8):
        if current_row(page)["key"] == "launch.prefix":
            break
        look.press(Qt.Key.Key_Down)
    until(lambda: current_row(page)["key"] == "launch.prefix", "the game's own prefix sits under the Proton card's rows")
    assert form.showAdvanced is False
    look.press(Qt.Key.Key_I)
    until(
        lambda: own(fake, "prefix") is None and current_row(page)["key"] == "launch.proton",
        "reset, the row goes back behind Advanced and the cursor to the card's first row",
    )
    assert form.showAdvanced is False and page.findChild(QObject, "cardSections").property("section") == proton


@reprise
def test_the_game_settings_page_adds_a_variable_from_one_sheet(look, fake):
    def type_text(text):
        for ch in text:
            QTest.keyClick(look.window, ch)

    page = game_settings(look, "launch.env")
    assert current_row(page)["map"] is True, "the hit lands on the row that adds a variable"
    look.press(Qt.Key.Key_Return)
    until(lambda: sheet_open(page, "textSheet"))
    sheet = page.findChild(QObject, "textSheet")
    assert sheet.property("pair") is True and sheet.property("typing") == 0, "one sheet, two fields: the name first"
    type_text("DXVK_HUD")
    look.press(Qt.Key.Key_Return)
    until(lambda: sheet.property("typing") == 1, "then the value")
    type_text("fps")
    look.press(Qt.Key.Key_Return)
    until(lambda: {h["glyph"] for h in read(page, "hints")} == {"A", "Y", "B"}, "then which games it is for: A this one, Y all")
    look.press(Qt.Key.Key_Return)
    until(lambda: fake.game("the-technomancer")["launch"].get("env") == {"DXVK_HUD": "fps"})
    until(lambda: current_row(page)["key"] == "launch.env.DXVK_HUD", "the new variable is a row of its own, the cursor on it")
    assert current_row(page)["origin"] == "game"
    look.press(Qt.Key.Key_I)
    until(lambda: fake.game("the-technomancer")["launch"].get("env", {}) == {}, "X removes it")


@reprise
def test_a_path_row_is_typed_first_under_a_keyboard(look, api, fake):
    from PySide6.QtCore import QCoreApplication

    from universe_ui import gamepad

    warnings = record(look.engine.warnings)
    page = game_settings(look, "launch.exe")
    assert current_row(page)["type"] == "path"
    gamepad.post_key(Qt.Key.Key_Return, True, window=look.window)
    gamepad.post_key(Qt.Key.Key_Return, False, window=look.window)
    QCoreApplication.sendPostedEvents()
    until(lambda: sheet_open(page, "pathSheet"), "under a pad the folders come first")
    assert api.keys.mode == "pad"
    look.press(Qt.Key.Key_Escape)
    look.press(Qt.Key.Key_Return)
    until(lambda: sheet_open(page, "textSheet") and not sheet_open(page, "pathSheet"), "under a keyboard the path is typed first")
    assert api.keys.mode == "keyboard"
    look.press("2")
    look.press(Qt.Key.Key_Return)
    until(lambda: fake.game("the-technomancer")["launch"]["exe"] == "/mnt/games/PC/The Technomancer/TheTechnomancer.exe2", "the field held the value")
    look.press(Qt.Key.Key_Return)
    until(lambda: sheet_open(page, "textSheet"))
    look.press(Qt.Key.Key_F1)
    until(lambda: sheet_open(page, "pathSheet") and api.screens.paths.files is True, "F1: the folders, for a file")
    look.press(Qt.Key.Key_F)
    until(lambda: sheet_open(page, "textSheet") and not sheet_open(page, "pathSheet"), "Y: back to typing")
    look.press(Qt.Key.Key_Escape)
    until(lambda: not sheet_open(page, "textSheet"))
    assert warnings == []


@reprise
def test_artworks_keyboard_closed_after_the_folders_leaves_no_focus_behind(look, fake):
    page = look.open("pages/ArtworkPage.qml", look.game("the-technomancer"))
    settle(look.window)
    invoke(page, "typePath", "/mnt/games")
    until(lambda: sheet_open(page, "textSheet"))
    look.press(Qt.Key.Key_F1)
    until(lambda: sheet_open(page, "pathSheet") and not sheet_open(page, "textSheet"), "Start: the folders")
    look.press(Qt.Key.Key_F)
    until(lambda: sheet_open(page, "textSheet") and not sheet_open(page, "pathSheet"), "Y: back to typing")
    look.press(Qt.Key.Key_Return)
    until(lambda: not sheet_open(page, "textSheet"))
    until(lambda: "textSheet" not in focus_names(look.window), "the closed keyboard keeps no focus, hidden")


def test_the_sheets_type_the_physical_keyboards_letters(fake, tmp_path, monkeypatch):
    from PySide6.QtCore import QCoreApplication

    from universe_ui import gamepad
    from universe_ui.api import Api
    from universe_ui.screens.power import FAKE

    def press(key=Qt.Key.Key_Return):
        gamepad.post_key(key, True, window=look.window)
        gamepad.post_key(key, False, window=look.window)
        QCoreApplication.sendPostedEvents()

    monkeypatch.setenv("XKB_DEFAULT_LAYOUT", "fr")
    monkeypatch.setenv("XKB_DEFAULT_VARIANT", "")
    exe = tmp_path / "The Technomancer" / "TheTechnomancer.exe"
    exe.parent.mkdir()
    fake.set("the-technomancer", "launch.exe", str(exe))
    api = Api(fake, memory_path=str(tmp_path / "memory.json"), power_root=FAKE)
    look = Look(api, "reprise")
    page = game_settings(look, "launch.exe")
    press()
    until(lambda: sheet_open(page, "pathSheet"))
    look.press(Qt.Key.Key_F)
    until(lambda: sheet_open(page, "textSheet") and page.findChild(QObject, "textSheet").property("browsable") is True, "Y on the folders: the keyboard sheet")
    press()
    look.press(Qt.Key.Key_Down, 4)
    press()
    look.press(Qt.Key.Key_Up, 4)
    press()
    press(Qt.Key.Key_F)
    until(
        lambda: fake.game("the-technomancer")["launch"]["exe"] == os.path.dirname(exe) + "a&",
        "the first letter key is A, and ⇧ on the number row types the layout's own level",
    )

    look.switch("switch2")
    look.open("pages/SettingsSearchPage.qml")
    settle(look.window)
    press()
    look.press(Qt.Key.Key_Down, 3)
    press()
    look.press(Qt.Key.Key_Up, 4)
    press()
    press()
    until(lambda: api.screens.search.query == "a&1", "the Switch's ⇧ types one key")
    look.close()
    api.shutdown()


@switch2
def test_the_switch2_forms_share_the_sidebar_and_y(look, api):
    def glyphs(page):
        return [h["glyph"] for h in read(page, "hints")]

    def sections(page):
        return [s["label"] for s in read(page, "sections")]

    warnings = record(look.engine.warnings)
    form = api.screens.runner
    page = look.open("pages/FormPage.qml", {"runner": "proton"})
    until(lambda: len(sections(page)) == 4)
    before = sections(page)
    assert form.showAdvanced is False
    look.press(Qt.Key.Key_F)
    until(lambda: form.showAdvanced is True)
    assert sections(page) == before, "Y: the sidebar stays"
    look.press(Qt.Key.Key_Right)
    look.press(Qt.Key.Key_Down, 3)
    row = until(lambda: (row := read(page, "currentRow")) and row["key"] == "gamescope" and row)
    assert row["origin"] == "default" and "X" in glyphs(page), "config.toml leaves gamescope to its default"
    look.press(Qt.Key.Key_Return)
    until(lambda: form.rows[row["form"]]["origin"] == "runner", "toggling the inherited switch sets it on the runner")
    look.press(Qt.Key.Key_I)
    until(lambda: form.rows[row["form"]]["origin"] == "default", "X clears it back")
    look.press(Qt.Key.Key_Escape, 2)
    page = look.open("pages/FormPage.qml", {"source": "gog"})
    until(lambda: len(sections(page)) == 3 and "Y" in glyphs(page))
    look.press(Qt.Key.Key_Escape)
    look.settings("launch")
    look.press(Qt.Key.Key_F)
    until(lambda: api.screens.launch.showAdvanced is True, "Y opens the Launch section's advanced rows")
    assert warnings == []


# The fixture's pad supply hangs off event30: the fake pad's node, so its glyph goes green while that pad is current.
def test_the_badge_tints_the_current_pad(api):
    from PySide6.QtGui import QColor

    from universe_ui.screens.controller import FakeWatcher

    look = Look(api, "reprise")
    controller = api.screens.controller
    controller.restart_ms = 0
    watcher = FakeWatcher("dualsense-edge")
    controller.start(watcher)
    badge = until(lambda: next((c for c in look.window.findChildren(QObject) if c.property("currentTint") is not None), None))

    def rows():
        return [c for c in badge.childItems() if c.property("low") is not None]

    until(lambda: {c.property("current") for c in rows()} == {True, False}, "the laptop and the pad")
    sources = {c.property("current"): c for c in rows()}
    assert sources[True].property("ink") == badge.property("currentTint") and sources[False].property("ink") == badge.property("tint")
    watcher.emit({"event": "gone", "id": "event30"})
    until(lambda: not any(c.property("current") for c in rows()), "no pad current")
    assert len(rows()) == 2, "the kernel still reads the pad's charge"
    pad = rows()[1]
    until(lambda: pad.property("ink") == QColor(badge.property("tint")), "no pad current, no green")
    look.close()


def test_the_sound_section_plays_through_the_output_picked(look, fake):
    def current():
        return next(o["id"] for o in fake.core.outputs_list if o["current"])

    def rows():
        content = read(page, "content") or []
        return content["rows"] if isinstance(content, dict) else content

    page = look.settings("sound")
    other = next(o["id"] for o in fake.core.outputs_list if not o["current"])
    until(lambda: any(r.get("output") == other for r in rows()))
    index = next(i for i, r in enumerate(rows()) if r.get("output") == other)
    invoke(page, "activate", index, rows()[index])
    until(lambda: current() == other, "the output picked plays")


def test_a_module_row_toggles_on_its_hinted_button(look, api, fake):
    glyph, key = ("Y", Qt.Key.Key_F) if not look.stacked else ("X", Qt.Key.Key_I)

    def hinted():
        hints = read(look.root if look.stacked else page, "hints")
        return any(h["glyph"] == glyph and not h.get("dim") for h in hints)

    def capture():
        return next(m for m in fake.modules() if m["id"] == "capture")["enabled"]

    page = look.settings("modules")
    if look.stacked:
        look.press(Qt.Key.Key_Right)
    until(lambda: capture() is True and hinted(), f"{glyph} is hinted on the running module under the cursor")
    look.press(key)
    until(lambda: capture() is False, f"{glyph} turns it off")
    look.press(key)
    until(lambda: capture() is True, "the cursor went with it to the Off card: the same button turns it back on")
    if not look.stacked:
        look.press(Qt.Key.Key_Left)
        until(lambda: "settingsSections" in focus_names(look.window), "Left from the cards goes back to the sections")


@reprise
def test_off_reads_as_off_and_only_what_cannot_be_used_is_dimmed(look, fake):
    def shown(page, key):
        return {read(r, "entry").get(key): r for r in descendant_rows(page)}

    def descendant_rows(page):
        return [r for r in descendants(page, "settingsRow") if r.isVisible()]

    def card(item):
        while item.objectName() != "settingsCard":
            item = item.parentItem()
        return item

    page = look.settings("sources")
    gog, epic = until(lambda: (rows := shown(page, "module")).get("epic") and (rows["gog"], rows["epic"]))
    for row, on in ((gog, True), (epic, False)):
        (switch,) = [t for t in descendants(row, "settingsToggle") if t.isVisible()]
        assert switch.property("on") is on, "each store's row shows its state as a switch"
    until(lambda: card(epic).property("opacity") == 1 and epic.property("opacity") == 1, "a store turned off is drawn whole, its switch saying off")

    page = look.settings("components")
    until(lambda: page.property("sectionId") == "runners")
    unavailable = until(lambda: [c for c in descendants(page, "settingsCard") if read(c, "group").get("unavailable")])
    until(lambda: all(c.property("opacity") < 1 for c in unavailable), "a runner with no build to get stays dimmed")

    fake.core._backups["the-technomancer"] = []
    data = look.open("pages/DataPage.qml", look.game("the-technomancer"))
    restore = until(lambda: shown(data, "key").get("restore"))
    until(lambda: restore.property("opacity") < 1, "a row that cannot be used now stays dimmed")


@pytest.fixture
def logind_reboots_only(fake):
    fake.core.power_list = ["reboot"]


@pytest.mark.parametrize("name", LOOKS)
def test_the_power_menu_holds_one_way_out_and_only_what_logind_would_do(universe_session, logind_reboots_only, api, name):
    until(lambda: api.system.actions)
    look = Look(api, name)
    keys = [i.get("action", i.get("act")) for i in call(look.root, "powerItems")]
    way_out = "logout" if universe_session else "quit"
    assert way_out in keys and "reboot" in keys and not {"suspend", "power_off"} & set(keys), keys
    assert ("quit" if universe_session else "logout") not in keys, "one way out of the launcher"
    look.close()


def test_a_runner_pages_builds_card_installs_after_asking(look, api, fake):
    components = api.screens.components
    components.load()
    until(lambda: not components.busy)
    page = look.open("pages/FormPage.qml", {"runner": "rpcs3"})
    form = api.screens.runner
    index = until(lambda: next((i for i, r in enumerate(form.rows) if r.get("component") == "rpcs3"), None), "the Builds card")
    assert sum(index in g["rows"] for g in form.groups) == 1, "the build row sits in one card"
    settle(look.window)
    finished = record(fake.jobFinished)
    invoke(page, "activate", index, form.rows[index])
    owner = page if look.name == "reprise" else look.root
    until(lambda: owner.findChild(QObject, "menu" if look.name == "reprise" else MENU[look.name]).property("open") is True, "A opens the build's options")
    look.press(Qt.Key.Key_Return)
    until(lambda: owner.findChild(QObject, "dialog").property("open") is True, "the install asks first: its size, the room left")
    assert components.job is None
    look.press(Qt.Key.Key_Return)
    until(lambda: components.job is not None and components.job["component"] == "rpcs3", "Install is the default")
    until(lambda: finished)
    until(lambda: not components.busy)
    until(lambda: not next(r for r in form.rows if r.get("component") == "rpcs3")["accent"], "in: nothing left to do")


def art_shown(item, game, slot):
    """A CrossfadeImage layer under `item` shows `game`'s `slot` art, decoded, whole and on screen."""
    for child in item.childItems():
        source = child.property("source") if child.property("ready") is not None else None
        if (
            source is not None
            and source.toString().split("?")[0].endswith(f"/{game}/media/{slot}.png")
            and child.property("ready")
            and child.property("opacity") == 1.0
            and child.isVisible()
        ):
            return True
        if art_shown(child, game, slot):
            return True
    return False


@reprise
def test_the_hero_shows_the_focused_game_s_background_on_home_and_on_its_page(look, api):
    root = look.root
    game = until(lambda: look.page("homePage").property("currentGame"))
    ident = game.property("id")
    until(lambda: art_shown(root, ident, "background"), "home's hero")
    invoke(root, "openDetail", game)
    until(lambda: root.findChild(QObject, "detailPage"))
    until(lambda: art_shown(root, ident, "background"), "the game page's hero")


def test_a_game_page_searches_the_web_where_the_session_opens_links_and_shows_a_qr_code_where_it_cannot(look, api, fake):
    page = look.game_page("mini-metro")
    assert "search" in look.game_actions(page)
    title = fake.core._game("mini-metro")["title"].replace(" ", "%20")
    fake.core._data["opener"] = "steam"
    look.search_on(page, "protondb")
    until(lambda: fake.core.opened_urls == [f"https://www.protondb.com/search?q={title}"], "the search handed to the session's opener")

    fake.core._data["opener"] = "none"
    look.search_on(page, "howlongtobeat")
    link = look.page("linkPage")
    assert link.findChild(QObject, "linkUrl").property("text") == f"https://howlongtobeat.com/?q={title}"
    assert len(api.screens.links.matrix(f"https://howlongtobeat.com/?q={title}")) > 0
    assert len(fake.core.opened_urls) == 1, "no opener, nothing opened"


UNSURE = {
    "status": "unknown",
    "reason": "no-baseline",
    "how": "manual",
    "markable": True,
    "channel": "pc",
    "installed": "1.0.3",
    "latest": "300",
    "latest_date": "2020-11-06",
}


def test_a_game_page_offers_the_stores_update_and_leaves_one_by_hand_to_the_updates_list(look, api, fake):
    fake.core._game("control")["version"] = {"status": "update", "reason": "not-owned", "how": "manual", "store": "gog", "store_id": "2049187585"}
    fake.core._game("the-technomancer")["version"] = dict(UNSURE)
    api.library.refresh("control")
    api.library.refresh("the-technomancer")
    offered, marks = {}, {}
    for ident in ("mini-metro", "dishonored", "control", "the-technomancer", "dead-cells"):
        page = look.game_page(ident)
        offered[ident] = {"update", "mark-current"} & set(look.game_actions(page))
        marks[ident] = look.update_mark(page)
    assert offered == {"mini-metro": {"update"}, "dishonored": set(), "control": set(), "the-technomancer": set(), "dead-cells": set()}, (
        "GOG refuses control; one updated by hand is marked current from the updates list"
    )
    if look.name != "ps5":
        assert marks == {"mini-metro": "update", "dishonored": "update", "control": "update", "the-technomancer": "", "dead-cells": ""}, (
            "one mark while upstream is ahead, none when it can't tell"
        )
    page = look.game_page("mini-metro")
    look.game_action(page, "update")
    until(lambda: (api.screens.sources.job or {}).get("game") == "1434554947", "Downloads' job updates it")
    until(lambda: "update" not in look.game_actions(page), "updated, it is current")


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_game_updates_lists_the_games_behind_and_behind_y_the_ones_to_confirm(look, api, fake):
    fake.core._game("the-technomancer")["version"] = dict(UNSURE)
    fake.core._game("dead-cells")["version"] = {"status": "current", "how": "manual", "installed": "3.4"}
    api.library.refresh("the-technomancer")
    api.library.refresh("dead-cells")
    facts = lambda ident: [f["key"] for f in read(look.game_page(ident).findChild(QObject, "stats"), "facts")]
    assert {"version", "upToDate"} & set(facts("the-technomancer")) == set(), "nothing said while it can't tell"
    assert "version" in facts("dishonored") and "upToDate" not in facts("dishonored")
    assert {"version", "upToDate"} <= set(facts("dead-cells"))

    settings = look.settings("launch")
    activate(settings, content_rows(settings), key="game_updates")
    page = look.page("formPage")
    form = api.screens.updates
    shown = lambda: [form.rows[i]["gameId"] for g in form.groups for i in g["rows"] if form.rows[i].get("gameId")]
    until(lambda: shown() == ["dishonored", "mini-metro"], "the games behind")
    look.press(Qt.Key.Key_F)
    until(lambda: "the-technomancer" in shown(), "Y shows the ones it can't tell")
    row = next(i for i, r in enumerate(form.rows) if r.get("gameId") == "the-technomancer")
    invoke(page, "activate", row, form.rows[row])
    dialog = page.findChild(QObject, "dialog")
    until(lambda: dialog.property("open") is True, "it asks before taking it as the latest")
    look.press(Qt.Key.Key_Return)
    until(lambda: fake.game("the-technomancer")["version"]["status"] == "current")
    until(lambda: "the-technomancer" not in shown(), "confirmed, it leaves the list")


@pytest.mark.parametrize("look", ["switch2", "ps5"], indirect=True)
def test_the_consoles_updates_list_the_games_updated_by_hand_and_behind_a_switch_the_ones_to_confirm(look, api, fake):
    fake.core._game("the-technomancer")["version"] = dict(UNSURE)
    api.library.refresh("the-technomancer")
    page = look.settings("updates")
    games = lambda: [r["gameId"] for r in content_rows(page) if r.get("gameId")]
    until(lambda: games() == ["dishonored"], "a store's own game is its row, not this list's")
    activate(page, content_rows(page), action="game-unsure")
    until(lambda: "the-technomancer" in games(), "the switch shows the ones it can't tell")
    activate(page, content_rows(page), gameId="the-technomancer")
    dialog = look.dialog()
    until(lambda: dialog.property("open") is True, "it asks before taking it as the latest")
    look.press(Qt.Key.Key_Return)
    until(lambda: fake.game("the-technomancer")["version"]["status"] == "current")
    until(lambda: "the-technomancer" not in games(), "confirmed, it leaves the list")


def test_a_fixture_game_whose_hash_starts_on_the_last_byte_still_gets_a_palette_in_range():
    from universe_ui.fixtures.art import _palette

    assert all(c.isValid() for c in _palette("game-434"))
