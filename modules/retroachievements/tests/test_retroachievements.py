import hashlib
import json
import os
import struct
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from types import SimpleNamespace

import pytest

BIN_DIR = Path(__file__).resolve().parents[1] / "bin"
sys.path.insert(0, str(BIN_DIR))

import ra  # noqa: E402
import rahash  # noqa: E402


def md5(*parts):
    return hashlib.md5(b"".join(parts)).hexdigest()


def payload(size, seed=1):
    return bytes((i * 7 + seed) & 0xFF for i in range(size))


def iso(files):
    """A 2048-byte-sector ISO 9660 image holding `files` (a path to bytes, `\\`-separated), the way a disc lays them out."""
    dirs = {"": []}
    for path in files:
        parts = path.split("\\")
        for i in range(1, len(parts)):
            dirs.setdefault("\\".join(parts[:i]), [])
    sectors = {}
    next_sector = 18
    for name in sorted(dirs, key=lambda n: n.count("\\")):
        sectors[("dir", name)] = next_sector
        next_sector += 1
    for path, data in files.items():
        sectors[("file", path)] = next_sector
        next_sector += max(1, -(-len(data) // 2048))
    image = bytearray(next_sector * 2048)

    def record(name, sector, size, is_dir):
        raw = name.encode()
        body = bytearray(33 + len(raw))
        body[2:6] = struct.pack("<I", sector)
        body[10:14] = struct.pack("<I", size)
        body[25] = 2 if is_dir else 0
        body[32] = len(raw)
        body[33:] = raw
        if len(body) % 2:
            body.append(0)
        body[0] = len(body)
        return bytes(body)

    for name in dirs:
        entries = b""
        prefix = name + "\\" if name else ""
        for path, data in files.items():
            if path.startswith(prefix) and "\\" not in path[len(prefix) :]:
                entries += record(path[len(prefix) :] + ";1", sectors[("file", path)], len(data), False)
        for sub in dirs:
            if sub and sub.startswith(prefix) and "\\" not in sub[len(prefix) :] and sub != name:
                entries += record(sub[len(prefix) :], sectors[("dir", sub)], 2048, True)
        at = sectors[("dir", name)] * 2048
        image[at : at + len(entries)] = entries
    for path, data in files.items():
        at = sectors[("file", path)] * 2048
        image[at : at + len(data)] = data
    volume = bytearray(2048)
    volume[0:6] = b"\x01CD001"
    volume[156 + 2 : 156 + 6] = struct.pack("<I", sectors[("dir", "")])
    volume[156 + 10 : 156 + 14] = struct.pack("<I", 2048)
    image[16 * 2048 : 17 * 2048] = volume
    return bytes(image)


def raw_tracks(image):
    """The same disc as a 2352-byte-sector MODE2 .bin."""
    out = bytearray()
    for at in range(0, len(image), 2048):
        out += b"\x00" + b"\xff" * 10 + b"\x00" + b"\x00\x00\x00\x02" + b"\x00" * 8 + image[at : at + 2048] + b"\x00" * 280
    return bytes(out)


def test_snes_hash_ignores_a_copier_header(tmp_path):
    body = payload(0x8000)
    plain, headered = tmp_path / "a.sfc", tmp_path / "b.smc"
    plain.write_bytes(body)
    headered.write_bytes(b"\x01" * 512 + body)
    assert rahash.hash_rom(3, str(plain)) == rahash.hash_rom(3, str(headered)) == md5(body)


def test_n64_hash_reads_every_byte_order_as_big_endian(tmp_path):
    z64 = b"\x80\x37\x12\x40" + payload(60, 3)
    v64 = bytearray(z64)
    v64[0::2], v64[1::2] = z64[1::2], z64[0::2]
    n64 = bytearray(z64)
    for i in range(4):
        n64[i::4] = z64[3 - i :: 4]
    for name, data in (("a.z64", z64), ("a.v64", bytes(v64)), ("a.n64", bytes(n64))):
        (tmp_path / name).write_bytes(data)
        assert rahash.hash_rom(2, str(tmp_path / name)) == md5(z64), name
    (tmp_path / "x.bin").write_bytes(b"\x00" * 64)
    with pytest.raises(rahash.Unhashable):
        rahash.hash_rom(2, str(tmp_path / "x.bin"))


def test_cartridge_consoles_hash_the_whole_file(tmp_path):
    rom = tmp_path / "a.gba"
    rom.write_bytes(payload(4096))
    assert rahash.hash_rom(5, str(rom)) == md5(payload(4096))


def nds_rom(arm9, arm7, icon, super_card=False):
    header = bytearray(512)
    header[0x20:0x24] = struct.pack("<I", 0x200)
    header[0x2C:0x30] = struct.pack("<I", len(arm9))
    header[0x30:0x34] = struct.pack("<I", 0x200 + len(arm9))
    header[0x3C:0x40] = struct.pack("<I", len(arm7))
    header[0x68:0x6C] = struct.pack("<I", 0x200 + len(arm9) + len(arm7))
    rom = bytes(header) + arm9 + arm7 + icon
    return (b"\x2e\x00\x00\xea" + b"\x00" * 0xAC + b"\x44\x46\x96\x00" + b"\x00" * 0x14C + rom) if super_card else rom


def test_nds_hash_covers_the_header_code_and_icon(tmp_path):
    arm9, arm7, icon = payload(300, 2), payload(100, 5), payload(0x400, 9)
    rom = tmp_path / "a.nds"
    rom.write_bytes(nds_rom(arm9, arm7, icon))
    header = nds_rom(arm9, arm7, icon)[:0x160]
    assert rahash.hash_rom(18, str(rom)) == md5(header, arm9, arm7, icon, b"\x00" * (0xA00 - len(icon)))


def test_nds_hash_skips_a_supercard_header(tmp_path):
    arm9, arm7, icon = payload(64), payload(32, 4), payload(0xA00, 8)
    plain, padded = tmp_path / "a.nds", tmp_path / "b.nds"
    plain.write_bytes(nds_rom(arm9, arm7, icon))
    padded.write_bytes(b"\x2e\x00\x00\xea" + b"\x00" * 0xAC + b"\x44\x46\x96\x00" + b"\x00" * 0x14C + nds_rom(arm9, arm7, icon))
    assert rahash.hash_rom(18, str(padded)) == rahash.hash_rom(18, str(plain))


def test_playstation_hash_is_the_boot_file_name_and_contents(tmp_path):
    exe = b"PS-X EXE" + b"\x00" * 20 + struct.pack("<I", 3000) + payload(4000, 6)
    disc = iso({"SYSTEM.CNF": b"BOOT = cdrom:\\SLUS_000.01;1\r\nTCB = 4\r\n", "SLUS_000.01": exe})
    (tmp_path / "a.iso").write_bytes(disc)
    (tmp_path / "a.bin").write_bytes(raw_tracks(disc))
    (tmp_path / "a.cue").write_text('FILE "a.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n')
    expected = md5(b"SLUS_000.01", exe[: 3000 + 2048])
    assert rahash.hash_rom(12, str(tmp_path / "a.iso")) == expected
    assert rahash.hash_rom(12, str(tmp_path / "a.cue")) == expected


def test_playstation2_hash_is_the_boot2_name_and_the_whole_file(tmp_path):
    exe = payload(5000, 7)
    disc = iso({"SYSTEM.CNF": b"BOOT2 = cdrom0:\\SLES_500.12;1\r\nVER = 1.00\r\n", "SLES_500.12": exe})
    (tmp_path / "a.iso").write_bytes(disc)
    assert rahash.hash_rom(21, str(tmp_path / "a.iso")) == md5(b"SLES_500.12", exe)


def test_psp_hash_is_the_param_sfo_then_the_eboot(tmp_path):
    sfo, eboot = payload(700, 2), payload(3000, 3)
    disc = iso({"PSP_GAME\\PARAM.SFO": sfo, "PSP_GAME\\SYSDIR\\EBOOT.BIN": eboot})
    (tmp_path / "a.iso").write_bytes(disc)
    assert rahash.hash_rom(41, str(tmp_path / "a.iso")) == md5(sfo, eboot)


def test_gamecube_hash_is_the_header_then_the_dol_segments(tmp_path):
    dol_at, text, data = 0x30000, payload(900, 4), payload(500, 5)
    image = bytearray(dol_at + 0x100 + len(text) + len(data))
    image[0x1C:0x20] = b"\xc2\x33\x9f\x3d"
    image[0x420:0x424] = struct.pack(">I", dol_at)
    image[0x2440 + 0x14 : 0x2440 + 0x1C] = struct.pack(">II", 0x40, 0x20)
    table = bytearray(0xD8)
    table[0:4] = struct.pack(">I", 0x100)
    table[0x90:0x94] = struct.pack(">I", len(text))
    table[4:8] = struct.pack(">I", 0x100 + len(text))
    table[0x94:0x98] = struct.pack(">I", len(data))
    image[dol_at : dol_at + 0xD8] = table
    image[dol_at + 0x100 : dol_at + 0x100 + len(text)] = text
    image[dol_at + 0x100 + len(text) :] = data
    (tmp_path / "a.iso").write_bytes(image)
    text_at = dol_at + 0x100
    # a segment's offset is within the file, so the table above is rebased to the dol
    for i, (size, at) in enumerate(((len(text), text_at), (len(data), text_at + len(text)))):
        image[dol_at + i * 4 : dol_at + i * 4 + 4] = struct.pack(">I", at)
        image[dol_at + 0x90 + i * 4 : dol_at + 0x94 + i * 4] = struct.pack(">I", size)
    (tmp_path / "a.iso").write_bytes(image)
    header = bytes(image[: 0x2440 + 0x20 + 0x40 + 0x20])
    assert rahash.hash_rom(16, str(tmp_path / "a.iso")) == md5(header, text, data)


def test_the_hash_of_a_file_nobody_can_hash_says_why(tmp_path):
    rom = tmp_path / "a.rvz"
    rom.write_bytes(b"RVZ\x01")
    with pytest.raises(rahash.Unhashable, match="compressed"):
        rahash.hash_rom(16, str(rom))
    with pytest.raises(rahash.Unhashable, match="Wii"):
        rahash.consoles_for("Nintendo Wii", "a.iso")
    assert rahash.consoles_for("Nintendo Game Boy", "a.gbc") == (6, 4)


GAME = {
    "Title": "Sample",
    "ID": 77,
    "Achievements": {
        "1": {
            "ID": 1,
            "Title": "First",
            "Description": "Start",
            "BadgeName": "0100",
            "DisplayOrder": 1,
            "NumAwarded": 80,
            "NumAwardedHardcore": 40,
            "DateEarned": "2026-03-12 17:47:29",
            "DateEarnedHardcore": "2026-03-12 17:47:29",
        },
        "2": {
            "ID": 2,
            "Title": "Second",
            "Description": "Go on",
            "BadgeName": "0200",
            "DisplayOrder": 2,
            "NumAwarded": 5,
            "NumAwardedHardcore": 1,
            "DateEarned": "2026-03-13 08:00:00",
        },
        "3": {"ID": 3, "Title": "Third", "Description": "Finish", "BadgeName": "0300", "DisplayOrder": 3, "NumAwarded": 0, "NumAwardedHardcore": 0},
    },
    "NumDistinctPlayers": 100,
}


@pytest.fixture
def site():
    """A RetroAchievements stand-in on localhost: `seen` keeps each request, `down` makes it answer 503."""
    state = SimpleNamespace(seen=[], down=False, games=[{"Title": "Sample", "ID": 77, "ConsoleID": 5, "Hashes": []}], game=GAME)

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            state.seen.append(self.path)
            name = self.path.split("?")[0].rsplit("/", 1)[-1]
            if state.down:
                self.send_response(503)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            answers = {"API_GetGameList.php": state.games, "API_GetUserProfile.php": {"User": "Player", "TotalPoints": 120}}
            body = json.dumps(answers.get(name, state.game)).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()
    state.url = f"http://127.0.0.1:{server.server_port}"
    yield state
    server.shutdown()
    server.server_close()


@pytest.fixture
def rom(tmp_path, site):
    path = tmp_path / "sample.gba"
    path.write_bytes(payload(2048, 11))
    site.games[0]["Hashes"] = [md5(payload(2048, 11)).upper()]
    return path


def run_hook(tmp_path, site, rom, platform="Nintendo Game Boy Advance", **settings):
    env = {
        **os.environ,
        "GAME_EXE": str(rom),
        "UNIVERSE_GAME_JSON": json.dumps({"platform": platform}),
        "MODULE_DATA_DIR": str(tmp_path / "data"),
        "MODULE_SETTINGS_JSON": json.dumps({"username": "Player", "api_key": "k3y", "base_url": site.url, "request_interval_s": "0", **settings}),
    }
    done = subprocess.run([sys.executable, str(BIN_DIR / "list")], env=env, capture_output=True, text=True, timeout=30, check=False)
    return done.returncode, [json.loads(line) for line in done.stdout.splitlines()], done.stderr.strip()


def test_the_hook_lists_the_games_achievements_with_unlocks_and_hardcore(tmp_path, site, rom):
    code, items, err = run_hook(tmp_path, site, rom)
    assert (code, err) == (0, "")
    assert [i["key"] for i in items] == ["1", "2", "3"]
    assert [i["hardcore"] for i in items] == [True, False, False]
    assert [bool(i["unlocked_at"]) for i in items] == [True, True, False]
    assert items[0]["unlocked_at"] == "2026-03-12T17:47:29+00:00"
    assert items[0]["rarity"] == 80.0
    assert items[0]["icon"].endswith("/Badge/0100.png") and items[0]["icon_locked"].endswith("/Badge/0100_lock.png")
    assert any("u=Player" in p and "g=77" in p and "y=k3y" in p for p in site.seen)


def test_the_hook_matches_the_rom_once_and_serves_the_cache_offline(tmp_path, site, rom):
    assert run_hook(tmp_path, site, rom)[0] == 0
    first = list(site.seen)
    assert sum("API_GetGameList" in p for p in first) == 1
    lapse(tmp_path)
    site.down = True
    code, items, err = run_hook(tmp_path, site, rom)
    assert (code, len(items), err) == (0, 3, "")
    assert not any("API_GetGameList" in p for p in site.seen[len(first) :])


def lapse(tmp_path):
    stamp = next((tmp_path / "data").glob("game-77-*.json"))
    kept = json.loads(stamp.read_text())
    kept["at"] -= 3600
    stamp.write_text(json.dumps(kept))


def test_the_hook_refreshes_unlocks_after_the_short_cache_lapses(tmp_path, site, rom):
    run_hook(tmp_path, site, rom)
    lapse(tmp_path)
    site.game = {**GAME, "Achievements": {**GAME["Achievements"], "3": {**GAME["Achievements"]["3"], "DateEarned": "2026-04-01 00:00:00"}}}
    _, items, _ = run_hook(tmp_path, site, rom)
    assert items[2]["unlocked_at"] == "2026-04-01T00:00:00+00:00"


def test_the_hook_without_an_account_asks_for_one(tmp_path, site, rom):
    code, items, err = run_hook(tmp_path, site, rom, username="")
    assert code != 0 and not items and "settings" in err
    assert site.seen == []


def test_the_hook_says_when_the_site_has_no_game_for_the_file(tmp_path, site, rom):
    site.games[0]["Hashes"] = ["0" * 32]
    code, items, err = run_hook(tmp_path, site, rom)
    assert code != 0 and not items and md5(payload(2048, 11)) in err


def test_the_hook_fails_clearly_for_a_platform_it_cannot_hash(tmp_path, site, rom):
    code, _, err = run_hook(tmp_path, site, rom, platform="Nintendo Wii")
    assert code != 0 and "Wii" in err


def test_the_hook_fails_clearly_when_the_site_is_down_and_nothing_is_cached(tmp_path, site, rom):
    site.down = True
    code, items, err = run_hook(tmp_path, site, rom)
    assert code != 0 and not items and "RetroAchievements" in err


def test_requests_keep_their_distance(tmp_path, site, monkeypatch):
    waits = []
    monkeypatch.setattr(ra.time, "sleep", waits.append)
    client = ra.Client(site.url, "Player", "k3y", str(tmp_path), interval_s=5)
    client.get("API_GetGameList.php", i=5)
    client.get("API_GetGameList.php", i=5)
    assert len(waits) == 1 and 0 < waits[0] <= 5


def run_check(tmp_path, site, **settings):
    env = {
        **os.environ,
        "MODULE_DATA_DIR": str(tmp_path / "data"),
        "MODULE_SETTINGS_JSON": json.dumps({"username": "Player", "api_key": "k3y", "base_url": site.url, **settings}),
    }
    done = subprocess.run([sys.executable, str(BIN_DIR / "check")], env=env, capture_output=True, text=True, timeout=30, check=False)
    return [json.loads(line) for line in done.stdout.splitlines()]


def test_doctor_checks_the_account_and_stays_quiet_without_one(tmp_path, site):
    assert [c["ok"] for c in run_check(tmp_path, site)] == [True]
    assert run_check(tmp_path, site, api_key="") == []
    site.down = True
    assert [c["ok"] for c in run_check(tmp_path, site)] == [True], "an unreachable site is not a wrong key"
