"""The writing models. Each run returns the raw object of prompt.OUTPUT_SCHEMA, or raises Quota/SignedOut/Transient/Permanent."""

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

import images as img
from _common import journal_lang, log, read_json, remove, setting_str, write_json
from prompt import OUTPUT_SCHEMA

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
    attempts: int = ATTEMPTS
    image_long_edge: int = img.FRAMES_LONG_EDGE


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


def failure_messages(stdout):
    """The `turn.failed` and `error` events of `codex exec --json`; anything else on stdout is left alone."""
    out = []
    for line in (stdout or "").splitlines():
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        if not isinstance(ev, dict):
            continue
        if ev.get("type") == "turn.failed":
            out.append(str((ev.get("error") or {}).get("message") or ""))
        elif ev.get("type") == "error":
            out.append(str(ev.get("message") or ""))
    return [m for m in out if m]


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


def codex_args(model, images, schema_path, out_path, prompt, cwd, effort="high", web_search=True):
    args = [
        "codex",
        "exec",
        "--json",
        "--skip-git-repo-check",
        "--ignore-user-config",
        "--disable",
        "browser_use",
        "--disable",
        "computer_use",
        "--ephemeral",
        "-C",
        cwd,
        "-s",
        "read-only",
        "-c",
        "approval_policy=never",
    ]
    if pinned(model):
        args += ["-c", f"model={model}"]
    args += [
        "-c",
        f"model_reasoning_effort={effort}",
        "-c",
        "model_verbosity=medium",
        "-c",
        "project_doc_max_bytes=0",
        "-c",
        f"tools.web_search={'true' if web_search else 'false'}",
        "-c",
        "mcp_servers={}",
    ]
    for im in images:
        args += ["-i", im]
    args += ["--output-schema", schema_path, "-o", out_path, prompt]
    return args


# codex has no system-prompt flag, so the brief carries it.
def run_codex(opts, system, brief, images, work_dir, heartbeat=None):
    prompt = f"{system}\n\n---\n\n{brief}"
    schema_path = os.path.join(work_dir, "schema.json")
    out_path = os.path.join(work_dir, "entry.json")
    with open(schema_path, "w", encoding="utf-8") as f:
        json.dump(OUTPUT_SCHEMA, f)
    args = codex_args(opts.model, [im.file for im in images], schema_path, out_path, prompt, work_dir, opts.effort, opts.web_search)
    attempts = max(1, opts.attempts)
    last = "codex gave no usable entry"
    for attempt in range(1, attempts + 1):
        remove(out_path)
        if heartbeat:
            heartbeat()
        try:
            res = subprocess.run(args, cwd=work_dir, capture_output=True, text=True, timeout=opts.timeout_s, stdin=subprocess.DEVNULL, check=False)
        except subprocess.TimeoutExpired:
            last = f"codex timed out after {opts.timeout_s}s"
            log(f"codex attempt {attempt}/{attempts} timed out after {opts.timeout_s}s")
            continue
        except OSError as e:
            raise Permanent(f"codex could not start: {e}") from e
        if res.returncode != 0:
            failures = failure_messages(res.stdout)
            output = "\n".join(failures) if failures else f"{res.stdout or ''}\n{res.stderr or ''}"
            if LIMIT_RE.search(output):
                raise QuotaExceeded(read_limit_reset() or parse_limit_reset(output) or datetime.now() + timedelta(hours=LIMIT_FALLBACK_HOURS), "codex")
            if SIGNED_OUT_RE.search(output):
                log(f"codex refused the account: {output.strip()[-400:]}")
                raise SignedOut(SIGNED_OUT)
            last = f"codex exited {res.returncode}: {output.strip()[-200:]}"
            log(f"codex attempt {attempt}/{attempts} returned exit={res.returncode}: {output.strip()[-400:]}")
            continue
        out = read_json(out_path)
        if not out or not out.get("body"):
            last = "codex returned no structured output"
            log(f"codex attempt {attempt}/{attempts}: no usable structured output")
            continue
        return out
    raise Transient(last)


