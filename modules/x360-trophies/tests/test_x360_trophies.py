import json
import os
import shutil
import struct
import subprocess
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

LIST = Path(__file__).resolve().parents[1] / "bin" / "list"
FIXTURES = Path(__file__).parent / "fixtures"
EARNED = datetime(2026, 10, 3, 21, 14, 5, tzinfo=UTC)
CLI = os.environ.get("UNIVERSE_BIN", "")


def hook(env, **launch):
    exe = env["GAME_EXE"]
    game = {"launch": {"exe": exe, **launch.pop("launch", {})}, **launch}
    env = {**env, "UNIVERSE_GAME_JSON": json.dumps(game)}
    out = subprocess.run([str(LIST)], env=env, capture_output=True, text=True, check=True).stdout
    return [json.loads(line) for line in out.splitlines()]


def core(env, tmp_path):
    env = {
        **env,
        "UNIVERSE_MODULES_PATH": str(LIST.parents[2]),
        "UNIVERSE_SOURCES_PATH": str(tmp_path / "sources"),
        "UNIVERSE_BIN": CLI,
        **{f"UNIVERSE_{part}_HOME": str(tmp_path / part.lower()) for part in ("DATA", "CONFIG", "STATE", "CACHE")},
    }
    for var in ("GAME_EXE", "MODULE_DATA_DIR"):
        env.pop(var)

    def universe(*args):
        out = subprocess.run([CLI, "--json", *args], env=env, capture_output=True, text=True, check=False)
        assert out.returncode == 0, f"universe {' '.join(args)}: {out.stderr}"
        return json.loads(out.stdout)

    return universe


TITLE = 0x4D5307E6


def xex():
    info = 0x20
    return (b"XEX2" + bytes(16) + struct.pack(">III", 1, 0x00040006, info)).ljust(info + 0x0C, b"\0") + struct.pack(">I", TITLE)


def iso(partition=0xFB20):
    """A GDFX image holding default.xex: the volume at sector 32, its root directory, then the file."""
    body = xex()
    entry = struct.pack("<HHIIBB", 0, 0, 34, len(body), 0, 11) + b"default.xex"
    image = bytearray(partition + 35 * 2048)
    volume = b"MICROSOFT*XBOX*MEDIA" + struct.pack("<II", 33, len(entry))
    for sector, data in ((32, volume), (33, entry), (34, body)):
        at = partition + sector * 2048
        image[at : at + len(data)] = data
    return bytes(image)


@pytest.fixture
def rig(tmp_path):
    xenia = tmp_path / "xenia"
    profile = xenia / "content" / "E000000000000001"
    gpds = profile / "FFFE07D1" / "00010000" / profile.name
    gpds.mkdir(parents=True)
    for f in FIXTURES.glob("*.gpd"):
        shutil.copy(f, gpds)
    (xenia / "xenia_canary.exe").touch()
    game = tmp_path / "game.xex"
    game.write_bytes(xex())
    env = {**os.environ, "HOME": str(tmp_path / "home"), "XDG_DATA_HOME": str(tmp_path / "xdg-data")}
    env.update(MODULE_DATA_DIR=str(tmp_path / "data"), GAME_EXE=str(game))
    windows = {"runner_path": str(xenia / "xenia_canary.exe")}
    return env, windows, xenia


def test_the_achievements_xenia_wrote_come_with_unlock_time_and_cached_icons(rig, tmp_path):
    env, windows, _ = rig
    items = hook(env, effective=windows)
    assert [i["key"] for i in items] == ["1", "2", "3"]
    assert [i["unlocked_at"] for i in items] == [EARNED.isoformat(), "", ""]
    assert [i["hidden"] for i in items] == [False, True, False]
    assert [i["description"] for i in items] == ["You started the game.", "Find it.", "Do it."]
    assert {i["grade"] for i in items} == {None}
    icon = Path(items[0]["icon"].removeprefix("file://"))
    assert tmp_path / "data" in icon.parents and icon.read_bytes().endswith(b"icon101")


def test_a_disc_image_names_its_title_and_the_native_build_keeps_its_own_folder(rig, tmp_path):
    env, windows, xenia = rig
    (tmp_path / "game.iso").write_bytes(iso())
    env["GAME_EXE"] = str(tmp_path / "game.iso")
    assert len(hook(env, effective=windows)) == 3
    native = {"runner_path": str(tmp_path / "bin" / "xenia_canary")}
    assert hook(env, effective=native) == []
    (tmp_path / "xdg-data").mkdir()
    shutil.move(xenia, tmp_path / "xdg-data" / "Xenia")
    assert len(hook(env, effective=native)) == 3


def test_a_container_without_a_title_takes_the_one_its_latest_session_played(rig, tmp_path):
    env, windows, _ = rig
    (tmp_path / "game.zar").write_bytes(b"compressed")
    env["GAME_EXE"] = str(tmp_path / "game.zar")
    hour = timedelta(hours=1)
    session = lambda start, end: {"last_started": start.isoformat(), "last_played": end.isoformat()}
    assert hook(env, effective=windows) == []
    assert hook(env, effective=windows, stats=session(EARNED - 2 * hour, EARNED - hour)) == [], "played after that session"
    assert hook(env, effective=windows, stats=session(EARNED + hour, EARNED + 2 * hour)) == [], "a session that booted nothing"
    store = tmp_path / "data" / "titles.json"
    store.parent.mkdir(exist_ok=True)
    store.write_text(json.dumps({env["GAME_EXE"]: 1}))
    assert len(hook(env, effective=windows, stats=session(EARNED - hour, EARNED + hour))) == 3, "replaces a wrong one"
    assert len(hook(env, effective=windows, stats=session(EARNED + 24 * hour, EARNED + 25 * hour))) == 3, "remembered"


def test_a_list_cut_short_fails_so_the_one_already_filed_stands(rig):
    env, windows, xenia = rig
    gpd = next(xenia.rglob(f"{TITLE:08X}.gpd"))
    whole = gpd.read_bytes()
    gpd.write_bytes(whole[:-40])
    with pytest.raises(subprocess.CalledProcessError):
        hook(env, effective=windows)

    gpd.write_bytes(whole)
    dashboard = next(xenia.rglob("FFFE07D1.gpd"))
    dashboard.write_bytes(dashboard.read_bytes()[:-40])
    assert len(hook(env, effective=windows)) == 3, "the file names its title: the list still reads"
    gpd.unlink()
    with pytest.raises(subprocess.CalledProcessError):
        hook(env, effective=windows)


@pytest.mark.skipif(not os.path.isfile(CLI), reason="UNIVERSE_BIN names no built CLI")
def test_the_core_lists_a_360_games_achievements_through_the_module(rig, tmp_path):
    env, _, xenia = rig
    (tmp_path / "xdg-data").mkdir()
    shutil.move(xenia, tmp_path / "xdg-data" / "Xenia")
    universe = core(env, tmp_path)
    universe("module", "enable", "x360-trophies")
    ident = universe("add", env["GAME_EXE"], "--runner", "xenia", "--title", "Fake Game")["result"]["id"]
    listed = universe("achievements", ident)
    assert (listed["source"], listed["total"], listed["unlocked"]) == ("x360-trophies", 3, 1)
