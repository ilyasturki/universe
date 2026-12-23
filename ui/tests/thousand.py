"""A made-up library of 1,044 games for the speed budgets: titles starting with "TEST", several stores and systems, hidden games, play history, journals, shots, recordings and pictures of a real library's size."""

import json
import os
import random
from datetime import datetime, timedelta

from PySide6.QtCore import Qt
from PySide6.QtGui import QColor, QImage, QLinearGradient, QPainter

GAMES = 1044
PLAYED = 160
SHOTS_PER_GAME = 8
STORE = "test-store"
STORE_GAMES = 600
RICHEST = "test-game-0000"

ART = {"boxFront.png": (600, 900), "tile.png": (1024, 1024), "banner.jpg": (920, 430), "background.png": (1920, 1080), "logo.png": (960, 300)}
VARIANTS = 6
SHOT = (1920, 1080)
WORDS = [
    "Amber",
    "Basalt",
    "Cinder",
    "Drift",
    "Ember",
    "Fathom",
    "Garnet",
    "Hollow",
    "Indigo",
    "Juniper",
    "Kestrel",
    "Lantern",
    "Marrow",
    "Nimbus",
    "Obsidian",
    "Prairie",
    "Quarry",
    "Rampart",
    "Sable",
    "Tundra",
]
SYSTEMS = (("gog", "Windows"), ("steam", "Steam"), ("epic", "Windows"), ("manual", "Linux"), ("rom", "Nintendo Switch"), ("rom", "Super Nintendo"))
GENRES = ("Action", "Adventure", "Puzzle", "Racing", "Role-playing", "Simulation", "Strategy")
PROSE = "A made-up session, told over a few sentences so that a card and a page have a real paragraph to lay out. " * 3

CONFIG = """schema = 1
[desktop]
profile = "none"
keep_awake = false
[saves]
auto_backup = false
[modules]
enabled = []
[launch]
gamescope = false
hide_cursor = false
mangohud = false
[sources]
enabled = ["test-store"]
"""

SOURCE = """api = 2
id = "test-store"
name = "TEST store"
version = "1.0.0"
description = "A made-up store."
exe = "bin/source"
capabilities = []
"""

SOURCE_EXE = """#!/bin/sh
case "$1" in
library) cat "$(dirname "$0")/library.jsonl" ;;
status) echo '{"event": "logged_in", "user": "TEST"}' ;;
esac
echo '{"event": "done", "ok": true}'
"""


