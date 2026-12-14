"""RetroAchievements' web API (api-docs.retroachievements.org): rate-limited, with the answers kept on disk."""

import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

USER_AGENT = "universe-retroachievements"
HASH_LIST_TTL_S = 7 * 86400


class ApiError(Exception):
    """RetroAchievements answered, and not with what was asked for."""


class Offline(Exception):
    """RetroAchievements could not be reached."""


def load_settings():
    return json.loads(os.environ.get("MODULE_SETTINGS_JSON") or "{}")


def setting(settings, key, default=""):
    value = settings.get(key)
    return str(value).strip() if value not in (None, "") else default


def credentials(settings):
    """`(user name, web API key)`, the key from its file when the setting is empty."""
    key = setting(settings, "api_key")
    path = setting(settings, "api_key_file")
    if not key and path:
        try:
            with open(os.path.expanduser(path), encoding="utf-8") as f:
                key = f.read().strip()
        except OSError:
            key = ""
    return setting(settings, "username"), key


def data_dir():
    return os.environ.get("MODULE_DATA_DIR") or os.path.join(
        os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "universe", "modules", "retroachievements"
    )


def read_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f)
    os.replace(tmp, path)


def utc_iso(text):
    """`2016-03-12 17:47:29` (RetroAchievements' UTC) as RFC 3339; empty when there is none."""
    if not text:
        return ""
    try:
        return datetime.strptime(text, "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc).isoformat()
    except ValueError:
        return ""


class Client:
    def __init__(self, base_url, user, key, directory, interval_s=1.0):
        self.base, self.user, self.key = base_url.rstrip("/"), user, key
        self.dir, self.interval_s = directory, interval_s

    def _wait_turn(self):
        stamp = os.path.join(self.dir, "last-request")
        last = read_json(stamp)
        if isinstance(last, (int, float)):
            time.sleep(max(0.0, last + self.interval_s - time.time()))
        write_json(stamp, time.time())

    def get(self, endpoint, **params):
        self._wait_turn()
        query = urllib.parse.urlencode({**params, "y": self.key})
        request = urllib.request.Request(f"{self.base}/API/{endpoint}?{query}", headers={"User-Agent": USER_AGENT, "Accept": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                body = response.read()
        except urllib.error.HTTPError as e:
            if e.code in (401, 403):
                raise ApiError("RetroAchievements refused the user name or web API key") from None
            if e.code == 429:
                raise ApiError("RetroAchievements asks for fewer requests: try again in a minute") from None
            raise Offline(f"RetroAchievements answered {e.code}") from None
        except OSError as e:
            raise Offline(f"RetroAchievements is out of reach: {getattr(e, 'reason', e)}") from None
        try:
            return json.loads(body)
        except ValueError:
            raise ApiError("RetroAchievements answered something that is not JSON") from None

    def game_ids(self, console):
        """`{hash: game id}` of the console's games that have achievements, kept for a week."""
        path = os.path.join(self.dir, f"hashes-{console}.json")
        kept = read_json(path)
        if isinstance(kept, dict) and time.time() - kept.get("at", 0) < HASH_LIST_TTL_S:
            return kept["hashes"]
        try:
            games = self.get("API_GetGameList.php", i=console, h=1, f=1)
        except Offline:
            if isinstance(kept, dict):
                return kept["hashes"]
            raise
        if not isinstance(games, list):
            raise ApiError(f"RetroAchievements has no game list for console {console}")
        hashes = {str(h).lower(): g["ID"] for g in games if isinstance(g, dict) and "ID" in g for h in g.get("Hashes") or []}
        write_json(path, {"at": time.time(), "hashes": hashes})
        return hashes

    def progress(self, game_id, ttl_s):
        """The game's list with this user's unlocks; the last answer when it is younger than `ttl_s` or the site is out of reach."""
        path = os.path.join(self.dir, f"game-{game_id}-{self.user.lower()}.json")
        kept = read_json(path)
        fresh = isinstance(kept, dict) and time.time() - kept.get("at", 0) < ttl_s
        if fresh:
            return kept["game"]
        try:
            game = self.get("API_GetGameInfoAndUserProgress.php", g=game_id, u=self.user)
        except Offline:
            if isinstance(kept, dict):
                return kept["game"]
            raise
        if not isinstance(game, dict) or not isinstance(game.get("Achievements"), dict):
            raise ApiError(f"RetroAchievements has no achievements for game {game_id}")
        write_json(path, {"at": time.time(), "game": game})
        return game

    def profile(self):
        return self.get("API_GetUserProfile.php", u=self.user)
