import json
import os
import struct
import subprocess
from datetime import UTC, datetime
from pathlib import Path

import pytest

LIST = Path(__file__).resolve().parents[1] / "bin" / "list"
NPCOMMID = "NPWR00123_00"
RTC_UNIX_EPOCH_US = 62135596800000000
EARNED = datetime(2026, 10, 3, 21, 14, 5, tzinfo=UTC)

CONF = """<?xml version="1.0" encoding="utf-8"?>
<trophyconf version="1.1">
  <title-name>Fake Game</title-name>
  <trophy id="0" hidden="no" ttype="B" unlockstate="unlocked" pid="-1"><name>First steps</name><detail>Start the game.</detail></trophy>
  <trophy id="1" hidden="yes" ttype="G" pid="3"><name>Secret &amp; sound</name><detail>Find it.</detail></trophy>
  <trophy id="2" hidden="no" ttype="S" pid="3"><name>Silver one</name><detail>Do it.</detail></trophy>
  <trophy id="3" hidden="no" ttype="P" pid="-1"><name>All of them</name><detail>Everything.</detail></trophy>
</trophyconf>
"""


def tropusr(unlocked):
    """TROPUSR.DAT as RPCS3 generates it (rpcs3/Loader/TROPUSR.cpp:207-223), `unlocked` mapping trophy id to its tick."""
    grades = [4, 2, 3, 1]
    pids = [0xFFFFFFFF, 3, 3, 0xFFFFFFFF]
    table4 = b"".join(struct.pack(">IIIIIII68s", 4, 0x50, n, 0, n, grades[n], pids[n], b"") for n in range(4))
    table6 = b""
    for n in range(4):
        tick = unlocked.get(n, 0)
        table6 += struct.pack(">IIIIIIIIQQ64s", 6, 0x60, n, 0, n, 1 if tick else 0, 0, 0, tick, tick, b"")
    offset = 0x30 + 2 * 0x20
    head = struct.pack(">IIII32s", 0x818F54AD, 0x00010000, 2, 0, b"")
    t4 = struct.pack(">IIIIQQ", 4, 0x50, 1, 4, offset, 0)
    t6 = struct.pack(">IIIIQQ", 6, 0x60, 1, 4, offset + len(table4), 0)
    return head + t4 + t6 + table4 + table6


def tick_of(moment):
    return int(moment.timestamp() * 1_000_000) + RTC_UNIX_EPOCH_US


def png(path, tag):
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + tag.encode())


@pytest.fixture
def rig(tmp_path):
    config = tmp_path / "config"
    root = config / "rpcs3"
    folder = root / "dev_hdd0" / "home" / "00000001" / "trophy" / NPCOMMID
    folder.mkdir(parents=True)
    (folder / "TROPCONF.SFM").write_text(CONF)
    (folder / "TROPUSR.DAT").write_bytes(tropusr({0: tick_of(EARNED)}))
    for n in range(4):
        png(folder / f"TROP{n:03d}.PNG", f"icon{n}")
    game = tmp_path / "games" / "Fake BLES00001" / "PS3_GAME"
    (game / "TROPDIR" / NPCOMMID).mkdir(parents=True)
    (game / "TROPDIR" / NPCOMMID / "TROPHY.TRP").write_bytes(b"x")
    (game / "USRDIR").mkdir()
    exe = game / "USRDIR" / "EBOOT.BIN"
    exe.write_bytes(b"x")
    env = {
        **os.environ,
        "XDG_CONFIG_HOME": str(config),
        "HOME": str(tmp_path / "home"),
        "GAME_EXE": str(exe),
        "GAME_DIR": "",
        "MODULE_DATA_DIR": str(tmp_path / "data"),
        "UNIVERSE_GAME_JSON": json.dumps({"launch": {"runner": "rpcs3", "exe": str(exe)}}),
    }
    return SimpleRig(root, folder, env, tmp_path)


class SimpleRig:
    def __init__(self, root, folder, env, tmp):
        self.root, self.folder, self.env, self.tmp = root, folder, env, tmp

    def run(self):
        out = subprocess.run([str(LIST)], env=self.env, capture_output=True, text=True, check=True).stdout
        return [json.loads(line) for line in out.splitlines()]


def test_a_games_trophies_come_with_grade_unlock_time_and_cached_icons(rig):
    items = {i["key"]: i for i in rig.run()}
    assert [i["grade"] for i in items.values()] == ["bronze", "gold", "silver", "platinum"]
    assert items["0"]["unlocked_at"] == EARNED.isoformat()
    assert [i["unlocked_at"] for i in list(items.values())[1:]] == ["", "", ""]
    assert items["1"]["hidden"] is True and items["0"]["hidden"] is False
    assert items["1"]["name"] == "Secret & sound" and items["1"]["description"] == "Find it."
    icon = Path(items["2"]["icon"].removeprefix("file://"))
    assert icon.read_bytes().endswith(b"icon2")
    assert rig.tmp / "data" in icon.parents, "icons are copied into the module's own data folder"
    (rig.folder / "TROP002.PNG").unlink()
    assert icon.is_file() and rig.run()[2]["icon"] == "", "a copy survives, a trophy with no art has none"


