import base64
import json
import os
import re
import select
import subprocess
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import datetime, timedelta

from hook import log, read_json, setting_str, write_json
from pictures import LONG_EDGE

# A 20-image session measured 159 s; course-based games with one web lookup per level passed 420 s.
TIMEOUT_S = 900
ATTEMPTS = 2
# The quota wall lasts days; transient failures ("Reconnecting") must stay on the retry path.
LIMIT_RE = re.compile(r"hit your usage limit", re.IGNORECASE)
LIMIT_FALLBACK_HOURS = 6
# Signed out and a spent refresh token both fail the turn or the account read this way; only `codex login` ends it.
SIGNED_OUT_RE = re.compile(r"\b401\b|unauthori[sz]ed|authentication required", re.IGNORECASE)
SIGNED_OUT = "codex is signed out: run codex login"
# What the other CLIs print when the account refuses; their own words, in no one language.
CLI_SIGNED_OUT_RE = re.compile(
    SIGNED_OUT_RE.pattern
    + r"|not (?:logged|signed) in|signed out|please (?:run )?/?login|run `?\w+ (?:auth )?login|login required|not authenticated|authentication (?:failed|error)|invalid (?:api key|token|credentials)",
    re.IGNORECASE,
)
CLI_LIMIT_RE = re.compile(r"usage limit|rate.?limit|quota|too many requests|\b429\b|limit reached|resource_exhausted|out of (?:credits|usage)", re.IGNORECASE)
# claude prints the reset as Unix seconds after a bar: "Claude AI usage limit reached|1760000000".
BAR_RESET_RE = re.compile(r"limit reached\|(\d{9,11})", re.IGNORECASE)
PROVIDERS = ("codex", "claude", "antigravity", "grok", "copilot", "vibe", "openai", "ollama", "stub")
OLLAMA_URL = "http://localhost:11434/v1"
# The model setting's value for Codex's own default, which follows its new models; an empty one means the same.
LATEST = "latest"
# While Codex cannot list a model's own, and for the OpenAI-compatible API, which has no way to say.
EFFORTS = ["low", "medium", "high"]


class QuotaExceeded(Exception):
    """The account's window is spent: nothing to try until `until`."""

    def __init__(self, until, provider):
        super().__init__(f"{provider} usage limit until {until}")
        self.until = until
        self.provider = provider


class SignedOut(Exception):
    """The account refused the request: nothing to try until the user signs in again."""


class Transient(Exception):
    """The try failed for a reason that may not repeat: worth another run later."""


class Unreachable(Transient):
    """The provider could not be reached at all."""


class Permanent(Exception):
    """The setup is wrong (no key, unknown model, missing binary): a retry changes nothing."""


@dataclass
class Options:
    provider: str = ""
    model: str = ""
    base_url: str = ""
    api_key: str = ""
    effort: str = "high"
    web_search: bool = True
    timeout_s: int = TIMEOUT_S
    module: str = "journal"
    attempts: int = ATTEMPTS
    image_long_edge: int = LONG_EDGE


_MONTHS = {m: i for i, m in enumerate(["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"], 1)}
_RESET_RE = re.compile(r"try again at ([A-Za-z]+) (\d{1,2})(?:st|nd|rd|th)?,? (\d{4}),? (\d{1,2}):(\d{2})(?: ?([AP]M))?", re.IGNORECASE)


# codex's own account API, one-shot over stdio: the reset instant, where the message only carries a same-day time or "later".
APP_SERVER_TIMEOUT_S = 15


def read_limit_reset(timeout_s=APP_SERVER_TIMEOUT_S):
    """When the exhausted window resets, from `account/rateLimits/read`; None when codex cannot say."""
    reply = app_server("account/rateLimits/read", timeout_s)
    return limit_reset_from(reply.get("result")) if reply else None


def codex_signed_in(timeout_s=APP_SERVER_TIMEOUT_S):
    """(signed in, detail), None when codex cannot say. The rate limits ask the account; `account/read` passes a spent token."""
    reply = app_server("account/rateLimits/read", timeout_s)
    if not reply:
        return None, "codex gave no answer"
    if "result" in reply:
        return True, "signed in"
    message = str((reply.get("error") or {}).get("message") or "")
    log(f"codex account: {message}")
    if SIGNED_OUT_RE.search(message):
        return False, "signed out"
    return None, (message.splitlines() or ["codex gave no answer"])[0][:160]