# --- Subscription CLIs ----------------------------------------------------------------------
# Each is the user's own binary, run headless as installed: its sign-in is never read or copied.


class CliError(Exception):
    """A CLI's reply that is no entry. `refused` marks one the CLI itself reported as an error, whose text is classified like a failed exit; any other is the model's own answer, which is never read for a quota or a sign-out."""

    def __init__(self, text, refused=False):
        super().__init__(text)
        self.refused = refused


@dataclass(frozen=True)
class Cli:
    provider: str
    binary: str
    login: str
    # (argv, stdin text) for one headless run; `paths` are image files, passed only when `images` is set.
    build: object
    # The entry object read from stdout, or CliError(text).
    parse: object
    images: bool = False
    # Argv of a command whose exit code says whether the account is signed in; None when the CLI has none.
    signin: tuple = ()
    # Without one, a one-word headless prompt tells a signed-out account by the CLI's own refusal; it spends a request, so only when the user asks.
    probe: tuple = ()

    def signed_out_message(self):
        return f"{self.binary} is signed out: run {self.login}"


NO_IMAGES = "You cannot be shown the images, only told about them: write from the text, and leave images.gallery empty."


def one_prompt(system, brief):
    return f"{system}\n\n---\n\n{brief}\n\n{schema_reminder()}"


def image_list(paths):
    return "Image files, in order (open each one):\n" + "\n".join(f"{i}: {p}" for i, p in enumerate(paths, 1))


def claude_build(opts, system, brief, paths, work_dir):
    args = [
        "claude",
        "-p",
        "--output-format",
        "json",
        "--json-schema",
        json.dumps(OUTPUT_SCHEMA),
        "--system-prompt",
        system,
        "--no-session-persistence",
        "--strict-mcp-config",
        "--effort",
        opts.effort,
    ]
    tools = ["Read"] + (["WebSearch"] if opts.web_search else [])
    args += ["--tools", ",".join(tools), "--allowedTools", ",".join(tools)]
    if pinned(opts.model):
        args += ["--model", opts.model]
    for folder in sorted({os.path.dirname(p) for p in paths}):
        args += ["--add-dir", folder]
    prompt = f"{brief}\n\n{image_list(paths)}" if paths else brief
    return args, prompt


def json_reply(stdout):
    try:
        reply = json.loads(stdout)
    except ValueError as e:
        raise CliError(f"not JSON: {(stdout or '').strip()[-200:]}") from e
    if not isinstance(reply, dict):
        raise CliError("not a JSON object")
    return reply


def entry_of(text):
    try:
        return parse_entry(text)
    except Transient as e:
        raise CliError(str(e)) from e


def claude_parse(stdout):
    reply = json_reply(stdout)
    if reply.get("is_error"):
        raise CliError(str(reply.get("result") or reply.get("subtype") or "claude failed"), refused=True)
    out = reply.get("structured_output")
    return out if isinstance(out, dict) and out.get("body") else entry_of(str(reply.get("result") or ""))


def antigravity_build(opts, system, brief, paths, work_dir):
    args = ["agy", "-p", one_prompt(system, brief), "--output-format", "json", "--json-schema", json.dumps(OUTPUT_SCHEMA)]
    if pinned(opts.model):
        args += ["--model", opts.model]
    return args, None


def antigravity_parse(stdout):
    reply = json_reply(stdout)
    if reply.get("status") != "SUCCESS":
        raise CliError(str(reply.get("error") or reply.get("status") or "agy failed"), refused=True)
    out = reply.get("structured_output")
    return out if isinstance(out, dict) and out.get("body") else entry_of(str(reply.get("response") or ""))


def grok_build(opts, system, brief, paths, work_dir):
    args = ["grok", "--no-auto-update", "--cwd", work_dir, "-p", one_prompt(system, brief), "--output-format", "plain"]
    if pinned(opts.model):
        args += ["-m", opts.model]
    if not opts.web_search:
        args.append("--disable-web-search")
    return args, None


