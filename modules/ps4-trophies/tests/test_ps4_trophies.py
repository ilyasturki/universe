import json
import os
import shutil
import struct
import subprocess
from datetime import UTC, datetime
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


@pytest.fixture
def rig(tmp_path):
    user = tmp_path / "xdg-data" / "shadPS4"
    shutil.copytree(FIXTURES / "trophy", user / "trophy")
    shutil.copytree(FIXTURES / "home", user / "home")
    game = tmp_path / "games" / "CUSA00001"
    (game / "sce_sys").mkdir(parents=True)
    (game / "eboot.bin").write_bytes(b"x")
    fields = b"".join(struct.pack(">HH", 0x10 + n, len(v)) + v for n, v in enumerate((b"NPWR00123_00", b"1", b"2", b"3")))
    head = struct.pack(">IIQQQ", 0xD294A018, 1, 0, 0, 1).ljust(0x80, b"\0")
    (game / "sce_sys/npbind.dat").write_bytes(head + fields + bytes(0x98))
    env = {**os.environ, "HOME": str(tmp_path / "home"), "XDG_DATA_HOME": str(tmp_path / "xdg-data")}
    env.update(MODULE_DATA_DIR=str(tmp_path / "data"), GAME_EXE=str(game / "eboot.bin"))
    return env, user, game


def test_the_trophies_shadps4_wrote_come_with_grade_unlock_time_and_cached_icons(rig, tmp_path):
    env = rig[0]
    items = hook(env)
    assert [i["grade"] for i in items] == ["bronze", "gold", "silver", "platinum"]
    assert [i["unlocked_at"] for i in items] == [EARNED.isoformat(), "", "", ""]
    assert [i["hidden"] for i in items] == [False, True, False, False]
    assert (items[1]["name"], items[1]["description"]) == ("Secret & sound", "Find it.")
    icon = Path(items[2]["icon"].removeprefix("file://"))
    assert tmp_path / "data" in icon.parents and icon.read_bytes().endswith(b"icon2")


def test_a_portable_user_folder_and_the_consoles_language_are_followed(rig, tmp_path):
    env, user, _ = rig
    shutil.move(user, tmp_path / "start" / "user")
    (tmp_path / "start/user/config.json").write_text(json.dumps({"General": {"console_language": 2}}))
    assert hook(env, effective={"working_dir": str(tmp_path / "start")})[0]["name"].startswith("FR")


def test_without_the_players_key_the_page_is_told_why_and_an_extracted_set_still_lists(rig):
    env, user, _ = rig
    assert len(hook(env)) == 4
    shutil.rmtree(user / "trophy")
    [only] = hook(env)
    assert only["event"] == "note" and only["text"]
    (user / "keys.json").write_text(json.dumps({"TrophyKeySet": {"ReleaseTrophyKey": "00"}}))
    assert hook(env) == []


@pytest.mark.skipif(not os.path.isfile(CLI), reason="UNIVERSE_BIN names no built CLI")
def test_the_core_lists_a_ps4_games_trophies_and_says_why_when_there_are_none(rig, tmp_path):
    env, user, game = rig
    universe = core(env, tmp_path)
    universe("module", "enable", "ps4-trophies")
    ident = universe("add", str(game / "eboot.bin"), "--runner", "shadps4", "--title", "Fake Game")["result"]["id"]
    listed = universe("achievements", ident)
    assert (listed["source"], listed["total"], listed["unlocked"], listed["note"]) == ("ps4-trophies", 4, 1, "")
    shutil.rmtree(user / "trophy")
    listed = universe("achievements", ident, "--refresh")
    assert listed["total"] == 0 and listed["note"]
    assert universe("info", ident)["achievements"]["noted"] is True
