"""One question answered as it is written. `answer` returns the whole text, or raises Quota/SignedOut/Unreachable/Transient/Permanent."""

import base64
import codecs
import contextlib
import ctypes
import json
import os
import re
import signal
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta

from accounts import (
    CLI_LIMIT_RE,
    CLI_SIGNED_OUT_RE,
    CLIS,
    LATEST,
    LIMIT_FALLBACK_HOURS,
    SIGNED_OUT,
    Permanent,
    QuotaExceeded,
    SignedOut,
    Transient,
    Unreachable,
    api_key,
    cli_limit_reset,
    data_url,
    endpoint,
    error_message,
    http_failure,
    parse_limit_reset,
    read_limit_reset,
    unsupported_field,
)
from hook import log

FAST = "fast"
NETWORK_RE = re.compile(
    r"ECONN\w+|ENOTFOUND|EAI_AGAIN|ETIMEDOUT|EHOSTUNREACH|ENETUNREACH|unable to connect|connection (?:refused|reset|error|timed out|closed)"
    r"|could not resolve|network (?:error|is unreachable)|error sending request|dns error|fetch failed|routing discovery failed|stream disconnected",
    re.IGNORECASE,
)
NO_PICTURE_RE = re.compile(r"image|vision|multimodal", re.IGNORECASE)
PR_SET_PDEATHSIG = 1
# Short of the 2 s the core gives the group: a client told to end saves the token it was refreshing.
GROUP_GRACE_S = 0.5
SOURCES_SHOWN = 4


class Events:
    """What `answer` reports on the way: subclassed by the hook that prints it."""

    def __init__(self):
        self.text = ""
        self.found = {}
        self.said = ("", "")

    def emit(self, event, **fields):
        raise NotImplementedError

    def start(self, model, sees):
        self.emit("start", model=model, sees=sees)
        self.status("thinking")

    def status(self, doing, detail=""):
        if (doing, detail) != self.said:
            self.said = (doing, detail)
            self.emit("status", doing=doing, detail=detail)

    def delta(self, text):
        if text:
            self.said = ("", "")
            self.text += text
            self.emit("delta", text=text)

    def paragraph(self):
        if self.text and not self.text.endswith("\n\n"):
            self.delta("\n\n")

    def page(self, url, title=""):
        if url.startswith(("http://", "https://")) and not self.found.get(url):
            self.found[url] = title.strip()

    def sources(self):
        """The pages the answer links, else the first the search gave."""
        linked = [u for u in self.found if u in self.text]
        return [{"title": self.found[u] or u, "url": u} for u in linked or list(self.found)[:SOURCES_SHOWN]]


LIBC = ctypes.CDLL(None)


def ends_with_its_group():
    """The hook called off, or its core gone: everything it started goes with it, a wrapper's own children too."""
    if os.getpgrp() != os.getpid():
        return

    def end(*_):
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        os.killpg(0, signal.SIGTERM)
        time.sleep(GROUP_GRACE_S)
        os.killpg(0, signal.SIGKILL)

    signal.signal(signal.SIGTERM, end)
    LIBC.prctl(PR_SET_PDEATHSIG, signal.SIGTERM)


def _dies_with_parent():
    LIBC.prctl(PR_SET_PDEATHSIG, signal.SIGKILL)


@contextlib.contextmanager
def running(args, work_dir, stdin=subprocess.PIPE, env=None):
    """The program and what it writes on stderr, both gone at the end."""
    with tempfile.TemporaryFile() as errors:
        try:
            proc = subprocess.Popen(
                args,
                cwd=work_dir,
                stdin=stdin,
                stdout=subprocess.PIPE,
                stderr=errors,
                env={**os.environ, **(env or {})},
                preexec_fn=_dies_with_parent,  # noqa: PLW1509
            )
        except OSError as e:
            raise Permanent(f"{args[0]} could not start: {e}") from e

        def stderr():
            errors.seek(0)
            return errors.read().decode("utf-8", "replace").strip()

        try:
            yield proc, stderr
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    proc.kill()
            proc.wait()