def copilot_build(opts, system, brief, paths, work_dir):
    args = ["copilot", "-p", one_prompt(system, brief), "-s", "--no-ask-user", "--no-auto-update"]
    if pinned(opts.model):
        args += ["--model", opts.model]
    for path in paths:
        args += ["--attachment", path]
    return args, None


def vibe_build(opts, system, brief, paths, work_dir):
    args = ["vibe", "-p", one_prompt(system, brief), "--output", "text"]
    if pinned(opts.model):
        args += ["--model", opts.model]
    return args, None


def text_parse(stdout):
    return entry_of(stdout or "")


CLIS = {
    c.provider: c
    for c in (
        Cli("claude", "claude", "claude auth login", claude_build, claude_parse, images=True, signin=("claude", "auth", "status")),
        Cli("antigravity", "agy", "agy login", antigravity_build, antigravity_parse, signin=("agy", "login", "--status")),
        Cli("grok", "grok", "grok login", grok_build, text_parse, probe=("grok", "--no-auto-update", "-p", "Reply with ok.", "--output-format", "plain")),
        Cli(
            "copilot",
            "copilot",
            "copilot login",
            copilot_build,
            text_parse,
            images=True,
            probe=("copilot", "-p", "Reply with ok.", "-s", "--no-ask-user", "--no-auto-update"),
        ),
        Cli("vibe", "vibe", "vibe --setup", vibe_build, text_parse, probe=("vibe", "-p", "Reply with ok.", "--output", "text")),
    )
}


def cli_limit_reset(output):
    m = BAR_RESET_RE.search(output)
    if m:
        return datetime.fromtimestamp(int(m.group(1)))
    return parse_limit_reset(output) or datetime.now() + timedelta(hours=LIMIT_FALLBACK_HOURS)


def run_cli(cli, opts, system, brief, images, work_dir, heartbeat=None):
    paths = [im.file for im in images] if cli.images else []
    if not cli.images:
        brief = f"{brief}\n\n{NO_IMAGES}"
    args, stdin = cli.build(opts, system, brief, paths, work_dir)
    attempts = max(1, opts.attempts)
    last = f"{cli.binary} gave no usable entry"
    for attempt in range(1, attempts + 1):
        if heartbeat:
            heartbeat()
        try:
            res = subprocess.run(
                args,
                cwd=work_dir,
                capture_output=True,
                text=True,
                timeout=opts.timeout_s,
                input=stdin,
                stdin=None if stdin is not None else subprocess.DEVNULL,
                check=False,
            )
        except subprocess.TimeoutExpired:
            last = f"{cli.binary} timed out after {opts.timeout_s}s"
            log(f"{cli.binary} attempt {attempt}/{attempts} timed out after {opts.timeout_s}s")
            continue
        except OSError as e:
            raise Permanent(f"{cli.binary} could not start: {e}") from e
        failure = ""
        answer = ""
        if res.returncode == 0:
            try:
                return cli.parse(res.stdout)
            except CliError as e:
                failure, answer = (str(e), "") if e.refused else ("", str(e))
        else:
            try:
                cli.parse(res.stdout)
            except CliError as e:
                failure = str(e)
            failure = f"{failure}\n{res.stderr or ''}".strip() or (res.stdout or "").strip()
        if CLI_LIMIT_RE.search(failure):
            raise QuotaExceeded(cli_limit_reset(failure), cli.provider)
        if CLI_SIGNED_OUT_RE.search(failure):
            log(f"{cli.binary} refused the account: {failure[-400:]}")
            raise SignedOut(cli.signed_out_message())
        failure = failure or answer
        last = f"{cli.binary} exited {res.returncode}: {failure[-200:]}"
        log(f"{cli.binary} attempt {attempt}/{attempts}: {failure[-400:]}")
    raise Transient(last)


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

JSON_SCHEMA_NAME = "journal_entry"
# Inline images are base64 in the request body; past this the endpoint refuses the payload.
PAYLOAD_BUDGET_BYTES = 20 * 1024 * 1024
JPEG_QUALITY = 5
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
        raise Permanent("no API key: set journal.api_key or journal.api_key_file (a local endpoint such as Ollama needs none)")
    return key


