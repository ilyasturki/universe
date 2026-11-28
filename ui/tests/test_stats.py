from datetime import datetime, time, timedelta

import pytest
from looks import FocusTrace, focus_names, read
from PySide6.QtCore import Qt
from uitest import until

RECORDS = ["total", "sessions", "average", "longest", "first", "last"]


def played_today(fake, *games):
    """A session of each of `games` on today's play day, the day that runs from 06:00, at 07:00 then an hour apart."""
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


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_the_stats_tab_ranks_the_week_steps_periods_and_opens_a_games_records(look, played):
    look.home()
    trace = FocusTrace(look.window)
    look.press(Qt.Key.Key_E, look.root.property("statsTab"))
    page = look.page("statsPage")
    until(lambda: "statsRanking" in focus_names(look.window), "the ranking takes the focus")
    assert not trace.stop().foreign("homePage", "libraryPage", "mediaPage", "statsPage", "tabKeyHold")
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
    assert not trace.stop().foreign("statsRanking")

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
    assert not trace.stop().foreign("statsRanking", "statsRecords")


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
    assert not trace.stop().foreign("topBar", "userPage")
    assert read(page, "period") == "week" and ranked(page)[:2] == ["control", "the-technomancer"]
    assert [r["kind"] for r in read(page, "rows")][2] == "recent", "the recently played follow the ranking"
    week = read(page, "recap")

    look.press(Qt.Key.Key_PageUp)
    assert read(page, "recap")["start"] == week["previous"]
    look.press(Qt.Key.Key_PageDown, 2)
    assert read(page, "recap")["start"] == week["start"], "nothing after this week"
    look.press(Qt.Key.Key_E)
    assert read(page, "period") == "month" and read(page, "recap")["period"] == "month"
    look.press(Qt.Key.Key_E, 3)
    assert read(page, "period") == "all" and "the-technomancer" in ranked(page)
    look.press(Qt.Key.Key_Q, 3)
    assert read(page, "period") == "week"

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
    assert not trace.stop().foreign("userPage", "playRecordsPage", "topBar")
    look.press(Qt.Key.Key_Down)
    until(lambda: root.property("homeFocus") == "home" and look.home().property("activeFocus"), "Down from the avatar goes back to the row")


@pytest.mark.parametrize("look", ["ps5"], indirect=True)
def test_the_ps5_week_widget_opens_play_time_on_the_seven_days_it_draws(look, played):
    root = look.root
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
    assert not trace.stop().foreign("welcomeHub", "statsPage")
    recap = read(page, "recap")
    assert (recap["period"], recap["buckets"]) == ("week", drawn["buckets"]), "the page shows the days the widget drew"

    look.press(Qt.Key.Key_PageUp)
    assert read(page, "recap")["start"] == drawn["previous"]
    look.press(Qt.Key.Key_PageDown, 2)
    assert read(page, "recap")["start"] == drawn["start"], "nothing after this week"
    look.press(Qt.Key.Key_E, 3)
    assert read(page, "period") == "all" and "the-technomancer" in ranked(page)
    look.press(Qt.Key.Key_Q, 3)
    assert read(page, "period") == "week"

    look.press(Qt.Key.Key_Down)
    look.press(Qt.Key.Key_Return)
    records = look.page("playRecordsPage")
    until(lambda: records.property("activeFocus"), "A opens the game's records")
    assert read(records, "gameId") == "the-technomancer" and [e["key"] for e in read(records, "entries")] == RECORDS
    look.press(Qt.Key.Key_Escape)
    until(lambda: look.page("statsPage").property("activeFocus"), "B goes back to Play Time")
    assert root.property("topPage").objectName() == "statsPage"