def cli_failure(cli, output):
    if CLI_LIMIT_RE.search(output):
        return QuotaExceeded(cli_limit_reset(output), cli.provider)
    if CLI_SIGNED_OUT_RE.search(output):
        return SignedOut(cli.signed_out_message())
    if NETWORK_RE.search(output):
        return Unreachable(output[-300:])
    return Transient(output[-300:] or f"{cli.binary} gave no answer")


def json_lines(pipe):
    for line in pipe:
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if isinstance(event, dict):
            yield event


# --- Claude ---------------------------------------------------------------------------------


def claude_args(opts, system):
    tools = "WebSearch" if opts.web_search else ""
    args = ["claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose"]
    args += ["--system-prompt", system, "--tools", tools, "--allowedTools", tools, "--effort", opts.effort]
    args += ["--no-session-persistence", "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands"]
    model = {FAST: "sonnet", LATEST: ""}.get(opts.model, opts.model)
    return args + (["--model", model] if model else [])


def claude_pages(content):
    if isinstance(content, list):
        content = "".join(str(part.get("text") or "") for part in content if isinstance(part, dict))
    start = str(content or "").find("Links: [")
    if start < 0:
        return []
    try:
        rows, _ = json.JSONDecoder().raw_decode(content, start + len("Links: "))
    except ValueError:
        return []
    return [r for r in rows if isinstance(r, dict) and r.get("url")]


