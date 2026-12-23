import contextlib
import json
import logging
import os
import subprocess
import threading
from pathlib import Path

import pytest
from PySide6.QtCore import QTimer
from uitest import record, until


def test_settings_merges_game_scope(fake):
    settings = fake.settings("the-technomancer")
    assert set(settings) == {"capture", "journal", "screenshot", "controls"}
    assert settings["journal"]["language"] == "fr"
    assert fake.settings("control")["capture"]["cursor"] is False
    assert fake.set("control", "tags", "a, b") is True
    assert fake.game("control")["tags"] == ["a", "b"]


def test_qml_asks_the_stats_of_a_period_with_or_without_a_game(fake):
    from PySide6.QtCore import QUrl
    from PySide6.QtQml import QQmlComponent, QQmlEngine

    engine = QQmlEngine()
    engine.rootContext().setContextProperty("core", fake)
    component = QQmlComponent(engine)
    calls = 'core.stats("all"), core.stats("week", "2026-09-07"), core.stats("week", "2026-09-07", "the-technomancer"), core.stats("day")'
    component.setData(f"import QtQuick\nQtObject {{ property var out: [{calls}] }}\n".encode(), QUrl("file:///stats.qml"))
    obj = component.create()
    assert obj is not None, [e.toString() for e in component.errors()]
    every, week, one, refused = obj.property("out").toVariant()
    assert (every["period"], week["start"], one["games"][0]["id"]) == ("all", "2026-09-07", "the-technomancer")
    assert {g["id"] for g in week["games"]} >= {"the-technomancer"} and refused == {}


def test_a_session_end_tells_once_about_an_enabled_module_the_core_skipped(fake, monkeypatch):
    from universe_ui import universe_client

    monkeypatch.setattr(universe_client, "SKIPPED_NOTICE_MS", 100)
    next(m for m in fake.core._data["modules"] if m["id"] == "capture").update(available=False, missing=["gsr-cli"])
    notices, ended = record(fake.notice), record(fake.sessionEnded)
    fake.launch("control", "DP-1")
    until(lambda: fake.currentSession)
    fake.core.end_session()
    until(lambda: ended)
    assert notices == [], "after the session toast, not over it"
    assert len(until(lambda: notices)) == 1 and "gsr-cli" in notices[0][0], "one notice, naming what is missing"
    fake.launch("control", "DP-1")
    until(lambda: fake.currentSession)
    fake.core.end_session()
    until(lambda: len(ended) == 2)
    told = []
    QTimer.singleShot(universe_client.SKIPPED_NOTICE_MS, lambda: told.append(len(notices)))
    assert until(lambda: told) == [1], "said once per run"


def test_launch_writes_the_marker_and_the_end_comes_from_the_state_watch(fake):
    core = fake.core
    started, launched, ended = record(fake.sessionStarted), record(fake.launched), record(fake.sessionEnded)
    current = record(fake.currentSessionChanged)
    assert fake.currentSession is None
    fake.launch("control", "DP-1")
    until(lambda: launched)
    marker = json.loads((core._root / "state" / "current-session.json").read_text())
    assert marker["id"] == "control" and marker["screen"] == "DP-1" and marker["session_id"] == launched[0][0]
    assert fake.currentSession["id"] == "control" and fake.currentSession["screen"] == "DP-1"
    assert started == [(launched[0][0], "control")] and len(current) == 1

    busy = record(fake.launchFailed)
    shown = record(fake.sessionShown)
    fake.launch("mini-metro", "DP-1")
    until(lambda: busy)
    assert busy[0][0] == "mini-metro" and "running" in busy[0][1]
    assert until(lambda: shown) == [(launched[0][0], True)]

    # The game quits: the session line lands, then the marker goes.
    fake.core.end_session()
    until(lambda: ended)
    assert ended == [(launched[0][0], "control", ended[0][2], "quit")] and ended[0][2] >= 1
    assert fake.currentSession is None and len(current) == 2
    assert not (core._root / "state" / "current-session.json").exists()
    line = json.loads((core._root / "data" / "games" / "control" / "sessions.jsonl").read_text().splitlines()[-1])
    assert line["session"] == launched[0][0] and line["duration_s"] == ended[0][2]
    assert fake.game("control")["stats"]["play_count"] == 9
    assert [e["state"] for e in fake.journal("control")][:1] == ["pending"]


