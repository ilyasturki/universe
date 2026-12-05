import contextlib
import json
import locale
import os
import re
import subprocess
import sys
import time
from datetime import datetime

SESSION_ID_RE = re.compile(r"^(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})$")


def log(msg):
    print(f"[journal] {msg}", file=sys.stderr, flush=True)


def load_settings():
    return json.loads(os.environ.get("MODULE_SETTINGS_JSON") or "{}")


def setting_str(settings, key, default=""):
    value = settings.get(key)
    return str(value).strip() if value not in (None, "") else default


def setting_int(settings, key, default):
    try:
        return int(settings[key])
    except (KeyError, TypeError, ValueError):
        return default


def setting_bool(settings, key, default):
    value = settings.get(key)
    return default if value is None else bool(value)


def read_text(path):
    try:
        with open(os.path.expanduser(path), encoding="utf-8") as f:
            return f.read()
    except OSError as e:
        log(f"{path}: {e}")
        return None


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
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(tmp, path)


def remove(path):
    with contextlib.suppress(OSError):
        os.remove(path)


def parse_session_id(s):
    m = SESSION_ID_RE.match(str(s or ""))
    if not m:
        return None
    year, month, day, hour, minute, second = (int(x) for x in m.groups())
    return datetime(year, month, day, hour, minute, second)


def parse_rfc3339(s):
    s = (s or "").strip()
    if not s:
        return None
    # Python 3.10's fromisoformat takes no Z, no +0000 and no nanoseconds (the core's)
    s = re.sub(r"(\.\d{6})\d+", r"\1", s)
    s = re.sub(r"(T[\d:.]+[+-]\d\d)(\d\d)$", r"\1:\2", re.sub(r"Z$", "+00:00", s))
    try:
        d = datetime.fromisoformat(s)
    except ValueError:
        return None
    return d.astimezone().replace(tzinfo=None) if d.tzinfo else d


def rfc3339_local(d):
    if d.tzinfo is None:
        d = d.astimezone()
    return d.isoformat(timespec="seconds")


def use_system_locale():
    with contextlib.suppress(locale.Error):
        locale.setlocale(locale.LC_TIME, "")


def fmt_date(d):
    return d.strftime("%x")


def fmt_time(d):
    return d.strftime("%H:%M")


def fmt_duration(total_sec):
    total_min = max(1, round((total_sec or 0) / 60))
    h, m = divmod(total_min, 60)
    if h and m:
        return f"{h} h {m} min"
    if h:
        return f"{h} h"
    return f"{m} min"


NEXT_LABELS = {"fr": "Reprise", "en": "Next up", "es": "Retomar", "de": "Weiter", "it": "Ripresa", "pt": "Retomar", "ja": "次回"}
JOURNAL_LANGUAGES = list(NEXT_LABELS)
COLONS = r"[   ]?[:：]"

LANG_NAMES = {
    "en": ["anglais", "english", "inglés", "ingles", "englisch", "inglese", "inglês", "英語"],
    "fr": ["français", "francais", "french", "französisch", "francés", "frances", "francese", "francês", "フランス語"],
    "es": ["espagnol", "spanish", "español", "espanol", "spanisch", "spagnolo", "espanhol", "スペイン語"],
    "de": ["allemand", "german", "deutsch", "alemán", "aleman", "tedesco", "alemão", "alemao", "ドイツ語"],
    "it": ["italien", "italian", "italiano", "italienisch", "イタリア語"],
    "pt": ["portugais", "portuguese", "português", "portugues", "portugiesisch", "portoghese", "ポルトガル語"],
    "ja": ["japonais", "japanese", "japonés", "japones", "japanisch", "giapponese", "japonês", "日本語", "nihongo"],
}
LANG_BY_NAME = {n: code for code, names in LANG_NAMES.items() for n in names}

LANG_ENGLISH = {"en": "English", "fr": "French", "es": "Spanish", "de": "German", "it": "Italian", "pt": "Portuguese", "ja": "Japanese"}


def journal_lang(lang):
    raw = str(lang or "").strip().lower()
    if raw in NEXT_LABELS:
        return raw
    return LANG_BY_NAME.get(raw, "en")