def ask_claude(opts, system, text, picture, work_dir, on):
    cli = CLIS["claude"]
    content = [{"type": "text", "text": text}]
    if picture:
        with open(picture, "rb") as f:
            data = base64.b64encode(f.read()).decode("ascii")
        content.insert(0, {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": data}})
    reset = None
    env = {"CLAUDE_CODE_MAX_RETRIES": "1", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"}
    with running(claude_args(opts, system), work_dir, env=env) as (proc, stderr):
        assert proc.stdin and proc.stdout
        with contextlib.suppress(BrokenPipeError):
            proc.stdin.write((json.dumps({"type": "user", "message": {"role": "user", "content": content}}) + "\n").encode())
            proc.stdin.close()
        for event in json_lines(proc.stdout):
            kind = event.get("type")
            if kind == "system" and event.get("subtype") == "init":
                on.start(str(event.get("model") or opts.model), True)
            elif kind == "stream_event":
                inner = event.get("event") or {}
                block, delta = inner.get("content_block") or {}, inner.get("delta") or {}
                if inner.get("type") == "content_block_start" and block.get("type") == "text":
                    on.paragraph()
                elif inner.get("type") == "content_block_start" and block.get("type") == "thinking":
                    on.status("thinking")
                elif delta.get("type") == "text_delta":
                    on.delta(str(delta.get("text") or ""))
            elif kind in ("assistant", "user"):
                blocks = (event.get("message") or {}).get("content")
                for block in blocks if isinstance(blocks, list) else []:
                    if block.get("type") == "tool_use":
                        on.status("searching", str((block.get("input") or {}).get("query") or ""))
                    elif block.get("type") == "tool_result":
                        for row in claude_pages(block.get("content")):
                            on.page(str(row["url"]), str(row.get("title") or ""))
            elif kind == "rate_limit_event":
                info = event.get("rate_limit_info") or {}
                if info.get("status") == "rejected" and info.get("resetsAt"):
                    reset = datetime.fromtimestamp(info["resetsAt"])
            elif kind == "result":
                if not event.get("is_error"):
                    return
                output = str(event.get("result") or event.get("subtype") or "")
                if reset:
                    raise QuotaExceeded(reset, cli.provider)
                raise cli_failure(cli, output)
        proc.wait()
        raise cli_failure(cli, stderr())


# --- Codex ----------------------------------------------------------------------------------

# The model answers from the question and the web: nothing that reads this computer or acts on an account stays on.
CODEX_OFF = (
    "apps",
    "browser_use",
    "browser_use_external",
    "computer_use",
    "goals",
    "hooks",
    "image_generation",
    "memories",
    "multi_agent",
    "plugins",
    "shell_snapshot",
    "shell_tool",
    "sleep_tool",
    "tool_suggest",
    "unified_exec",
    "view_image",
)
CODEX_FAST = ("-terra", "-luna", "-mini")
CODEX_LIMITS = (
    "usageLimitExceeded",
    "apiKeySpendLimitExceeded",
    "projectSpendLimitExceeded",
    "organizationSpendLimitExceeded",
    "gatewaySpendLimitExceeded",
    "rateLimitExceeded",
)
CODEX_NETWORK = ("httpConnectionFailed", "responseStreamConnectionFailed", "responseStreamDisconnected", "responseTooManyFailedAttempts")
# It says "Reconnecting" five times over some 14 s before giving up.
CODEX_RECONNECTS = 2


class CodexServer:
    def __init__(self, proc):
        self.proc = proc
        self.lines = json_lines(proc.stdout)
        self.sent = 0

    def send(self, method, params, notify=False):
        message = {"jsonrpc": "2.0", "method": method, "params": params}
        if not notify:
            self.sent += 1
            message["id"] = self.sent
        with contextlib.suppress(BrokenPipeError):
            self.proc.stdin.write((json.dumps(message) + "\n").encode())
            self.proc.stdin.flush()

    def call(self, method, params):
        self.send(method, params)
        for reply in self.lines:
            if reply.get("id") == self.sent and "method" not in reply:
                if "error" in reply:
                    raise codex_failure(reply["error"] or {})
                return reply.get("result") or {}
        raise Transient("codex ended before it answered")


def codex_failure(error):
    message = "\n".join(str(error[k]) for k in ("message", "additionalDetails") if error.get(k))
    info = error.get("codexErrorInfo")
    kind = next(iter(info)) if isinstance(info, dict) and info else info
    if kind in CODEX_LIMITS or CLI_LIMIT_RE.search(message):
        until = read_limit_reset() or parse_limit_reset(message) or datetime.now() + timedelta(hours=LIMIT_FALLBACK_HOURS)
        return QuotaExceeded(until, "codex")
    if kind == "unauthorized" or CLI_SIGNED_OUT_RE.search(message):
        return SignedOut(SIGNED_OUT)
    if kind == "modelNotFound":
        return Permanent(message)
    if kind in CODEX_NETWORK or NETWORK_RE.search(message):
        return Unreachable(message)
    return Transient(message or "codex gave no answer")


def codex_model(server, model):
    if model != FAST:
        return "" if model == LATEST else model
    rows = server.call("model/list", {}).get("data")
    names = [str(r.get("model") or "") for r in rows or [] if not r.get("hidden")]
    return next((n for ending in CODEX_FAST for n in names if n.endswith(ending)), "")


def codex_thread(server, opts, system, work_dir):
    servers = (server.call("config/read", {}).get("config") or {}).get("mcp_servers") or {}
    thread = {
        "cwd": work_dir,
        "ephemeral": True,
        "sandbox": "read-only",
        "approvalPolicy": "never",
        "environments": [],
        "baseInstructions": system,
        "config": {
            "mcp_servers": {name: {"enabled": False} for name in servers},
            "web_search": "live" if opts.web_search else "disabled",
            "project_doc_max_bytes": 0,
            "include_apps_instructions": False,
            "include_environment_context": False,
            "include_permissions_instructions": False,
            "skills.include_instructions": False,
        },
    }
    if not opts.web_search:
        # Leaves the user's own AGENTS.md out too, and with it every built-in tool, the web search among them.
        thread.update(isolatedDynamicTools=True, developerInstructions="", dynamicTools=[])
    model = codex_model(server, opts.model)
    return server.call("thread/start", {**thread, **({"model": model} if model else {})})


def codex_search(item, on):
    action = item.get("action") or {}
    if action.get("type") == "openPage" or action.get("type") == "findInPage":
        on.status("reading", str(action.get("url") or ""))
        on.page(str(action.get("url") or ""))
    else:
        on.status("searching", str(item.get("query") or action.get("query") or ""))
    for row in item.get("results") or []:
        if isinstance(row, dict) and row.get("url"):
            on.page(str(row["url"]), str(row.get("title") or ""))


def ask_codex(opts, system, text, picture, work_dir, on):
    args = ["codex", "app-server", "--listen", "stdio://"]
    for feature in CODEX_OFF:
        args += ["-c", f"features.{feature}=false"]
    with running(args, work_dir) as (proc, stderr):
        server = CodexServer(proc)
        client = {"name": "universe-assistant", "title": "Universe", "version": "1"}
        server.call("initialize", {"clientInfo": client, "capabilities": {"experimentalApi": True}})
        server.send("initialized", {}, notify=True)
        started = codex_thread(server, opts, system, work_dir)
        on.start(str(started.get("model") or opts.model), True)
        content = [{"type": "text", "text": text}]
        if picture:
            content.insert(0, {"type": "localImage", "path": picture})
        server.send("turn/start", {"threadId": started["thread"]["id"], "effort": opts.effort, "input": content})
        reconnects = 0
        for event in server.lines:
            method, params = event.get("method"), event.get("params") or {}
            item = params.get("item") or {}
            if event.get("id") == server.sent and "error" in event:
                raise codex_failure(event["error"] or {})
            if method == "item/agentMessage/delta":
                on.delta(str(params.get("delta") or ""))
            elif method == "item/started" and item.get("type") == "agentMessage":
                on.paragraph()
            elif method == "item/started" and item.get("type") == "reasoning":
                on.status("thinking")
            elif method in ("item/started", "item/completed") and item.get("type") == "webSearch":
                codex_search(item, on)
            elif method == "error":
                reconnects += 1
                if not params.get("willRetry") or reconnects >= CODEX_RECONNECTS:
                    raise codex_failure(params.get("error") or {})
            elif method == "turn/completed":
                turn = params.get("turn") or {}
                if turn.get("status") == "failed":
                    raise codex_failure(turn.get("error") or {})
                # End of input stops it cleanly: a kill in the middle of a token refresh could leave auth.json a spent token.
                assert proc.stdin
                with contextlib.suppress(OSError, subprocess.TimeoutExpired):
                    proc.stdin.close()
                    proc.wait(timeout=2)
                return
        raise cli_failure_codex(stderr())


def cli_failure_codex(output):
    return codex_failure({"message": output[-300:]})


# --- The other subscription CLIs ------------------------------------------------------------


def cli_args(opts, prompt, picture, work_dir):
    model = "" if opts.model in (FAST, LATEST) else opts.model
    if opts.provider == "antigravity":
        return ["agy", "-p", prompt, "--output-format", "json", *(["--model", model] if model else [])]
    if opts.provider == "grok":
        args = ["grok", "--no-auto-update", "--cwd", work_dir, "-p", prompt, "--output-format", "plain", *(["-m", model] if model else [])]
        return args + ([] if opts.web_search else ["--disable-web-search"])
    if opts.provider == "copilot":
        args = ["copilot", "-p", prompt, "-s", "--no-ask-user", "--no-auto-update", *(["--model", model] if model else [])]
        return args + (["--attachment", picture] if picture else [])
    return ["vibe", "-p", prompt, "--output", "text", *(["--model", model] if model else [])]


def ask_cli(opts, system, text, picture, work_dir, on):
    cli = CLIS[opts.provider]
    args = cli_args(opts, f"{system}\n\n---\n\n{text}", picture, work_dir)
    with running(args, work_dir, stdin=subprocess.DEVNULL) as (proc, stderr):
        assert proc.stdout
        on.start("" if opts.model in (FAST, LATEST) else opts.model, cli.images)
        if opts.provider == "antigravity":
            printed = proc.stdout.read().decode("utf-8", "replace")
            try:
                reply = json.loads(printed)
            except ValueError:
                reply = {}
            if proc.wait() != 0 or reply.get("status") != "SUCCESS":
                raise cli_failure(cli, str(reply.get("error") or reply.get("status") or stderr() or printed))
            on.delta(str(reply.get("response") or "").strip())
            return
        decoder = codecs.getincrementaldecoder("utf-8")("replace")
        while chunk := os.read(proc.stdout.fileno(), 65536):
            on.delta(decoder.decode(chunk))
        if proc.wait() != 0:
            raise cli_failure(cli, stderr() or on.text)


# --- OpenAI-compatible endpoint -------------------------------------------------------------


def open_chat(opts, payload):
    key = api_key(opts)
    request = urllib.request.Request(
        endpoint(opts, "/chat/completions"),
        data=json.dumps(payload).encode("utf-8"),
        method="POST",
        headers={"Content-Type": "application/json", "Accept": "text/event-stream", **({"Authorization": f"Bearer {key}"} if key else {})},
    )
    return urllib.request.urlopen(request, timeout=opts.timeout_s)


def chat_stream(opts, system, text, picture):
    """The open reply and whether the picture went; asked again without what the endpoint says it does not take."""
    content = [{"type": "text", "text": text}]
    if picture:
        content.append({"type": "image_url", "image_url": {"url": data_url(picture)}})
    payload = {"model": opts.model, "stream": True, "messages": [{"role": "system", "content": system}, {"role": "user", "content": content}]}
    if opts.effort:
        payload["reasoning_effort"] = opts.effort
    if opts.web_search:
        payload["web_search_options"] = {}
    while True:
        try:
            return open_chat(opts, payload), len(content) > 1
        except urllib.error.HTTPError as e:
            body = e.read().decode("utf-8", "replace")
            message = error_message(body)
            field = unsupported_field(message)
            if e.code < 500 and field in payload:
                del payload[field]
            elif e.code not in (401, 403, 429) and len(content) > 1 and NO_PICTURE_RE.search(message):
                content.pop()
                content[0]["text"] = f"{text}\n\n{NO_PICTURE}"
            else:
                raise http_failure(e, opts.provider, body) from e
            log(f"asking again without {field or 'the picture'}: {message}")
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            raise Unreachable(f"{opts.base_url} could not be reached: {getattr(e, 'reason', e)}") from e


NO_PICTURE = "You cannot be shown the picture of the game: answer from this text, and say so when the answer depends on what is on the screen."


def ask_endpoint(opts, system, text, picture, work_dir, on):
    if opts.model in ("", FAST, LATEST):
        raise Permanent("no model set: this provider needs one named")
    reply, seen = chat_stream(opts, system, text, picture)
    on.start(opts.model, seen or not picture)
    with reply:
        try:
            for line in reply:
                data = line.decode("utf-8", "replace").strip()
                if not data.startswith("data:"):
                    continue
                data = data[len("data:") :].strip()
                if data == "[DONE]":
                    return
                try:
                    chunk = json.loads(data)
                except ValueError:
                    continue
                if chunk.get("error"):
                    raise Transient(error_message(data))
                for choice in chunk.get("choices") or []:
                    delta = choice.get("delta") or {}
                    if delta.get("reasoning") or delta.get("reasoning_content"):
                        on.status("thinking")
                    on.delta(str(delta.get("content") or ""))
                    for note in delta.get("annotations") or []:
                        cited = note.get("url_citation") or {}
                        on.page(str(cited.get("url") or ""), str(cited.get("title") or ""))
        except OSError as e:
            raise Unreachable(f"{opts.base_url} stopped answering: {e}") from e


def searches(provider, model):
    """Chat Completions only searches with a model made for it (gpt-5-search-api), and Ollama's never does."""
    return provider != "ollama" and (provider != "openai" or "search" in model)


def shows_pictures(provider):
    return provider not in CLIS or CLIS[provider].images


def answer(opts, system, text, picture, work_dir, on):
    asked = {"codex": ask_codex, "claude": ask_claude, "openai": ask_endpoint, "ollama": ask_endpoint}.get(opts.provider)
    if asked is None and opts.provider not in CLIS:
        raise Permanent(f"unknown provider {opts.provider!r}")
    (asked or ask_cli)(opts, system, text, picture, work_dir, on)
    if not on.text.strip():
        raise Transient(f"{opts.provider} gave an empty answer")
    return on.text.strip()