def test_the_window_wait_holds_while_the_session_lives(fake):
    fake.core.window_misses = 2
    shown, launched = record(fake.sessionShown), record(fake.launched)
    fake.launch("control", "DP-1")
    until(lambda: launched)
    until(lambda: shown)
    assert shown == [(launched[0][0], True)] and fake.core.window_misses == 0


def test_a_question_is_told_event_by_event_and_a_new_one_calls_it_off(fake):
    events, ends = record(fake.askEvent), ("done", "error")

    def ask(*args):
        events.clear()
        fake.ask("control", *args)
        until(lambda: events and events[-1][0]["event"] in ends)

    assert fake.askReady() == {"on": False, "available": True, "module": "assistant"}
    ask("Where am I?")
    assert [e["kind"] for (e,) in events] == ["off"]

    fake.core.enable_module("assistant", True)
    assert fake.askReady()["on"]
    fake.launch("control", "")
    until(lambda: fake.currentSession)
    pictures = []
    fake.prepareAsk("control", pictures.append)
    until(lambda: pictures)
    assert fake.dropAsk() and not fake.dropAsk()
    ask("search the blue ones", "/a/picture.png")
    kinds = [e["event"] for (e,) in events]
    assert kinds[0] == "start" and {"status", "delta"} <= set(kinds) and kinds[-2:] == ["sources", "done"]
    assert "".join(e.get("text", "") for (e,) in events[:-1]) == events[-1][0]["text"]
    assert fake.core.asking.asked[-1] == ("search the blue ones", "/a/picture.png")
    assert [(t["question"], bool(t["sources"])) for t in fake.askHistory("control")] == [("search the blue ones", True)]

    ask("offline please", "")
    assert events[-1][0]["kind"] == "network" and len(fake.askHistory("control")) == 1

    events.clear()
    fake.ask("control", "slow one", "")
    until(lambda: events)
    ask("short one", "")
    assert [e["event"] for (e,) in events].count("start") == 1 and events[-1][0]["event"] == "done"
    events.clear()
    fake.ask("control", "slow one", "")
    until(lambda: events)
    assert fake.cancelAsk() is True
    until(lambda: events[-1][0]["event"] == "error")
    assert events[-1][0]["kind"] == "cancelled" and fake.cancelAsk() is False


def test_a_spoken_question_is_told_to_its_end_after_the_model_is_fetched(fake, monkeypatch):
    events, jobs = record(fake.listenEvent), record(fake.jobFinished)

    def last():
        return events[-1][0] if events else {}

    fake.listen()
    until(lambda: last().get("event") == "error")
    assert last()["kind"] == "no_model" and fake.listenReady()["size"] > 0
    fake.listenInstall()
    until(lambda: jobs)
    ready = fake.listenReady()
    assert jobs[-1][1] and ready["ready"] and ready["size"] == 0 and not ready["missing"]

    events.clear()
    fake.listen()
    until(lambda: any(e["event"] == "level" for (e,) in events))
    assert fake.stopListening() is True
    until(lambda: last()["event"] == "done")
    assert events[0][0]["event"] == "listening" and last()["text"]

    events.clear()
    fake.listen()
    fake.stopListening()
    until(lambda: last().get("event") == "done")

    events.clear()
    fake.listen()
    until(lambda: events)
    assert fake.cancelListening() is True
    until(lambda: last()["event"] == "error")
    assert last()["kind"] == "cancelled" and fake.cancelListening() is False

    events.clear()
    late, listen = threading.Event(), fake.core.listen
    monkeypatch.setattr(fake.core, "listen", lambda *args: late.wait(5) and listen(*args))
    fake.listen()
    fake.cancelListening()
    late.set()
    until(lambda: last().get("event") == "error")
    assert last()["kind"] == "cancelled", "called off before the core had the call"


def test_a_stop_ends_the_session_now(fake):
    launched, ended = record(fake.launched), record(fake.sessionEnded)
    fake.launch("control", "")
    until(lambda: launched)
    fake.stop("")
    args = until(lambda: ended)[0]
    assert args[1] == "control" and args[3] == "stopped", "a stop is not a crash"
    assert fake.currentSession is None


