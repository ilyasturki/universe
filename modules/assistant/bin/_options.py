import json
import os
import shutil
import subprocess

from accounts import LATEST, Options, Permanent, endpoint_setting, signed_in_here
from hook import load_settings, log, read_text, setting_bool, setting_str
from stream import FAST, READY, searches

JOURNAL = "journal"
ACCOUNT = ("provider", "base_url", "ollama_url", "api_key", "api_key_file")


def journal_settings():
    args = [os.environ.get("UNIVERSE_BIN") or "universe", "module", "settings", JOURNAL, "--json"]
    try:
        out = subprocess.run(args, capture_output=True, text=True, timeout=10, stdin=subprocess.DEVNULL, check=True).stdout
        return json.loads(out)
    except (OSError, ValueError, subprocess.SubprocessError) as e:
        log(f"the journal's settings could not be read: {e}")
        return {}


def found_file():
    return os.path.join(os.environ["MODULE_DATA_DIR"], "found") if os.environ.get("MODULE_DATA_DIR") else ""


def only_signed_in():
    """With no provider chosen: the one program signed in here, kept so that a second sign-in later does not take the answers away; "" when there is a choice to make."""
    kept = (read_text(found_file()) or "").strip() if found_file() else ""
    if kept and shutil.which(kept):
        return kept
    found = [p for p in ("codex", "claude") if shutil.which(p) and signed_in_here(p)]
    if len(found) != 1:
        return ""
    if found_file():
        os.makedirs(os.path.dirname(found_file()), exist_ok=True)
        with open(found_file(), "w", encoding="utf-8") as f:
            f.write(found[0])
    return found[0]


def look_again():
    if found_file() and os.path.exists(found_file()):
        os.remove(found_file())


def options():
    """The provider to ask, the journal's account and model standing in where the settings say so; its provider is "" when none is set."""
    settings = load_settings()
    model = setting_str(settings, "model", FAST)
    account = settings
    borrowed = setting_str(settings, "provider", JOURNAL) == JOURNAL
    if borrowed or model == JOURNAL:
        journal = journal_settings()
        if borrowed:
            account = {k: journal.get(k) for k in ACCOUNT}
            if setting_str(account, "provider") not in READY:
                account["provider"] = only_signed_in()
        provider = setting_str(account, "provider")
        named = provider in ("openai", "ollama") and model in (FAST, LATEST)
        if model == JOURNAL or named:
            model = setting_str(journal, "model", LATEST) if setting_str(journal, "provider") == provider else LATEST
    provider = setting_str(account, "provider")
    key = setting_str(account, "api_key")
    key_file = setting_str(account, "api_key_file")
    return Options(
        provider=provider,
        model=model,
        base_url=endpoint_setting(account),
        api_key=(read_text(key_file) or "").strip() or key if key_file else key,
        effort=setting_str(settings, "effort", "low"),
        web_search=setting_bool(settings, "web_search", True) and searches(provider, model),
        module="journal" if borrowed else "assistant",
    )


__all__ = ["FAST", "JOURNAL", "LATEST", "Permanent", "load_settings", "log", "look_again", "options", "setting_bool", "setting_str"]