def endpoint(opts, path):
    base = (opts.base_url or "").strip().rstrip("/")
    if not base:
        raise Permanent("no API endpoint: set journal.base_url")
    return f"{base}{path}"


def data_url(path):
    with open(path, "rb") as f:
        return "data:image/jpeg;base64," + base64.b64encode(f.read()).decode("ascii")


def inline_images(images, work_dir, long_edge):
    """Every image re-encoded to JPEG and base64'd; the least useful frames go when the payload is too big."""
    if not images:
        return []
    out_dir = os.path.join(work_dir, "inline")
    os.makedirs(out_dir, exist_ok=True)
    urls = []
    for i, im in enumerate(images, 1):
        jpeg = img.as_jpeg(im.file, os.path.join(out_dir, f"i_{i:03d}.jpg"), long_edge, JPEG_QUALITY)
        if not jpeg:
            log(f"could not encode {os.path.basename(im.file)} for the request; leaving it out")
            continue
        urls.append((im, data_url(jpeg)))
    while len(urls) > 1 and sum(len(u) for _, u in urls) > PAYLOAD_BUDGET_BYTES:
        frames = [i for i, (im, _) in enumerate(urls) if im.kind == "frame"]
        drop = frames[len(frames) // 2] if frames else len(urls) // 2
        urls.pop(drop)
        log(f"payload over {PAYLOAD_BUDGET_BYTES // (1024 * 1024)} MB; feeding {len(urls)} image(s) instead")
    return urls


def chat_payload(opts, system, brief, urls, schema=True):
    content = [{"type": "text", "text": brief}]
    content += [{"type": "image_url", "image_url": {"url": url}} for _, url in urls]
    payload = {
        "model": opts.model,
        "messages": [{"role": "system", "content": system}, {"role": "user", "content": content}],
        "response_format": {"type": "json_schema", "json_schema": {"name": JSON_SCHEMA_NAME, "strict": True, "schema": OUTPUT_SCHEMA}}
        if schema
        else {"type": "json_object"},
    }
    if opts.effort:
        payload["reasoning_effort"] = opts.effort
    if opts.web_search:
        payload["web_search_options"] = {}
    return payload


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


def post_json(url, key, payload, timeout_s, provider="openai"):
    """The decoded reply, or a raised Quota/Transient/Permanent telling the caller what kind of failure it was."""
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        method="POST",
        headers={"Content-Type": "application/json", "Accept": "application/json", **({"Authorization": f"Bearer {key}"} if key else {})},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout_s) as res:
            return json.loads(res.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace")
        message = error_message(body)
        if e.code == 429:
            raise QuotaExceeded(quota_until(body, dict(e.headers or {})), provider) from e
        if e.code in (401, 403):
            raise Permanent(f"the endpoint refused the key ({e.code}): {message}") from e
        if e.code in (400, 404, 422):
            raise Permanent(f"the endpoint refused the request ({e.code}): {message}") from e
        raise Transient(f"the endpoint answered {e.code}: {message}") from e
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise Transient(f"the endpoint could not be reached: {e}") from e
    except ValueError as e:
        raise Transient(f"the endpoint answered with something other than JSON: {e}") from e


def unsupported_field(message):
    """The optional payload field an endpoint says it does not know, so the next try can go without it."""
    low = (message or "").lower()
    for field in OPTIONAL_FIELDS:
        if field in low:
            return field
    if "json_schema" in low or "response_format" in low:
        return "response_format"
    return None


def content_of(reply):
    choices = (reply or {}).get("choices") or []
    message = (choices[0] or {}).get("message") if choices else None
    if not isinstance(message, dict):
        raise Transient("the endpoint answered without a message")
    if message.get("refusal"):
        raise Transient(f"the model refused: {str(message['refusal'])[:200]}")
    text = message.get("content")
    if isinstance(text, list):  # some endpoints answer in parts
        text = "".join(part.get("text", "") for part in text if isinstance(part, dict))
    if not text or not str(text).strip():
        raise Transient("the endpoint answered with an empty message")
    return str(text)


def parse_entry(text):
    text = text.strip()
    if text.startswith("```"):
        text = re.sub(r"^```[a-zA-Z]*\n?", "", text)
        text = re.sub(r"\n?```$", "", text).strip()
    try:
        out = json.loads(text)
    except ValueError as e:
        raise Transient(f"the model's answer is not JSON: {e}") from e
    if not isinstance(out, dict) or not out.get("body"):
        raise Transient("the model's answer has no body")
    return out


def run_openai(opts, system, brief, images, work_dir, heartbeat=None):
    if not pinned(opts.model):
        raise Permanent("no model set: this provider needs one named in the journal's settings")
    key = api_key(opts)
    url = endpoint(opts, "/chat/completions")
    urls = inline_images(images, work_dir, opts.image_long_edge)
    dropped = set()

    def payload():
        schema = "response_format" not in dropped
        body = chat_payload(opts, system if schema else f"{system}\n\n{schema_reminder()}", brief, urls, schema=schema)
        for field in dropped - {"response_format"}:  # that one is downgraded, not removed: the answer still has to be JSON
            body.pop(field, None)
        return body

    attempts = max(1, opts.attempts)
    tries = 0
    last = "the endpoint gave no usable entry"
    while tries < attempts:
        if heartbeat:
            heartbeat()
        try:
            return parse_entry(content_of(post_json(url, key, payload(), opts.timeout_s, opts.provider)))
        except Permanent as e:
            # An endpoint that does not know an optional field says so: drop it and ask again, rather than losing the session.
            field = unsupported_field(str(e))
            if not field or field in dropped:
                raise
            dropped.add(field)
            log(f"the endpoint does not take {field}; asking again without it")
        except Transient as e:
            tries += 1
            last = str(e)
            log(f"{opts.provider} attempt {tries}/{attempts}: {last}")
    raise Transient(last)


def schema_reminder():
    return (
        "Answer with JSON only, no prose around it, exactly this shape: "
        '{"title": string, "body": string, "next": string, '
        '"images": {"gallery": [int], "unusable": [int]}, '
        '"memory": {"synopsis": string, "entities": {"characters": [string], "places": [string], "bosses": [string]}, '
        '"language": string, "profile": "narrative" | "arcade"}}.'
    )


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


def run_stub(title, images, forced_lang=None):
    n = len(images)
    return {
        "title": f"Stub session of {title}",
        "body": (
            f"You played {title} for a while and the stub provider watched {n} image(s).\n\n"
            "- **Main quest:** Reached the first checkpoint.\n"
            "- **Exploration:** Looked at every image — all of them."
        ),
        "next": "Resume at the first checkpoint and keep going.",
        "images": {"gallery": list(range(1, n + 1)), "unusable": []},
        "memory": {
            "synopsis": f"The player started {title} and reached the first checkpoint.",
            "entities": {"characters": ["Stub Hero"], "places": ["First Checkpoint"], "bosses": []},
            "language": journal_lang(forced_lang),
            "profile": "arcade",
        },
    }


def check_signed_in(opts):
    """Raises SignedOut before any work when codex's account refuses; nothing when it cannot say, the run will."""
    cli = CLIS.get(opts.provider)
    if cli and cli_signed_in(cli)[0] is False:
        raise SignedOut(cli.signed_out_message())
    if opts.provider == "codex" and codex_signed_in()[0] is False:
        raise SignedOut(SIGNED_OUT)


def generate(opts, *, title, system, brief, images, work_dir, forced_lang=None, heartbeat=None):
    if opts.provider == "stub":
        return run_stub(title, images, forced_lang)
    if opts.provider == "codex":
        return run_codex(opts, system, brief, images, work_dir, heartbeat)
    if opts.provider in CLIS:
        return run_cli(CLIS[opts.provider], opts, system, brief, images, work_dir, heartbeat)
    if opts.provider in ("openai", "ollama"):
        return run_openai(opts, system, brief, images, work_dir, heartbeat)
    raise Permanent(f"unknown writing model {opts.provider!r}")