def test_files_written_by_others_reach_the_screens(fake, monkeypatch):
    core = fake.core
    changed, media, written, filed = record(fake.libraryChanged), record(fake.mediaChanged), record(fake.entryWritten), record(fake.recordingFiled)
    readers, reload_game = set(), core.reload_game
    monkeypatch.setattr(core, "reload_game", lambda ident: (readers.add(threading.current_thread()), reload_game(ident))[1])
    games = core._root / "data" / "games"
    (games / "control" / "media" / "extra.png").write_bytes(b"")
    until(lambda: changed)
    assert changed == [(["control"],)] and written == [("", "control")] and filed == [("", "control", "")]
    assert media == [], "a file under media/ is a library change; mediaChanged follows the client's own picks"

    changed.clear()
    (games / "control" / "journal" / "20260914-120000.json").write_text('{"session": "20260914-120000", "game": "control"}')
    until(lambda: changed)
    assert changed == [(["control"],)]

    changed.clear()
    (games / "the-technomancer" / "screenshots" / "20260914-120500.png").write_bytes(b"")
    assert until(lambda: changed) == [(["the-technomancer"],)], "a shot taken in-game lands in screenshots/"
    assert readers and threading.main_thread() not in readers, "read again without holding the interface up"

    assert fake.mediaSetSlot("control", "banner", fake.game("control")["media"]["logo"])
    assert media == [("control",)]
    assert fake.game("control")["media"]["banner"].startswith(str(core._root / "data" / "games" / "control" / "media" / "picked"))
    assert fake.mediaUnset("control", "banner") is True and fake.mediaUnset("control", "banner") is False
    assert media == [("control",), ("control",)]


def test_install_job_reports_progress(fake):
    steps, finished = record(fake.progress), record(fake.jobFinished)
    job = fake.install("gog", "1207658930")
    assert job.startswith("job-")
    assert fake.jobs()[0]["id"] == job and fake.jobs()[0]["finished"] is False
    args = until(lambda: finished)[0]
    assert args[0] == job and args[1] is True
    mine = [s for s in steps if s[0] == job]
    assert mine and mine[-1][1:3] == (50000000000, 50000000000), "progress is in bytes of the install"
    assert next(g for g in fake.sourceLibrary("gog", False) if g["id"] == "1207658930")["installed"] is True


def test_cancel_reaches_the_running_install_only(fake):
    assert fake.cancel("job-none") is False
    steps, finished = record(fake.progress), record(fake.jobFinished)
    job = fake.install("gog", "1207658930")
    until(lambda: steps)
    assert fake.cancel(job) is True
    args = until(lambda: finished)[0]
    assert args[0] == job and args[1] is False and "143" in args[2]
    assert fake.jobs()[0]["cancelled"] is True
    assert fake.cancel(job) is False, "finished"
    row = next(g for g in fake.sourceLibrary("gog", False) if g["id"] == "1207658930")
    assert row["installed"] is False and row["partial_bytes"] > 0


def test_update_everything_leaves_the_running_game_pending_and_names_it(fake):
    fake.core.launch("mini-metro", "")
    finished = record(fake.jobFinished)
    job = fake.update("gog", "")
    assert until(lambda: finished)[0][:2] == (job, True)
    assert fake.jobResult(job)["busy"] == ["mini-metro"]
    assert any(u["id"] == "1434554947" for u in fake.core.updates()), "its update still waits"


def test_a_failing_job_reports_its_end(fake):
    def broken(source, game_id, progress=None):
        raise RuntimeError("offline")

    fake.core.install = broken
    finished = record(fake.jobFinished)
    job = fake.install("gog", "1")
    assert until(lambda: finished) == [(job, False, "offline")]
    assert fake.jobResult(job) is None, "a failure has no result"


def test_a_quit_leaves_no_working_thread_complaining(app, xdg, fixture_art, rendered_looks, tmp_path, monkeypatch, caplog):
    import shiboken6
    from PySide6.QtQuick import QQuickWindow

    from universe_ui.api import Api
    from universe_ui.fake_core import FIXTURE, FakeCore
    from universe_ui.screens import search
    from universe_ui.universe_client import CoreClient

    api = Api(CoreClient(FakeCore(FIXTURE, tmp_path / "core")), memory_path=str(tmp_path / "memory.json"))
    window = QQuickWindow()
    api.attachWindow(window)
    reading, quit = threading.Event(), threading.Event()
    build_game = search.build_game

    def slow_game(*args):
        reading.set()
        quit.wait(5)
        return build_game(*args)

    raised = []
    monkeypatch.setattr(search, "build_game", slow_game)
    monkeypatch.setattr(threading, "excepthook", raised.append)
    before = set(threading.enumerate())
    client = api._client
    api.screens.search.load()
    client._job("install", "gog:1", lambda progress: quit.wait(5))
    assert reading.wait(5)
    working = set(threading.enumerate()) - before
    shiboken6.delete(window)
    api.shutdown()
    shiboken6.delete(client)
    quit.set()
    for thread in working:
        thread.join(5)
    assert [str(r.exc_value) for r in raised] == []
    assert [r.getMessage() for r in caplog.records if r.levelno >= logging.ERROR] == []


