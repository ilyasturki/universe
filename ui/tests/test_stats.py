from datetime import datetime, time, timedelta

import pytest
from looks import FocusTrace, focus_names, read, settle
from PySide6.QtCore import Qt
from uitest import descendants, until

RECORDS = ["total", "sessions", "average", "longest", "first", "last"]


def played_today(fake, *games):
    # 06:00 starts the play day, so 07:00 onwards is always today's.
    day = (datetime.now() - timedelta(hours=6)).date()
    lines = fake._core._data.setdefault("sessions", {})
    for n, (game, minutes) in enumerate(games):
        start = datetime.combine(day, time(7 + n)).astimezone()
        end = start + timedelta(minutes=minutes)
        lines.setdefault(game, []).insert(
            0,
            {
                "session": start.strftime("%Y%m%d-%H%M%S"),
                "game": game,
                "started_at": start.isoformat(),
                "ended_at": end.isoformat(),
                "duration_s": minutes * 60,
                "source": "universe",
            },
        )


@pytest.fixture
def played(fake):
    played_today(fake, ("control", 95), ("the-technomancer", 40))


def ranked(page):
    return [g["id"] for g in read(page, "games")]


def traced(look, trace):
    settle(look.window)
    return trace.stop()


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_the_stats_tab_ranks_the_week_steps_periods_and_opens_a_games_records(look, played):
    look.home()
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_E, look.root.property("statsTab"))
    page = look.page("statsPage")
    until(lambda: "statsRanking" in focus_names(look.window), "the ranking takes the focus")
    assert not traced(look, trace).foreign("homePage", "libraryPage", "mediaPage", "statsPage", "tabKeyHold")
    assert read(page, "period") == "week" and ranked(page)[:2] == ["control", "the-technomancer"]
    week = read(page, "recap")

    look.press(Qt.Key.Key_PageDown)
    assert read(page, "recap")["start"] == week["start"], "nothing after this week"
    look.press(Qt.Key.Key_PageUp)
    assert read(page, "recap")["start"] == week["previous"] and read(page, "recap")["next"] == week["start"]
    look.press(Qt.Key.Key_PageDown)
    assert read(page, "recap")["start"] == week["start"]

    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_F)
    assert read(page, "period") == "month" and read(page, "recap")["period"] == "month"
    look.press(Qt.Key.Key_F, 2)
    assert read(page, "recap")["period"] == "all" and "the-technomancer" in ranked(page)
    look.press(Qt.Key.Key_F)
    assert read(page, "recap")["period"] == "week"
    assert not traced(look, trace).foreign("statsRanking")

    look.press(Qt.Key.Key_Down)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Return)
    until(lambda: "statsRecords" in focus_names(look.window), "A opens the records")
    assert read(page, "recordOpen") is True and read(page, "row")["id"] == "the-technomancer"
    assert [r["key"] for r in read(page, "records")] == RECORDS and read(page, "row")["record"]["sessions"] >= 5
    assert [h["glyph"] for h in read(page, "hints")] == ["B"]
    look.press(Qt.Key.Key_Escape)
    until(lambda: "statsRanking" in focus_names(look.window), "B gives the ranking the focus back")
    assert read(page, "recordOpen") is False and look.root.property("tabIndex") == look.root.property("statsTab")
    assert not traced(look, trace).foreign("statsRanking", "statsRecords")


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_the_stats_bars_arrive_at_their_final_height_and_the_tab_loads_once(look, fake, played, monkeypatch):
    look.home()
    frames, loads = [], []
    stats = fake._core.stats
    monkeypatch.setattr(fake._core, "stats", lambda *a, **k: loads.append(a) or stats(*a, **k))

    def drawn():
        # The tab's Loader is asynchronous: under load a frame shows the page half-built, its bars not yet bound.
        page = look.root.property("activePage")
        if page is None or page.objectName() != "statsPage":
            return
        chart = descendants(page, "statsChart")
        if chart:
            bars = descendants(chart[0], "statsBar")
            frames.append((chart[0].height(), [b.height() for b in bars]))

    look.window.frameSwapped.connect(drawn)
    look.press(Qt.Key.Key_E, look.root.property("statsTab"))
    look.page("statsPage")
    until(lambda: len(frames) > 1 and frames[-1][1], "the chart draws its bars")
    settle(look.window)
    look.window.frameSwapped.disconnect(drawn)
    shown = [f for f in frames if f[1]]
    assert shown, "no frame with bars"
    assert all(h <= chart for chart, heights in shown for h in heights), "a bar drawn taller than its chart"
    assert all(heights == shown[-1][1] for _, heights in shown), f"the bars animate to their height instead of arriving at it: {shown}"
    assert len(loads) == 1, "the tab loads its recap more than once on arrival"