def pinned(model):
    return "" if model == LATEST else model


def app_server(method, timeout_s=APP_SERVER_TIMEOUT_S):
    """codex's reply to one account request, or None."""
    try:
        proc = subprocess.Popen(
            ["codex", "app-server", "--listen", "stdio://"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0
        )
    except OSError as e:
        log(f"codex app-server could not start: {e}")
        return None
    assert proc.stdin is not None and proc.stdout is not None
    try:
        for msg in (
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": {"clientInfo": {"name": "universe-journal", "title": "Universe", "version": "0.0.2"}},
            },
            {"jsonrpc": "2.0", "method": "initialized", "params": {}},
            {"jsonrpc": "2.0", "id": 2, "method": method, "params": {}},
        ):
            proc.stdin.write((json.dumps(msg) + "\n").encode())
        proc.stdin.flush()
        # Unbuffered reads: with a buffered pipe, lines already read ahead would leave select() waiting on an empty fd
        deadline = datetime.now() + timedelta(seconds=timeout_s)
        pending = b""
        while (remaining := (deadline - datetime.now()).total_seconds()) > 0:
            if not select.select([proc.stdout], [], [], remaining)[0]:
                break
            chunk = os.read(proc.stdout.fileno(), 65536)
            if not chunk:
                break
            pending += chunk
            while b"\n" in pending:
                line, pending = pending.split(b"\n", 1)
                try:
                    reply = json.loads(line)
                except ValueError:
                    continue
                if isinstance(reply, dict) and reply.get("id") == 2:
                    return reply
        log(f"codex app-server gave no {method} in time")
        return None
    except (OSError, ValueError) as e:
        log(f"codex app-server: {e}")
        return None
    finally:
        # End of input stops it cleanly: a kill in the middle of a token refresh could leave auth.json a spent token.
        try:
            proc.stdin.close()
            proc.wait(timeout=2)
        except (OSError, subprocess.TimeoutExpired):
            proc.kill()


def limit_reset_from(result):
    """The latest reset among the windows at 100 %: every one of them has to pass before a request goes through."""
    limits = (result or {}).get("rateLimits") or {}
    windows = [w for w in (limits.get("primary"), limits.get("secondary")) if isinstance(w, dict) and w.get("resetsAt")]
    exhausted = [w for w in windows if (w.get("usedPercent") or 0) >= 100]
    if not exhausted:
        return None
    return datetime.fromtimestamp(max(w["resetsAt"] for w in exhausted))


# Codex prints the reset in English whatever the locale; strptime %b/%p would not.
def parse_limit_reset(text):
    m = _RESET_RE.search(text or "")
    if not m:
        return None
    month = _MONTHS.get(m.group(1)[:3].lower())
    if not month:
        return None
    hour = int(m.group(4)) % 12 if m.group(6) else int(m.group(4))
    if m.group(6) and m.group(6).upper() == "PM":
        hour += 12
    try:
        return datetime(int(m.group(3)), month, int(m.group(2)), hour, int(m.group(5)))
    except ValueError:
        return None


# Each is the user's own binary, run headless as installed: its sign-in is never read or copied.
@dataclass(frozen=True)
class Cli:
    provider: str
    binary: str
    login: str
    images: bool = False
    # Argv of a command whose exit code says whether the account is signed in; None when the CLI has none.
    signin: tuple = ()
    # Without one, a one-word headless prompt tells a signed-out account by the CLI's own refusal; it spends a request, so only when the user asks.
    probe: tuple = ()

    def signed_out_message(self):
        return f"{self.binary} is signed out: run {self.login}"


CLIS = {
    c.provider: c
    for c in (
        Cli("claude", "claude", "claude auth login", images=True, signin=("claude", "auth", "status")),
        Cli("antigravity", "agy", "agy login", signin=("agy", "login", "--status")),
        Cli("grok", "grok", "grok login", probe=("grok", "--no-auto-update", "-p", "Reply with ok.", "--output-format", "plain")),
        Cli("copilot", "copilot", "copilot login", images=True, probe=("copilot", "-p", "Reply with ok.", "-s", "--no-ask-user", "--no-auto-update")),
        Cli("vibe", "vibe", "vibe --setup", probe=("vibe", "-p", "Reply with ok.", "--output", "text")),
    )
}