def _picture(path, size, seed):
    w, h = size
    clear = path.name.startswith("logo")
    noise = QImage(random.Random(seed).randbytes(w * h // 4), w // 2, h // 2, w // 2, QImage.Format.Format_Grayscale8).copy()
    image = QImage(w, h, QImage.Format.Format_ARGB32_Premultiplied if clear else QImage.Format.Format_RGB32)
    image.fill(Qt.GlobalColor.transparent)
    p = QPainter(image)
    fade = QLinearGradient(0, 0, w, h)
    fade.setColorAt(0, QColor.fromHsl(seed * 53 % 360, 130, 110))
    fade.setColorAt(1, QColor.fromHsl(seed * 97 % 360, 150, 40))
    p.fillRect(w // 8 if clear else 0, h // 4 if clear else 0, w * 3 // 4 if clear else w, h // 2 if clear else h, fade)
    if not clear:
        # Grain: a flat gradient packs to a few KB, where a real cover weighs 1 to 4 MB.
        p.setOpacity(0.15)
        p.drawImage(image.rect(), noise)
    p.end()
    assert image.save(str(path))


def _toml(value):
    return json.dumps(value, ensure_ascii=False)


def _history(rng, folder, ident, n, shots, recording):
    """Sessions back from now, each with a journal entry and a shot, one in five recorded."""
    lines = []
    (folder / "journal").mkdir()
    (folder / "screenshots").mkdir()
    sessions = 120 if n == 0 else rng.randrange(1, 10)
    began = datetime.now().astimezone().replace(microsecond=0) - timedelta(hours=4 + n * 3)
    for k in range(sessions):
        start = began - timedelta(days=k * 2)
        length = rng.randrange(900, 9000)
        sid = start.strftime("%Y%m%d-%H%M%S")
        end = start + timedelta(seconds=length)
        lines.append(
            {
                "session": sid,
                "game": ident,
                "started_at": start.isoformat(),
                "ended_at": end.isoformat(),
                "duration_s": length,
                "source": "ui",
                "unit": f"universe-game-{ident}-{sid}.service",
                "screen": "",
                "exit": 0,
                **({"recording": str(recording), "recording_duration_s": length} if k % 5 == 0 else {}),
            }
        )
        images = []
        if k < (60 if n == 0 else SHOTS_PER_GAME):
            name = (start + timedelta(minutes=5)).strftime("%Y%m%d-%H%M%S") + ".png"
            os.link(shots[(n + k) % len(shots)], folder / "screenshots" / name)
            images = [f"../screenshots/{name}"]
        entry = {"session": sid, "game": ident, "written_at": end.isoformat(), "started_at": start.isoformat(), "ended_at": end.isoformat()}
        entry |= {"duration_s": length, "lang": "en", "title": f"TEST entry {k}", "provider": "test", "paragraphs": [PROSE, PROSE], "images": images}
        (folder / "journal" / f"{sid}.json").write_text(json.dumps(entry))
    # The file is appended to as games are played: oldest first.
    (folder / "sessions.jsonl").write_text("".join(json.dumps(line) + "\n" for line in reversed(lines)))


def fill(root):
    """Writes the library, its config and its store under `root`: data/, config/ and sources/."""
    rng = random.Random(1044)
    pictures = root / "pictures"
    pictures.mkdir(parents=True)
    for name, size in ART.items():
        for v in range(VARIANTS):
            _picture(pictures / f"{name.partition('.')[0]}-{v}.{name.rpartition('.')[2]}", size, v * 7 + len(name))
    shots = []
    for v in range(VARIANTS):
        shots.append(pictures / f"shot-{v}.png")
        _picture(shots[-1], SHOT, v * 11 + 3)
    recording = root / "recording.mp4"
    recording.write_bytes(b"")
    for n in range(GAMES):
        ident = f"test-game-{n:04d}"
        folder = root / "data" / "games" / ident
        (folder / "media" / "screenshots").mkdir(parents=True)
        title = f"TEST {rng.choice(WORDS)} {rng.choice(WORDS)} {n}"
        source, platform = SYSTEMS[n % len(SYSTEMS)]
        words = [f"TEST Studio {n % 90}"]
        (folder / "game.toml").write_text(
            f"schema = 1\nid = {_toml(ident)}\ntitle = {_toml(title)}\nsort_title = {_toml(title.casefold())}\nplatform = {_toml(platform)}\n"
            f"release_year = {rng.randrange(1990, 2027)}\nhidden = {_toml(n % 50 == 49)}\nfavorite = {_toml(n % 40 == 0)}\n"
            f"tags = {_toml([GENRES[n % 3]])}\nadded_at = {_toml((datetime(2025, 1, 1).astimezone() + timedelta(hours=n)).isoformat())}\n"
            f"[source]\nkind = {_toml(source)}\nid = {_toml(str(n))}\n"
            f'[launch]\nrunner = "native"\nexe = {_toml(str(folder / "game.sh"))}\n'
            f"[metadata]\ndevelopers = {_toml(words)}\npublishers = {_toml(words)}\ngenres = {_toml(rng.sample(GENRES, 2))}\n"
            f"summary = {_toml(PROSE[:160])}\ndescription = {_toml(PROSE * 2)}\nmetacritic = {rng.randrange(40, 98)}\nplayers = 1\n"
        )
        for name in ART:
            stem, _, ext = name.rpartition(".")
            os.link(pictures / f"{stem}-{(n + len(name)) % VARIANTS}.{ext}", folder / "media" / name)
        for k in range(4):
            os.link(shots[(n + k) % VARIANTS], folder / "media" / "screenshots" / f"screenshot{k:02d}.png")
        if n < PLAYED:
            _history(rng, folder, ident, n, shots, recording)
    config = root / "config" / "config.toml"
    config.parent.mkdir()
    config.write_text(CONFIG)
    store = root / "sources" / STORE
    (store / "bin").mkdir(parents=True)
    (store / "source.toml").write_text(SOURCE)
    exe = store / "bin" / "source"
    exe.write_text(SOURCE_EXE)
    exe.chmod(0o755)
    listed = ({"event": "game", "id": str(n), "title": f"TEST Store {rng.choice(WORDS)} {n}", "owned": True, "installed": False} for n in range(STORE_GAMES))
    (store / "bin" / "library.jsonl").write_text("".join(json.dumps(g) + "\n" for g in listed))