@pytest.mark.parametrize("look", ["reprise", "switch2", "ps5"], indirect=True)
def test_a_hidden_game_ranks_with_its_cover_or_the_looks_placeholder(look, fake):
    # The fixture paints no art for its hidden game, so `control` is hidden to have one that has art.
    fake.set("control", "hidden", True)
    played_today(fake, ("cyberpunk-2077", 120), ("control", 60), ("the-technomancer", 30))
    until(lambda: look.api.allGames.byId("control") is None, "control leaves the library")
    if look.name == "reprise":
        look.home()
        look.press(Qt.Key.Key_E, look.root.property("statsTab"))
        page = look.page("statsPage")
    else:
        page = look.open("pages/UserPage.qml" if look.name == "switch2" else "pages/StatsPage.qml")
    until(lambda: ranked(page)[:3] == ["cyberpunk-2077", "control", "the-technomancer"], "the hidden games rank with the rest")
    rows = {r.property("game").property("id"): r.property("game") for r in descendants(look.window.contentItem(), "rankedGame") if r.property("game")}
    assert {"cyberpunk-2077", "control"} <= rows.keys(), "each hidden game's row resolves the game its cover is drawn from"
    assert not rows["control"].property("assets").property("boxFront").isEmpty()


@pytest.mark.parametrize("look", ["switch2"], indirect=True)
def test_a_ranked_game_without_art_keeps_its_title_inside_its_tile(look, fake):
    title = "Mount & Blade II: Bannerlord"
    fake.set("cyberpunk-2077", "hidden", True)
    fake.set("cyberpunk-2077", "title", title)
    played_today(fake, ("cyberpunk-2077", 120))
    page = look.open("pages/UserPage.qml")
    until(lambda: ranked(page)[:1] == ["cyberpunk-2077"], "the hidden game ranks first")
    row = next(r for r in descendants(look.window.contentItem(), "rankedGame") if r.property("game").property("id") == "cyberpunk-2077")
    label = descendants(row, "tileTitle")[0]
    tile = label.parentItem().parentItem()
    until(lambda: label.property("text") == title and label.property("visible"), "the placeholder draws the title")
    assert label.property("contentWidth") <= tile.property("width") and label.property("contentHeight") <= tile.property("height")