def next_label_alt():
    return "|".join(re.escape(v) for v in dict.fromkeys(NEXT_LABELS.values()))


def read_jsonl(path):
    out = []
    try:
        with open(path, encoding="utf-8") as f:
            for raw in f:
                line = raw.strip()
                if not line:
                    continue
                try:
                    out.append(json.loads(line))
                except json.JSONDecodeError:
                    continue
    except OSError:
        pass
    return out


def read_sessions(journal_dir):
    sessions = {}
    for s in read_jsonl(os.path.join(os.path.dirname(os.path.abspath(journal_dir)), "sessions.jsonl")):
        sid = s.get("session")
        if sid and sid not in sessions:
            sessions[sid] = s
    return sessions


ENTRY_KEYS = ("session", "game", "written_at", "lang", "title", "provider", "paragraphs", "next_up", "images")
OPTIONAL_ENTRY_KEYS = ("started_at", "ended_at", "duration_s")


def validate_entry(entry):
    errors = []
    errors.extend(f"missing {k}" for k in ENTRY_KEYS if k not in entry)
    strings = ("session", "game", "written_at", "lang", "title", "provider", "next_up", "started_at", "ended_at")
    errors.extend(f"{k} must be a string" for k in strings if k in entry and not isinstance(entry[k], str))
    errors.extend(
        f"{k} must be a list of strings"
        for k in ("paragraphs", "images")
        if k in entry and (not isinstance(entry[k], list) or not all(isinstance(x, str) for x in entry[k]))
    )
    if "duration_s" in entry and (isinstance(entry["duration_s"], bool) or not isinstance(entry["duration_s"], int)):
        errors.append("duration_s must be an integer")
    if "session" in entry and not SESSION_ID_RE.match(str(entry["session"])):
        errors.append("session must be YYYYMMDD-HHMMSS")
    extra = set(entry) - set(ENTRY_KEYS) - set(OPTIONAL_ENTRY_KEYS)
    if extra:
        errors.append(f"unexpected keys: {sorted(extra)}")
    return errors


def read_entries(journal_dir):
    entries = []
    try:
        names = os.listdir(journal_dir)
    except OSError:
        return entries
    for name in names:
        if not name.endswith(".json") or not SESSION_ID_RE.match(name[:-5]):
            continue
        try:
            with open(os.path.join(journal_dir, name), encoding="utf-8") as f:
                e = json.load(f)
        except (OSError, ValueError):
            continue
        if isinstance(e, dict) and e.get("session") == name[:-5]:
            entries.append(e)
    entries.sort(key=lambda e: e["session"], reverse=True)
    return entries


CORE_ATTEMPTS = 3
CORE_BACKOFF_S = float(os.environ.get("JOURNAL_CORE_BACKOFF_S") or 2)


def _journal_add(sid, entry_json):
    cmd = [os.environ.get("UNIVERSE_BIN") or "universe", "journal-add", sid, entry_json]
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=60, check=False)
    except FileNotFoundError:
        log(f"{cmd[0]} not found")
        return "unavailable"
    except (OSError, subprocess.TimeoutExpired) as e:
        log(f"universe journal-add: {e}")
        return "unavailable"
    if result.returncode == 0:
        return "ok"
    err = (result.stderr or "").strip()
    log(f"universe journal-add failed ({result.returncode}): {err}")
    if "invalid:" in err:
        return "invalid"
    return "gone" if "not found:" in err else "unavailable"


def add_entry_via_core(sid, entry_json):
    """`ok`, `invalid` (the core read the entry and refused it), `gone` (the core knows no such game or session) or `unavailable` after every try."""
    for attempt in range(1, CORE_ATTEMPTS + 1):
        outcome = _journal_add(sid, entry_json)
        if outcome != "unavailable" or attempt == CORE_ATTEMPTS:
            return outcome
        time.sleep(CORE_BACKOFF_S * attempt)
        log(f"retrying the handoff to the core ({attempt + 1}/{CORE_ATTEMPTS})")
    return "unavailable"