def test_the_client_writes_and_watches_through_the_real_core(app):
    universe_core = pytest.importorskip("universe_core")
    from universe_ui.universe_client import CoreClient

    core = universe_core.Core()
    games = Path(core.data_home()) / "games"
    (games / "sample").mkdir(parents=True, exist_ok=True)
    (games / "sample" / "game.toml").write_text('schema = 1\nid = "sample"\ntitle = "Sample"\n')
    core.reload_game("sample")
    watches = inotify_instances()
    client = CoreClient(core)
    assert [g["id"] for g in client.list()] == ["sample"]
    assert client.currentSession is None

    seen = record(client.error)
    assert client.game("nope") == {} and seen == [("NotFound", "nope")]
    assert client.set("sample", "favorite", "true") and client.game("sample")["favorite"] is True

    written = record(client.entryWritten)
    (games / "sample" / "journal").mkdir()
    until(lambda: written)
    written.clear()
    (games / "sample" / "journal" / "20260911-120000.json").write_text(
        '{"session": "20260911-120000", "game": "sample", "written_at": "2026-09-11T12:10:00+02:00", "lang": "en",'
        ' "title": "First", "provider": "stub", "paragraphs": ["p"], "next_up": "", "images": []}'
    )
    until(lambda: written)
    assert written == [("", "sample")]
    assert [e["title"] for e in client.journal("sample")] == ["First"]
    (games / "sample" / "sessions.jsonl").write_text(
        '{"session": "20260913-120000", "game": "sample", "started_at": "2026-09-13T12:00:00+02:00",'
        ' "ended_at": "2026-09-13T13:00:00+02:00", "duration_s": 3600, "source": "universe", "exit": 0,'
        ' "recording": "' + str(games.parent / "gone.mkv") + '"}\n'
    )
    core.reload_game("sample")
    assert [r["session"] for r in client.recordings("sample")] == ["20260913-120000"]
    assert client.removeRecording("sample", "20260913-120000") is True
    assert client.recordings("sample") == [] and client.game("sample")["stats"]["hours"] == 1.0

    runners = client.runners()
    assert client.setRunnerSetting("dolphin", "batch", "false") and client.runners() != runners
    rom = games.parent / "F-Zero GX.iso"
    rom.write_bytes(b"")
    ident = client.addGame("yuzu", str(rom), "")
    assert ident == "f-zero-gx" and client.game(ident)["effective"]["runner"] == "eden"
    assert client.addGame("dolphin", str(rom), "F-Zero GX") == "" and seen[-1][0] == "Invalid"
    assert client.controllerSetButton("dualsense-edge", "south", "[]") and client.controllerSetButton("dualsense-edge", "south", "null")
    client.shutdown()
    assert inotify_instances() == watches, "the client's watch closes with it"


def inotify_instances():
    links = []
    for fd in Path("/proc/self/fd").iterdir():
        with contextlib.suppress(OSError):
            links.append(os.readlink(fd))
    return links.count("anon_inode:inotify")


def test_a_scan_job_hands_its_games_over_and_their_art_comes_next(fake):
    fake.core.scan = lambda source, progress=None: ["dead-cells", "control"]
    fetched = []
    fake.core.media_refresh_many = lambda ids, force, progress=None: (fetched.append(list(ids)), (0, len(ids)))[1]
    finished = record(fake.jobFinished)
    job = fake.scan("gog")
    until(lambda: finished)
    assert fake.jobResult(job) == ["dead-cells", "control"] and fake.jobs()[0]["result"] == ["dead-cells", "control"]
    until(lambda: fetched == [["dead-cells", "control"]], "the games the scan brought get their art as a media job")
    assert [j["kind"] for j in fake.jobs()] == ["scan", "media"]


def test_the_games_no_refresh_reached_get_their_art_as_a_media_job_once(fake):
    finished = record(fake.jobFinished)
    job = fake.fetchUnfetched()
    assert job and [(j["kind"], j["target"]) for j in fake.jobs()] == [("media", "")]
    until(lambda: finished)
    assert fake.fetchUnfetched() == "", "a game refreshed once is not asked again"


