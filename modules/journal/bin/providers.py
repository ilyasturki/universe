"""The writing models. Each run returns the raw object of prompt.OUTPUT_SCHEMA, or raises Quota/SignedOut/Transient/Permanent."""

import json
import os
import re
import subprocess
import urllib.error
import urllib.request
from datetime import datetime, timedelta

from _common import journal_lang, log, read_json, remove
from accounts import (
    ATTEMPTS,
    CLI_LIMIT_RE,
    CLI_SIGNED_OUT_RE,
    CLIS,
    EFFORTS,
    LIMIT_FALLBACK_HOURS,
    LIMIT_RE,
    PROVIDERS,
    SIGNED_OUT,
    SIGNED_OUT_RE,
    TIMEOUT_S,
    Options,
    Permanent,
    QuotaExceeded,
    SignedOut,
    Transient,
    api_key,
    check_signed_in,
    cli_limit_reset,
    cli_signed_in,
    codex_signed_in,
    data_url,
    efforts,
    endpoint,
    endpoint_setting,
    http_failure,
    limit_reset_from,
    models,
    parse_limit_reset,
    pinned,
    read_limit_reset,
    unsupported_field,
)
from pictures import as_jpeg
from prompt import OUTPUT_SCHEMA
from stream import dies_with_parent

__all__ = [
    "ATTEMPTS",
    "CLIS",
    "EFFORTS",
    "PROVIDERS",
    "TIMEOUT_S",
    "Options",
    "api_key",
    "check_signed_in",
    "cli_signed_in",
    "codex_signed_in",
    "efforts",
    "endpoint_setting",
    "limit_reset_from",
    "models",
]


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
            res = subprocess.run(
                args,
                cwd=work_dir,
                capture_output=True,
                text=True,
                timeout=opts.timeout_s,
                stdin=subprocess.DEVNULL,
                check=False,
                preexec_fn=dies_with_parent,
            )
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


# (build, parse): argv and stdin text for one headless run, its image files passed only to a CLI that takes them; the entry object read from stdout, or CliError.
RUNS = {
    "claude": (claude_build, claude_parse),
    "antigravity": (antigravity_build, antigravity_parse),
    "grok": (grok_build, text_parse),
    "copilot": (copilot_build, text_parse),
    "vibe": (vibe_build, text_parse),
}


def run_cli(cli, opts, system, brief, images, work_dir, heartbeat=None):
    paths = [im.file for im in images] if cli.images else []
    if not cli.images:
        brief = f"{brief}\n\n{NO_IMAGES}"
    build, parse = RUNS[cli.provider]
    args, stdin = build(opts, system, brief, paths, work_dir)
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
                preexec_fn=dies_with_parent,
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
                return parse(res.stdout)
            except CliError as e:
                failure, answer = (str(e), "") if e.refused else ("", str(e))
        else:
            try:
                parse(res.stdout)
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


# --- OpenAI-compatible endpoint -------------------------------------------------------------

JSON_SCHEMA_NAME = "journal_entry"
# Inline images are base64 in the request body; past this the endpoint refuses the payload.
PAYLOAD_BUDGET_BYTES = 20 * 1024 * 1024
JPEG_QUALITY = 5


def inline_images(images, work_dir, long_edge):
    """Every image re-encoded to JPEG and base64'd; the least useful frames go when the payload is too big."""
    if not images:
        return []
    out_dir = os.path.join(work_dir, "inline")
    os.makedirs(out_dir, exist_ok=True)
    urls = []
    for i, im in enumerate(images, 1):
        jpeg = as_jpeg(im.file, os.path.join(out_dir, f"i_{i:03d}.jpg"), long_edge, JPEG_QUALITY)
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
        raise http_failure(e, provider) from e
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise Transient(f"the endpoint could not be reached: {e}") from e
    except ValueError as e:
        raise Transient(f"the endpoint answered with something other than JSON: {e}") from e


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
