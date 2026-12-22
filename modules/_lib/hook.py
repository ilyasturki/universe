import contextlib
import json
import os
import sys

MODULE = os.path.basename(os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[0]))))


def log(msg):
    print(f"[{MODULE}] {msg}", file=sys.stderr, flush=True)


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