def test_the_grade_falls_back_to_the_user_file_when_the_config_names_none(rig):
    (rig.folder / "TROPCONF.SFM").write_text(CONF.replace('ttype="G"', 'ttype="?"'))
    assert [i["grade"] for i in rig.run()][1] == "gold"


def test_the_active_user_wins_and_a_game_without_trophies_lists_none(rig):
    other = rig.root / "dev_hdd0" / "home" / "00000002" / "trophy" / NPCOMMID
    other.mkdir(parents=True)
    (other / "TROPCONF.SFM").write_text(CONF.replace("First steps", "Other user's"))
    (other / "TROPUSR.DAT").write_bytes(tropusr({}))
    settings = rig.root / "GuiConfigs"
    settings.mkdir()
    (settings / "persistent_settings.dat").write_text("[Users]\nactive_user=00000002\n")
    assert rig.run()[0]["name"] == "Other user's"
    (settings / "persistent_settings.dat").write_text("[Users]\nactive_user=00000001\n")
    assert rig.run()[0]["name"] == "First steps"
    for f in other.iterdir():
        f.unlink()
    other.rmdir()
    (rig.folder / "TROPCONF.SFM").unlink()
    assert rig.run() == []


def test_a_flatpak_and_a_portable_rpcs3_are_found_too(rig, tmp_path):
    flat = tmp_path / "home" / ".var/app/net.rpcs3.RPCS3/config"
    flat.parent.mkdir(parents=True)
    rig.root.rename(rig.root.parent / "elsewhere")
    (flat).mkdir(parents=True)
    (rig.root.parent / "elsewhere").rename(flat / "rpcs3")
    assert len(rig.run()) == 4
    bin_dir = tmp_path / "opt"
    (bin_dir / "portable").parent.mkdir()
    (flat / "rpcs3").rename(bin_dir / "portable")
    exe = bin_dir / "rpcs3"
    exe.write_bytes(b"x")
    game = json.loads(rig.env["UNIVERSE_GAME_JSON"])
    game["launch"]["runner_exe"] = str(exe)
    rig.env["UNIVERSE_GAME_JSON"] = json.dumps(game)
    assert len(rig.run()) == 4


def test_a_damaged_user_file_still_lists_the_trophies_locked(rig):
    (rig.folder / "TROPUSR.DAT").write_bytes(b"not a trophy file")
    items = rig.run()
    assert len(items) == 4 and {i["unlocked_at"] for i in items} == {""}


CLI = os.environ.get("UNIVERSE_BIN", "")


@pytest.mark.skipif(not os.path.isfile(CLI), reason="UNIVERSE_BIN names no built CLI")
def test_the_core_lists_a_ps3_games_trophies_through_the_module_and_leaves_other_emulators_alone(rig, tmp_path):
    env = {
        **rig.env,
        "HOME": str(tmp_path / "home"),
        "XDG_DATA_HOME": str(tmp_path / "xdg-data"),
        "UNIVERSE_MODULES_PATH": str(LIST.parents[2]),
        "UNIVERSE_SOURCES_PATH": str(tmp_path / "sources"),
        "UNIVERSE_BIN": CLI,
        **{f"UNIVERSE_{part}_HOME": str(tmp_path / part.lower()) for part in ("DATA", "CONFIG", "STATE", "CACHE")},
    }
    for var in ("GAME_EXE", "GAME_DIR", "MODULE_DATA_DIR", "UNIVERSE_GAME_JSON"):
        env.pop(var)

    def universe(*args):
        out = subprocess.run([CLI, *args], env=env, capture_output=True, text=True, check=False)
        assert out.returncode == 0, f"universe {' '.join(args)}: {out.stderr}"
        return json.loads(out.stdout) if args[0] == "--json" else out.stdout

    universe("module", "enable", "rpcs3-trophies")
    exe = rig.tmp / "games" / "Fake BLES00001" / "PS3_GAME" / "USRDIR" / "EBOOT.BIN"
    ps3 = universe("--json", "add", str(exe), "--runner", "rpcs3")["result"]["id"]
    rom = rig.tmp / "game.iso"
    rom.touch()
    wii = universe("--json", "add", str(rom), "--runner", "dolphin")["result"]["id"]

    listed = universe("--json", "achievements", ps3)
    assert (listed["source"], listed["total"], listed["unlocked"]) == ("rpcs3-trophies", 4, 1)
    assert [i["grade"] for i in listed["items"]] == ["bronze", "gold", "silver", "platinum"]
    unavailable = subprocess.run([CLI, "--json", "achievements", wii], env=env, capture_output=True, text=True, check=False)
    assert unavailable.returncode != 0, "a Dolphin game is not this module's"