@pytest.mark.parametrize("look", ["switch2"], indirect=True)
def test_the_switch2_avatar_opens_play_activity_whose_tabs_step_periods_and_a_opens_play_records(look, played):
    root = look.root
    look.home()
    look.press(Qt.Key.Key_Up)
    until(lambda: "topBar" in focus_names(look.window), "Up from the row reaches the avatar")
    assert root.property("homeFocus") == "user" and [h["glyph"] for h in read(root, "hints")] == ["A"]
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Return)
    page = look.page("userPage")
    until(lambda: page.property("activeFocus"), "the user page takes the focus")
    assert not traced(look, trace).foreign("topBar", "userPage")
    assert read(page, "period") == "week" and ranked(page)[:2] == ["control", "the-technomancer"]
    assert [r["kind"] for r in read(page, "rows")][2] == "recent", "the recently played follow the ranking"
    week = read(page, "recap")

    look.press(Qt.Key.Key_PageUp)
    assert read(page, "recap")["start"] == week["previous"]
    look.press(Qt.Key.Key_PageDown, 2)
    assert read(page, "recap")["start"] == week["start"], "nothing after this week"
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_E)
    assert read(page, "period") == "month" and read(page, "recap")["period"] == "month"
    look.press(Qt.Key.Key_E, 3)
    assert read(page, "period") == "all" and "the-technomancer" in ranked(page)
    look.press(Qt.Key.Key_Q, 3)
    assert read(page, "period") == "week"
    assert not traced(look, trace).foreign("userPage")

    look.press(Qt.Key.Key_Down)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Return)
    records = look.page("playRecordsPage")
    until(lambda: records.property("activeFocus"), "A opens the game's records")
    assert read(records, "gameId") == "the-technomancer"
    assert [e["key"] for e in read(records, "entries")] == RECORDS
    look.press(Qt.Key.Key_Escape)
    until(lambda: look.page("userPage").property("activeFocus"), "B goes back to the user page")
    look.press(Qt.Key.Key_Escape)
    until(lambda: "topBar" in focus_names(look.window), "and B again lands on the avatar")
    assert not traced(look, trace).foreign("userPage", "playRecordsPage", "topBar")
    look.press(Qt.Key.Key_Down)
    until(lambda: root.property("homeFocus") == "home" and look.home().property("activeFocus"), "Down from the avatar goes back to the row")


@pytest.mark.parametrize("look", ["ps5"], indirect=True)
def test_the_ps5_week_widget_opens_play_time_on_the_seven_days_it_draws(look, played):
    home = look.home()
    look.press(Qt.Key.Key_Left)
    until(lambda: read(home, "gameEntries")[home.property("index")]["kind"] == "welcome", "Left reaches the Welcome tile")
    look.press(Qt.Key.Key_Down)
    hub = look.find("welcomeHub")
    until(lambda: home.property("zone") == "welcome" and hub.property("activeFocus"), "Down on the Welcome tile enters its hub")
    look.press(Qt.Key.Key_Right, 2)
    look.press(Qt.Key.Key_Down)
    assert hub.property("cell") == "time"
    drawn = read(hub, "weekRecap")
    assert drawn["period"] == "week" and len(drawn["buckets"]) == 7 and drawn["games"][0]["id"] == "control"
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Return)
    page = look.page("statsPage")
    until(lambda: page.property("activeFocus"), "A opens Play Time")
    assert not traced(look, trace).foreign("welcomeHub", "statsPage")
    recap = read(page, "recap")
    assert (recap["period"], recap["buckets"]) == ("week", drawn["buckets"]), "the page shows the days the widget drew"

    look.press(Qt.Key.Key_PageUp)
    assert read(page, "recap")["start"] == drawn["previous"]
    look.press(Qt.Key.Key_PageDown, 2)
    assert read(page, "recap")["start"] == drawn["start"], "nothing after this week"
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_E, 3)
    assert read(page, "period") == "all" and "the-technomancer" in ranked(page)
    look.press(Qt.Key.Key_Q, 3)
    assert read(page, "period") == "week"
    assert not traced(look, trace).foreign("statsPage")

    look.press(Qt.Key.Key_F1)
    menu = look.menu()
    until(lambda: menu.property("open") is True, "Options opens the menu")
    assert [i["act"] for i in read(menu, "items")] == ["month", "year", "all", "records", "previous"]
    look.press(Qt.Key.Key_Escape)
    until(lambda: menu.property("open") is False and page.property("activeFocus"))

    look.press(Qt.Key.Key_Down)
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_Return)
    records = look.page("playRecordsPage")
    until(lambda: records.property("activeFocus"), "A opens the game's records")
    assert read(records, "gameId") == "the-technomancer" and [e["key"] for e in read(records, "entries")] == RECORDS
    look.press(Qt.Key.Key_Escape)
    until(lambda: look.page("statsPage").property("activeFocus"), "B goes back to Play Time")
    look.press(Qt.Key.Key_Escape)
    until(lambda: hub.property("activeFocus") and hub.property("cell") == "time", "and B again to the hub's Play Time")
    assert not traced(look, trace).foreign("statsPage", "playRecordsPage", "welcomeHub")