def test_an_install_that_lands_a_game_fetches_its_art(fake):
    fake.core.install = lambda source, game_id, progress=None: "dead-cells"
    fetched = []
    fake.core.media_refresh_many = lambda ids, force, progress=None: (fetched.append(list(ids)), (0, len(ids)))[1]
    fake.install("gog", "1207658930")
    until(lambda: fetched == [["dead-cells"]], "the installed game's art comes next")


@pytest.mark.parametrize("words", ["lua", "hyprlang"])
def test_a_launch_speaks_the_words_either_hyprland_takes(words, user_systemd, tmp_path, monkeypatch):
    universe_core = pytest.importorskip("universe_core")
    taken = {
        "lua": [
            "eval hl.config({cursor={inactive_timeout=5}})",
            'dispatch hl.dsp.focus({window="address:0xa1"})',
            'dispatch hl.dsp.window.fullscreen({window="address:0xa1", mode="fullscreen", action="set"})',
            "eval hl.config({cursor={inactive_timeout=0}})",
        ],
        "hyprlang": ["keyword cursor:inactive_timeout 5", "dispatch focuswindow address:0xa1", "dispatch fullscreen 0", "keyword cursor:inactive_timeout 0"],
    }[words]
    # The window raised is behind a full-screen one, which Hyprland's focus would leave tiled beside it.
    clients = json.dumps(
        [
            {"address": "0xa1", "pid": 4242, "mapped": True, "hidden": False, "at": [0, 0], "size": [800, 600], "fullscreen": 0, "workspace": {"id": 1}},
            {"address": "0xb2", "pid": 1, "mapped": True, "hidden": False, "at": [0, 0], "size": [1920, 1080], "fullscreen": 2, "workspace": {"id": 1}},
        ]
    )
    (tmp_path / "hyprctl").write_text(
        f'#!/bin/sh\necho "$*" >> \'{tmp_path}/calls\'\ncase "$*" in\n'
        f"'-j clients') echo '{clients}' ;;\n'-j activewindow') echo '{{\"fullscreen\":0}}' ;;\n*getoption*) echo '{{\"float\":0.0}}' ;;\n"
        + "".join(f"'{t}') echo ok ;;\n" for t in taken)
        + "*) echo 'unknown request' ;;\nesac\n"
    )
    (tmp_path / "hyprctl").chmod(0o755)
    game = tmp_path / "sleeper"
    game.write_text("#!/bin/sh\nexec sleep 600\n")
    game.chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}{os.pathsep}{os.environ['PATH']}")
    for home in ("config", "data", "state"):
        monkeypatch.setenv(f"UNIVERSE_{home.upper()}_HOME", str(tmp_path / home))
    (tmp_path / "config").mkdir()
    (tmp_path / "config" / "config.toml").write_text('schema = 1\n[desktop]\nprofile = "hyprland"\nkeep_awake = false\n[launch]\ngamescope = false\n')
    monkeypatch.delenv("DISPLAY", raising=False)
    monkeypatch.delenv("WAYLAND_DISPLAY", raising=False)
    core = universe_core.Core()
    session = core.launch(core.add_game({"runner": "linux", "exe": str(game), "title": "Sleeper"}), "")
    core.focus_pid(4242)
    core.stop(session)
    said = lambda: [line for line in (tmp_path / "calls").read_text().splitlines() if line in taken]
    until(lambda: taken[-1] in said(), "the session's end puts the cursor back")
    assert said() == taken