def cli_limit_reset(output):
    m = BAR_RESET_RE.search(output)
    if m:
        return datetime.fromtimestamp(int(m.group(1)))
    return parse_limit_reset(output) or datetime.now() + timedelta(hours=LIMIT_FALLBACK_HOURS)


def signed_in_here(provider):
    """Whether its program says it holds a sign-in, without asking the account: enough to choose it, about 0.1 s."""
    if provider != "codex":
        return cli_signed_in(CLIS[provider])[0] is True
    try:
        return (
            subprocess.run(["codex", "login", "status"], capture_output=True, timeout=APP_SERVER_TIMEOUT_S, stdin=subprocess.DEVNULL, check=False).returncode
            == 0
        )
    except (OSError, subprocess.TimeoutExpired):
        return False


def cli_signed_in(cli, timeout_s=APP_SERVER_TIMEOUT_S, probe=False):
    """(signed in, detail), None when the CLI has no check or cannot say. The probe costs a request: only with `probe`, which the user asks for."""
    if not cli.signin and not (probe and cli.probe):
        return None, "no sign-in check"
    try:
        res = subprocess.run(list(cli.signin or cli.probe), capture_output=True, text=True, timeout=timeout_s, stdin=subprocess.DEVNULL, check=False)
    except (OSError, subprocess.TimeoutExpired) as e:
        return None, f"{cli.binary} gave no answer: {e}"
    if cli.provider == "claude":
        try:
            logged = json.loads(res.stdout).get("loggedIn")
        except (ValueError, AttributeError):
            return None, f"{cli.binary} gave no answer"
        return (True, "signed in") if logged else (False, "signed out")
    if not cli.signin:
        if res.returncode == 0:
            return True, "signed in"
        if CLI_SIGNED_OUT_RE.search(f"{res.stdout}\n{res.stderr}"):
            return False, "signed out"
        return None, f"{cli.binary} refused the probe for another reason"
    return (True, "signed in") if res.returncode == 0 else (False, "signed out")


# --- OpenAI-compatible endpoint -------------------------------------------------------------

# Fields an endpoint may not know: dropped one by one when it says so, rather than failing the session.
OPTIONAL_FIELDS = ("web_search_options", "reasoning_effort")
RETRY_AFTER_RE = re.compile(r"(?:try again|retry) in (\d+(?:\.\d+)?)\s*(ms|s|m|h)", re.IGNORECASE)
SPENT_RE = re.compile(r"insufficient_quota|billing|credit|exceeded your current quota", re.IGNORECASE)
RATE_LIMIT_MINUTES = 10
SPENT_HOURS = 12


def is_local(url):
    return (urllib.parse.urlparse(url or "").hostname or "") in ("localhost", "127.0.0.1", "::1")


def endpoint_setting(settings):
    """The address `provider` talks to: Ollama's own setting, else the OpenAI-compatible one."""
    if setting_str(settings, "provider") == "ollama":
        return setting_str(settings, "ollama_url", OLLAMA_URL)
    return setting_str(settings, "base_url")


def api_key(opts):
    key = (opts.api_key or "").strip()
    if not key and opts.provider != "ollama" and not is_local(opts.base_url):
        raise Permanent(f"no API key: set {opts.module}.api_key or {opts.module}.api_key_file (a local endpoint such as Ollama needs none)")
    return key


def endpoint(opts, path):
    base = (opts.base_url or "").strip().rstrip("/")
    if not base:
        raise Permanent(f"no API endpoint: set {opts.module}.base_url")
    return f"{base}{path}"


def data_url(path):
    with open(path, "rb") as f:
        return "data:image/jpeg;base64," + base64.b64encode(f.read()).decode("ascii")


def quota_until(body, headers):
    retry_after = (headers or {}).get("Retry-After") or ""
    if retry_after.strip().isdigit():
        return datetime.now() + timedelta(seconds=int(retry_after.strip()))
    m = RETRY_AFTER_RE.search(body or "")
    if m:
        scale = {"ms": 1 / 1000, "s": 1, "m": 60, "h": 3600}[m.group(2).lower()]
        return datetime.now() + timedelta(seconds=float(m.group(1)) * scale)
    hours = SPENT_HOURS if SPENT_RE.search(body or "") else 0
    return datetime.now() + (timedelta(hours=hours) if hours else timedelta(minutes=RATE_LIMIT_MINUTES))


