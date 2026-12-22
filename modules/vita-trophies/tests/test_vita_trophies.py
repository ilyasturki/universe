import json
import os
import shutil
import struct
import subprocess
import zipfile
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
    config = tmp_path / "config" / "Vita3K"
    config.mkdir(parents=True)
    vitafs = tmp_path / "vitafs"
    shutil.copytree(FIXTURES / "ux0", vitafs / "ux0")
    (vitafs / "ux0/app/PCSF00123/sce_sys/trophy/NPWR00123_00").mkdir(parents=True)
    (config / "config.yml").write_text(f'pref-path: {vitafs}\nuser-id: "00"\nsys-lang: 1\n')
    env = {**os.environ, "HOME": str(tmp_path / "home"), "XDG_CONFIG_HOME": str(config.parent)}
    env.update(XDG_DATA_HOME=str(tmp_path / "xdg-data"), MODULE_DATA_DIR=str(tmp_path / "data"), GAME_EXE="PCSF00123")
    return env, config, vitafs


def test_the_trophies_vita3k_wrote_come_with_grade_unlock_time_and_cached_icons(rig, tmp_path):
    env, _, _ = rig
    items = hook(env)
    assert [i["grade"] for i in items] == ["bronze", "gold", "silver", "platinum"]
    assert [i["unlocked_at"] for i in items] == [EARNED.isoformat(), "", "", ""]
    assert [i["hidden"] for i in items] == [False, True, False, False]
    assert (items[1]["name"], items[1]["description"]) == ("Secret & sound", "Find it.")
    icon = Path(items[2]["icon"].removeprefix("file://"))
    assert tmp_path / "data" in icon.parents and icon.read_bytes().endswith(b"icon2")


def test_a_vpk_names_its_title_and_damaged_progress_lists_all_locked(rig, tmp_path):
    env, _, vitafs = rig
    sfo = struct.pack("<4sIIII", b"\0PSF", 0x101, 0x24, 0x30, 1) + struct.pack("<HHIII", 0, 0x204, 10, 12, 0)
    sfo += b"TITLE_ID\0\0\0\0" + b"PCSF00123\0\0\0"
    with zipfile.ZipFile(tmp_path / "game.vpk", "w") as vpk:
        vpk.writestr("sce_sys/param.sfo", sfo)
    env["GAME_EXE"] = str(tmp_path / "game.vpk")
    (vitafs / "ux0/user/00/trophy/data/NPWR00123_00/TROPUSR.DAT").write_bytes(b"not a trophy file")
    items = hook(env)
    assert len(items) == 4 and {i["unlocked_at"] for i in items} == {""}
    env["GAME_EXE"] = "PCSF99999"
    assert hook(env) == []


def test_a_portable_vita3k_beside_the_program_wins(rig, tmp_path):
    env, _, vitafs = rig
    portable = tmp_path / "opt" / "portable"
    portable.mkdir(parents=True)
    shutil.move(vitafs, portable / "fs")
    (portable / "config.yml").write_text(f'pref-path: {tmp_path / "elsewhere"}\nuser-id: "00"\n')
    program = tmp_path / "opt" / "Vita3K"
    program.touch()
    assert len(hook(env, effective={"runner_path": str(program)})) == 4


def test_a_list_rewritten_over_a_longer_one_or_broken_does_not_fail_the_others(rig):
    env, _, vitafs = rig
    conf = vitafs / "ux0/user/00/trophy/conf/NPWR00123_00"
    localized = conf / "TROP_01.SFM"
    localized.write_bytes(localized.read_bytes() + b"ame></trophy>\n</trophyconf>\n")
    assert next(i["name"] for i in hook(env)) == "First steps"
    localized.write_bytes(b"<trophyconf><trophy")
    assert len(hook(env)) == 4, "the unlocalized list stands in"
    (vitafs / "ux0/app/PCSF00123/sce_sys/trophy/NPWR00999_00").mkdir()
    shutil.copytree(conf, conf.parent / "NPWR00999_00")
    (conf / "TROP.SFM").write_bytes(b"<")
    assert [i["key"].split(":")[0] for i in hook(env)] == ["NPWR00999_00"] * 4
    shutil.rmtree(conf.parent / "NPWR00999_00")
    with pytest.raises(subprocess.CalledProcessError):
        hook(env)


@pytest.mark.skipif(not os.path.isfile(CLI), reason="UNIVERSE_BIN names no built CLI")
def test_the_core_lists_a_vita_games_trophies_through_the_module(rig, tmp_path):
    universe = core(rig[0], tmp_path)
    universe("module", "enable", "vita-trophies")
    game = universe("add", "PCSF00123", "--runner", "vita3k", "--title", "Fake Game")["result"]["id"]
    listed = universe("achievements", game)
    assert (listed["source"], listed["total"], listed["unlocked"]) == ("vita-trophies", 4, 1)