def test_kwin_rereads_the_cursor_delay_before_hiding(user_systemd, tmp_path, monkeypatch):
    universe_core = pytest.importorskip("universe_core")
    import dbus
    import dbusmock
    from dbusmock import BusType, SpawnedMock

    for tool in ("kreadconfig6", "kwriteconfig6"):
        (tmp_path / tool).write_text("#!/bin/sh\n")
        (tmp_path / tool).chmod(0o755)
    game = tmp_path / "sleeper"
    game.write_text("#!/bin/sh\nexec sleep 600\n")
    game.chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}{os.pathsep}{os.environ['PATH']}")
    for home in ("config", "data", "state"):
        monkeypatch.setenv(f"UNIVERSE_{home.upper()}_HOME", str(tmp_path / home))
    (tmp_path / "config").mkdir()
    (tmp_path / "config" / "config.toml").write_text('schema = 1\n[desktop]\nprofile = "kde"\nkeep_awake = false\n[launch]\ngamescope = false\n')
    monkeypatch.delenv("DISPLAY", raising=False)
    monkeypatch.delenv("WAYLAND_DISPLAY", raising=False)
    with SpawnedMock.spawn_for_name("org.kde.KWin", "/Effects", "org.kde.kwin.Effects", BusType.SESSION) as kwin:
        mock = dbus.Interface(kwin.obj, dbusmock.MOCK_IFACE)
        mock.AddProperty("org.kde.kwin.Effects", "listOfEffects", dbus.Array(["hidecursor"], signature="s"))
        for name, out, code in (
            ("isEffectLoaded", "b", "ret = False"),
            ("loadEffect", "b", "ret = True"),
            ("reconfigureEffect", "", ""),
            ("unloadEffect", "", ""),
        ):
            mock.AddMethod("org.kde.kwin.Effects", name, "s", out, code)
        core = universe_core.Core()
        session = core.launch(core.add_game({"runner": "linux", "exe": str(game), "title": "Sleeper"}), "")
        core.stop(session)
        effects = lambda: [str(call[1]) for call in mock.GetCalls() if str(call[1]).endswith("Effect")]
        until(lambda: "unloadEffect" in effects(), "the session's end puts the cursor back")
        assert effects() == ["loadEffect", "reconfigureEffect", "unloadEffect"]


@pytest.mark.parametrize(
    ("daemon", "full", "drawn_by"), [("mako", 2, "hyprland"), ("mako", 0, "daemon"), ("dunst", 2, "daemon"), ("", 0, "hyprland"), ("", 0, "hyprlang")]
)
def test_hyprland_says_the_level_where_a_notification_would_not_show(daemon, full, drawn_by, tmp_path, monkeypatch):
    import dbus
    import dbusmock
    from dbusmock import BusType, PrivateDBus, SpawnedMock

    evals = "echo 'eval is only supported with the lua config manager'" if drawn_by == "hyprlang" else "echo ok"
    (tmp_path / "hyprctl").write_text(
        f'#!/bin/sh\necho "$*" >> \'{tmp_path}/calls\'\ncase "$*" in *activewindow*) echo \'{{"fullscreen":{full}}}\' ;; eval*) {evals} ;; *) echo ok ;; esac\n'
    )
    (tmp_path / "hyprctl").chmod(0o755)
    (tmp_path / "config.toml").write_text('schema = 1\n[desktop]\nprofile = "hyprland"\n')
    monkeypatch.setenv("PATH", f"{tmp_path}{os.pathsep}{os.environ['PATH']}")
    monkeypatch.setenv("UNIVERSE_CONFIG_HOME", str(tmp_path))
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(tmp_path))
    monkeypatch.delenv("DBUS_SESSION_BUS_ADDRESS", raising=False)
    notified = []
    with PrivateDBus(BusType.SESSION) as bus:
        monkeypatch.setenv("DBUS_SESSION_BUS_ADDRESS", bus.address)

        def osd():
            subprocess.run([os.environ["UNIVERSE_BIN"], "osd", "audio-volume-high", "Line Out", "--level", "0.36"], check=True)

        if daemon:
            with SpawnedMock.spawn_for_name(
                "org.freedesktop.Notifications", "/org/freedesktop/Notifications", "org.freedesktop.Notifications", BusType.SESSION
            ) as mock:
                methods = dbus.Interface(mock.obj, dbusmock.MOCK_IFACE)
                methods.AddMethod("org.freedesktop.Notifications", "GetServerInformation", "", "ssss", f"ret = ('{daemon}', '', '', '')")
                methods.AddMethod("org.freedesktop.Notifications", "Notify", "susssasa{sv}i", "u", "ret = 7")
                osd()
                notified = [call for call in methods.GetCalls() if str(call[1]) == "Notify"]
        else:
            osd()
    said = (tmp_path / "calls").read_text() if (tmp_path / "calls").exists() else ""
    assert bool(notified) is (drawn_by == "daemon")
    assert ('hl.notification.create({text="Line Out 36%"' in said) is (drawn_by != "daemon")
    assert ("notify -1 1500 0 fontsize:24 Line Out 36%" in said) is (drawn_by == "hyprlang")
    assert "dismissnotify" not in said, "it would clear every program's notices"