def error_message(body):
    try:
        data = json.loads(body)
    except ValueError:
        return (body or "").strip()[:300]
    err = data.get("error") if isinstance(data, dict) else None
    if isinstance(err, dict):
        return str(err.get("message") or err)[:300]
    return str(err or data)[:300]


def http_failure(e, provider, body=None):
    """The Quota/Transient/Permanent an endpoint's HTTPError stands for; `body` when it was read already."""
    body = e.read().decode("utf-8", "replace") if body is None else body
    message = error_message(body)
    if e.code == 429:
        return QuotaExceeded(quota_until(body, dict(e.headers or {})), provider)
    if e.code in (401, 403):
        return Permanent(f"the endpoint refused the key ({e.code}): {message}")
    if e.code in (400, 404, 422):
        return Permanent(f"the endpoint refused the request ({e.code}): {message}")
    return Transient(f"the endpoint answered {e.code}: {message}")


def unsupported_field(message):
    """The optional payload field an endpoint says it does not know, so the next try can go without it."""
    low = (message or "").lower()
    # Ollama's words for a model that does not reason.
    if "does not support thinking" in low:
        return "reasoning_effort"
    for field in OPTIONAL_FIELDS:
        if field in low:
            return field
    if "json_schema" in low or "response_format" in low:
        return "response_format"
    return None


def openai_models(opts, data_dir=""):
    """The endpoint's model ids for the settings page: the last list it gave while it cannot say, else none."""
    cache = os.path.join(data_dir, "models.json") if data_dir else ""
    try:
        req = urllib.request.Request(
            endpoint(opts, "/models"), headers={"Accept": "application/json", **({"Authorization": f"Bearer {key}"} if (key := api_key(opts)) else {})}
        )
        with urllib.request.urlopen(req, timeout=15) as res:
            data = json.loads(res.read().decode("utf-8"))
    except (Permanent, urllib.error.URLError, urllib.error.HTTPError, TimeoutError, OSError, ValueError) as e:
        log(f"{getattr(opts, 'base_url', '')}/models failed: {e}")
        kept = read_json(cache) if cache else None
        return kept if isinstance(kept, list) else []
    rows = data.get("data") if isinstance(data, dict) else data
    ids = sorted(str(r["id"]) for r in rows or [] if isinstance(r, dict) and r.get("id"))
    if cache and ids:
        write_json(cache, ids)
    return ids


def codex_catalog():
    """codex's listed models, in its order, each with `isDefault` and its `supportedReasoningEfforts`."""
    reply = app_server("model/list")
    rows = ((reply or {}).get("result") or {}).get("data")
    if not isinstance(rows, list):
        log(f"codex model/list gave no models: {(reply or {}).get('error') or 'no answer'}")
        return []
    return [r for r in rows if isinstance(r, dict) and r.get("model") and not r.get("hidden")]


def models(opts, data_dir=""):
    if opts.provider == "codex":
        return [LATEST] + [r["model"] for r in codex_catalog()]
    if opts.provider in ("openai", "ollama"):
        return openai_models(opts, data_dir)
    if opts.provider == "claude":
        return [LATEST, "opus", "sonnet", "haiku"]
    if opts.provider in CLIS:
        return [LATEST]
    return []


def efforts(opts):
    """The chosen model's reasoning efforts, Latest's being those of Codex's default."""
    if opts.provider == "claude":
        return ["low", "medium", "high", "xhigh", "max"]
    if opts.provider != "codex":
        return EFFORTS
    model = pinned(opts.model)
    row = next((r for r in codex_catalog() if (r["model"] == model if model else r.get("isDefault"))), None)
    listed = [e.get("reasoningEffort") for e in (row or {}).get("supportedReasoningEfforts") or [] if isinstance(e, dict)]
    return [e for e in listed if e] or EFFORTS


def check_signed_in(opts):
    """Raises SignedOut before any work when codex's account refuses; nothing when it cannot say, the run will."""
    cli = CLIS.get(opts.provider)
    if cli and cli_signed_in(cli)[0] is False:
        raise SignedOut(cli.signed_out_message())
    if opts.provider == "codex" and codex_signed_in()[0] is False:
        raise SignedOut(SIGNED_OUT)
