"""What the emulators' trophy modules share: the hook's game, the icon cache and the lines they print."""

import json
import os
import shutil
from datetime import datetime, timezone
from pathlib import Path


def launch():
    """(the game's launch table, its effective settings) from the hook's environment."""
    game = json.loads(os.environ.get("UNIVERSE_GAME_JSON") or "{}")
    return game.get("launch") or {}, game.get("effective") or {}


def data_dir():
    return Path(os.environ.get("MODULE_DATA_DIR") or ".")


def iso(seconds):
    try:
        return datetime.fromtimestamp(seconds, timezone.utc).isoformat()
    except (OSError, OverflowError, ValueError):
        return ""


def cached_icon(src, *under):
    """A copy of the emulator's art in the module's data folder, as a file:// URI; "" without art."""
    if not src.is_file():
        return ""
    target = data_dir().joinpath("icons", *under, src.name)
    if not target.is_file() or target.stat().st_mtime < src.stat().st_mtime:
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, target)
    return target.as_uri()


def emit(key, name, description, unlocked_at="", hidden=False, icon="", grade=None):
    item = {"event": "achievement", "key": key, "name": name, "description": description, "unlocked_at": unlocked_at}
    print(json.dumps({**item, "hidden": hidden, "icon": icon, "icon_locked": icon, "grade": grade}))


def note(text):
    print(json.dumps({"event": "note", "text": text}))
