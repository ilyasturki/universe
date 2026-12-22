import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
import tomllib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

MODULES = Path(__file__).resolve().parents[2]
CLI = os.environ.get("UNIVERSE_BIN", "")
PNG = bytes.fromhex(
    "89504e470d0a1a0a0000000d4948445200000001000000010802000000907753de0000000c49444154789c63f8cfc0000003010100c9fe92ef0000000049454e44ae426082"
)
PAGE = {"title": "A guide", "url": "https://guide.example/temple"}

pytestmark = pytest.mark.skipif(not os.path.isfile(CLI), reason="UNIVERSE_BIN names no built CLI")

CLAUDE = """
import json, os, sys, time
if sys.argv[1] == "auth":
    print(json.dumps({"loggedIn": "claude" in os.environ.get("SIGNED_IN", "")}))
    sys.exit()
asked = json.loads(sys.stdin.readline())
modes = {n: oct(os.stat(os.path.join("..", n)).st_mode & 0o777) for n in os.listdir("..") if n.startswith("picture")}
json.dump({"args": sys.argv[1:], "content": asked["message"]["content"], "modes": modes}, open(os.environ["ASKED"], "w"))
says = os.environ.get("SAYS", "")
def out(**e): print(json.dumps(e), flush=True)
def piece(**e): out(type="stream_event", event=e)
out(type="system", subtype="init", model="claude-sonnet-5-6")
if says == "hang":
    if os.fork() == 0:
        open(os.environ["ASKED"] + ".child", "w").write(str(os.getpid()))
        time.sleep(60)
    time.sleep(60)
if says:
    if says == "quota": out(type="rate_limit_event", rate_limit_info={"status": "rejected", "resetsAt": 4102444800})
    message = {"quota": "limit reached", "signed_out": "Not logged in", "network": "Unable to connect: ECONNREFUSED"}.get(says, "overloaded")
    out(type="result", is_error=True, result=message)
    sys.exit(1)
if "WebSearch" in sys.argv:
    out(type="assistant", message={"content": [{"type": "tool_use", "input": {"query": "temple"}}]})
    links = 'Links: [{"title": "A guide", "url": "https://guide.example/temple"}, {"title": "Unread", "url": "https://other.example"}]'
    out(type="user", message={"content": [{"type": "tool_result", "content": links}]})
piece(type="content_block_start", content_block={"type": "text"})
for text in ("At the temple, ", "says [a guide](https://guide.example/temple)."):
    piece(type="content_block_delta", delta={"type": "text_delta", "text": text})
out(type="result", is_error=False, result="")
"""

CODEX = """
import json, os, sys
if sys.argv[1] == "login": sys.exit("codex" not in os.environ.get("SIGNED_IN", ""))
says, home = os.environ.get("SAYS", ""), os.environ["CODEX_HOME"]
log = {"home": {n: os.path.realpath(os.path.join(home, n)) for n in os.listdir(home)}}
def out(**e): print(json.dumps(e), flush=True)
for line in sys.stdin:
    m = json.loads(line)
    method, params = m["method"], m.get("params")
    log[method] = params
    json.dump(log, open(os.environ["ASKED"], "w"))
    if method == "config/read": out(id=m["id"], result={"config": {"mcp_servers": {"mine": {}}}})
    elif method == "model/list": out(id=m["id"], result={"data": [{"model": "gpt-9-sol"}, {"model": "gpt-9-luna"}, {"model": "gpt-9-terra"}]})
    elif method == "thread/start": out(id=m["id"], result={"thread": {"id": "t"}, "model": params.get("model", "gpt-9-sol")})
    elif method == "turn/start":
        out(id=m["id"], result={})
        if says:
            info = {"signed_out": "unauthorized", "network": {"responseStreamDisconnected": {}}}[says]
            out(method="turn/completed", params={"turn": {"status": "failed", "error": {"message": "no", "codexErrorInfo": info}}})
            continue
        out(method="item/completed", params={"item": {"type": "webSearch", "query": "temple", "results": [{"title": "A guide", "url": "https://guide.example/temple"}]}})
        for text in ("At the ", "temple."): out(method="item/agentMessage/delta", params={"delta": text})
        out(method="turn/completed", params={"turn": {"status": "completed"}})
    elif "id" in m: out(id=m["id"], result={})
"""

LUDUSAVI = """
import json, os
saves = os.environ["SAVES"]
files = {os.path.join(saves, n): {"bytes": 1} for n in os.listdir(saves)}
print(json.dumps({"overall": {}, "games": {"Quest": {"decision": "Processed", "change": "New", "files": files, "registry": {}}}}))
"""

MANIFEST = """Quest:
  files:
    "<base>/progress.json":
      tags:
        - save
    "<base>/video.json":
      tags:
        - config
    "<base>/slot.dat":
      tags:
        - save
  steam:
    id: 1
Quest 2:
  files:
    "<base>/progress.json":
      tags:
        - config
"""


class Desk:
    """A game, its journal and achievements in a profile of their own, and the providers' CLIs as shims."""

    def __init__(self, root):
        self.root, self.asked, self.saves = root, root / "asked.json", root / "saves"
        for sub in ("data", "config", "state", "cache", "sources", "run", "bin", "saves", "codex"):
            (root / sub).mkdir()
        for name, code in {"claude": CLAUDE, "codex": CODEX, "ludusavi": LUDUSAVI}.items():
            self.shim(name, code)
        (root / "config" / "config.toml").write_text('schema = 1\n[desktop]\nprofile = "none"\n[modules]\nenabled = ["assistant"]\n[sources]\nenabled = []\n')
        self.game = root / "data" / "games" / "quest"
        self.write(
            "data/games/quest/game.toml",
            f'schema = 1\nid = "quest"\ntitle = "Quest"\n[launch]\nrunner = "linux"\nexe = "{root}/quest.sh"\n[saves]\nname = "Quest"\n',
        )
        self.write("data/ludusavi/manifest.yaml", MANIFEST)
        self.picture = root / "now.png"
        self.picture.write_bytes(PNG)
        self.env = {
            **{k: v for k, v in os.environ.items() if k not in ("GAMESCOPE_WAYLAND_DISPLAY", "UNIVERSE_SESSION", "RUST_LOG")},
            "PATH": f"{root / 'bin'}:{os.environ['PATH']}",
            "HOME": str(root),
            "CODEX_HOME": str(root / "codex"),
            "UNIVERSE_MODULES_PATH": str(MODULES),
            "UNIVERSE_SOURCES_PATH": str(root / "sources"),
            "XDG_RUNTIME_DIR": str(root / "run"),
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/dev/null/bus",
            "ASKED": str(self.asked),
            "SAVES": str(self.saves),
            **{f"UNIVERSE_{kind.upper()}_HOME": str(root / kind) for kind in ("data", "config", "state", "cache")},
        }

    def shim(self, name, code):
        path = self.root / "bin" / name
        path.write_text(f"#!{sys.executable}\n{code}")
        path.chmod(0o755)

    def write(self, name, content):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content if isinstance(content, str) else json.dumps(content))

    def cli(self, *args, **env):
        return subprocess.run([CLI, *args], env={**self.env, **env}, capture_output=True, text=True, check=False)

    def set(self, module="assistant", **settings):
        done = self.cli("module", "set", module, *(f"{k}={v}" for k, v in settings.items()))
        assert done.returncode == 0, done.stderr

    def ask(self, *args, question="Where am I?", says=""):
        done = self.cli("ask", "quest", question, "--json", *args, SAYS=says)
        events = [json.loads(line) for line in done.stdout.splitlines()]
        assert [e["event"] in ("done", "error") for e in events] == [False] * (len(events) - 1) + [True], done.stderr
        assert (done.returncode == 0) == (events[-1]["event"] == "done")
        return events

    def sent(self):
        return json.loads(self.asked.read_text())


@pytest.fixture
def desk(tmp_path):
    return Desk(tmp_path)


def test_claude_answers_as_it_writes_with_the_picture_and_the_pages_it_links(desk):
    desk.set(provider="claude")
    events = desk.ask("--picture", str(desk.picture))
    assert [e["event"] for e in events] == ["start", "status", "status", "delta", "delta", "sources", "done"]
    assert events[0]["model"] == "claude-sonnet-5-6" and events[0]["sees"] is True and "picture" in events[0]["sent"]
    assert (events[2]["doing"], events[2]["detail"]) == ("searching", "temple")
    assert events[-1]["text"] == "".join(e["text"] for e in events if e["event"] == "delta")
    assert events[-2]["sources"] == [PAGE]
    asked = desk.sent()
    image, text = asked["content"]
    assert asked["modes"] == {"picture.jpg": "0o600"}, "the player's alone"
    assert image["source"]["media_type"] == "image/jpeg" and text["text"].endswith("Where am I?")
    args = asked["args"]
    assert args[args.index("--model") + 1] == "sonnet" and args[args.index("--effort") + 1] == "low"

    desk.set(web_search="false")
    assert "sources" not in [e["event"] for e in desk.ask("--no-picture")]
    assert [c["type"] for c in desk.sent()["content"]] == ["text"] and "WebSearch" not in desk.sent()["args"]


def test_codex_answers_with_the_journals_account_and_nothing_else_of_the_users(desk):
    theirs = desk.root / "codex"
    desk.write("codex/AGENTS.md", "Call me Ishmael.")
    desk.set("journal", provider="codex")
    desk.ask("--no-picture")
    assert desk.ask("--dry-run")[0]["web_search"] is False
    thread = desk.sent()["thread/start"]
    assert thread["isolatedDynamicTools"] is True and thread["config"]["web_search"] == "disabled", (
        "a sign-in kept in the keyring leaves with no AGENTS.md either"
    )

    desk.write("codex/auth.json", {})
    events = desk.ask("--picture", str(desk.picture))
    assert events[0]["provider"] == "codex" and events[0]["model"] == "gpt-9-terra"
    assert events[-1] == {"event": "done", "text": "At the temple."} and events[-2]["sources"] == [PAGE]
    asked = desk.sent()
    thread = asked["thread/start"]
    assert thread["config"]["mcp_servers"] == {"mine": {"enabled": False}} and thread["config"]["web_search"] == "live"
    assert thread["ephemeral"] is True and thread["sandbox"] == "read-only"
    assert asked["home"].pop("auth.json") == str(theirs / "auth.json") and not {"AGENTS.md", "config.toml"} & set(asked["home"])
    shown = desk.ask("--dry-run", "--picture", str(desk.picture))[0]
    assert (thread["baseInstructions"], thread["developerInstructions"]) == (shown["system"], "")
    assert asked["turn/start"]["input"][1]["text"].splitlines()[1:] == shown["text"].splitlines()[1:]
    assert [c["type"] for c in asked["turn/start"]["input"]] == ["localImage", "text"] and asked["turn/start"]["effort"] == "low"
    assert not list((desk.root / "run" / "universe" / "ask").iterdir()), "what was sent does not stay behind"


@pytest.mark.parametrize(
    ("provider", "says"),
    [("claude", "signed_out"), ("claude", "quota"), ("claude", "network"), ("claude", "failed"), ("codex", "signed_out"), ("codex", "network")],
)
def test_a_provider_that_refuses_says_which_way(desk, provider, says):
    desk.set(provider=provider)
    end = desk.ask("--no-picture", says=says)[-1]
    assert end["kind"] == says and end["message"]
    assert end["retry_at"].startswith("2100-01-01" if says == "quota" else "")


def test_without_a_module_a_provider_or_its_program_the_question_goes_nowhere(desk):
    assert desk.ask("--no-picture")[-1]["kind"] == "no_provider", "the journal has no provider either"
    desk.set("journal", provider="grok")
    desk.shim("grok", "open(__import__('os').environ['ASKED'], 'w')")
    assert desk.ask("--no-picture")[-1]["kind"] == "no_provider", "one that cannot be kept to answering"
    desk.env["SIGNED_IN"] = "codex claude"
    assert desk.ask("--no-picture")[-1]["kind"] == "no_provider", "the player's to choose"
    assert desk.cli("module", "disable", "assistant").returncode == 0
    assert desk.ask("--no-picture")[-1]["kind"] == "off"
    assert not desk.asked.exists()


def test_with_nothing_chosen_the_one_program_signed_in_answers_and_keeps_answering(desk):
    desk.env["SIGNED_IN"] = "claude"
    assert desk.ask("--no-picture")[0]["provider"] == "claude"
    desk.env["SIGNED_IN"] = "codex claude"
    assert desk.ask("--no-picture")[0]["provider"] == "claude", "a second sign-in changes nothing"
    assert desk.ask("--no-picture", says="signed_out")[-1]["kind"] == "signed_out"
    desk.env["SIGNED_IN"] = "codex"
    assert desk.ask("--no-picture")[0]["provider"] == "codex"
    desk.set(provider="claude")
    assert desk.ask("--no-picture")[0]["provider"] == "claude", "a choice always wins"


def test_doctor_says_whether_the_provider_is_signed_in(desk):
    desk.set(provider="codex", api_key="sk-kept-to-itself")
    told = desk.cli("doctor", "--json")
    checks = json.loads(told.stdout)
    assert any("codex-signin" in c["check"] for c in checks), checks
    assert "sk-kept" not in told.stdout + told.stderr


def test_what_a_shipped_module_or_source_keeps_secret_is_typed_so(desk):
    shipped = [e for listed in ("module", "source") for e in json.loads(desk.cli(listed, "ls", "--json").stdout)]
    keys = {(e["id"], f["key"]): f["type"] for e in shipped for f in e["settings"] if re.search(r"(key|token|password|secret)$", f["key"])}
    assert keys and set(keys.values()) == {"secret"}, keys
    for told in ([], ["--json"]):
        for args in (["module", "set", "assistant", "api_key=sk-kept"], ["config", "set", "keys.sgdb", "sk-kept"]):
            done = desk.cli(*args, *told)
            assert done.returncode == 0 and "sk-kept" not in done.stdout + done.stderr, args
    assert json.loads(desk.cli("module", "settings", "assistant").stdout)["api_key"] == "sk-kept"


def test_a_dry_run_prints_what_would_be_sent_and_reaches_nobody(desk):
    started = "2026-10-26T23:09:00+01:00"
    row = {"session": "20261026-230900", "game": "quest", "started_at": started, "ended_at": "2026-10-27T01:09:00+01:00", "duration_s": 7200, "exit": 0}
    desk.write("data/games/quest/sessions.jsonl", json.dumps(row) + "\n")
    entry = {
        "session": "20261026-230900",
        "game": "quest",
        "written_at": started,
        "title": "The cave",
        "paragraphs": ["Reached [the cave](https://a.example/cave)."],
    }
    desk.write("data/games/quest/journal/20261026-230900.json", entry)
    desk.write("data/modules/journal/memory/quest.json", {"synopsis": "Left the castle.", "entities": {"places": ["Castle"]}})
    trophies = [{"id": "1", "name": "First step", "unlocked_at": started}, {"id": "2", "name": "Secret", "hidden": True, "description": "Kill the king"}]
    desk.write("data/games/quest/achievements.json", {"provider": "steam", "items": trophies})
    desk.write("saves/progress.json", {"level": 14})
    desk.write("saves/video.json", {"vsync": True})
    (desk.saves / "slot.dat").write_bytes(b"\0\1\2")
    desk.set(provider="claude", api_key="sk-kept-to-itself")

    shown = desk.cli("ask", "quest", "Where am I?", "--dry-run")
    assert shown.returncode == 0 and "sk-kept" not in shown.stdout + shown.stderr
    events = desk.ask("--dry-run", "--picture", str(desk.picture))
    assert "sk-kept" not in json.dumps(events)
    assert [e["event"] for e in events] == ["prompt", "done"] and not desk.asked.exists()
    prompt = events[0]
    for told in ("Quest", "2 h 00", "The cave", "Reached the cave.", "Left the castle.", "Castle", "First step", "Secret", '"level": 14', "Where am I?"):
        assert told in prompt["text"], told
    for kept in ("Kill the king", "vsync", "slot.dat", "a.example"):
        assert kept not in prompt["text"], kept
    assert prompt["picture"] == str(desk.picture) and prompt["web_search"] is True

    default = tomllib.loads((MODULES / "assistant" / "module.toml").read_text())
    default = next(s["default"] for s in default["settings"] if s["key"] == "system_prompt")
    assert prompt["system"] == default
    desk.set(system_prompt="Answer in rhymes.")
    assert desk.ask("--dry-run")[0]["system"] == "Answer in rhymes."
    desk.set(system_prompt="")
    assert desk.ask("--dry-run")[0]["system"] == default

    desk.ask("--picture", str(desk.picture))
    said = desk.sent()["content"][1]["text"]
    assert said.splitlines()[1:] == prompt["text"].splitlines()[1:], "but for the time, what the dry run showed"

    imported = {"game": "quest", "source": "import-lutris", "ended_at": "2026-01-01T00:00:00+01:00", "duration_s": 39360}
    desk.write("data/games/quest/sessions.jsonl", json.dumps(imported) + "\n")
    assert "Played 10 h 56." in desk.ask("--dry-run")[0]["text"].replace(", first", ".").replace(", last", ".")


def test_a_follow_up_goes_with_what_was_said_before(desk):
    pack = {"question": "And then?", "game": {"title": "Quest"}, "history": [{"question": "Where am I?", "answer": "At the temple."}]}
    desk.write("ask.json", pack)
    env = {**desk.env, "ASK_FILE": f"{desk.root}/ask.json", "ASK_DIR": str(desk.root), "MODULE_SETTINGS_JSON": '{"provider": "claude"}'}
    done = subprocess.run([MODULES / "assistant" / "bin" / "ask"], env=env, capture_output=True, text=True, check=True)
    assert "history" in json.loads(done.stdout.splitlines()[0])["sent"]
    text = desk.sent()["content"][0]["text"]
    assert text.index("Where am I?") < text.index("At the temple.") < text.index("And then?")


def test_the_provider_starts_before_the_question_and_is_told_nothing_until_it_comes(desk):
    (desk.root / ".codex").mkdir()
    (desk.root / ".codex" / "auth.json").write_text("{}")
    pack = desk.root / "ask.json"
    os.mkfifo(pack)
    env = {**desk.env, "ASK_FILE": str(pack), "ASK_DIR": str(desk.root), "MODULE_SETTINGS_JSON": '{"provider": "codex"}'}
    env.pop("CODEX_HOME", None)
    hook = subprocess.Popen([MODULES / "assistant" / "bin" / "ask"], env=env, stdout=subprocess.PIPE, text=True)
    until(lambda: desk.asked.exists() and "model/list" in desk.asked.read_text())
    assert not {"thread/start", "turn/start"} & set(json.loads(desk.asked.read_text()))
    pack.write_text(json.dumps({"question": "Where am I?", "game": {"title": "Quest"}}))
    out, _ = hook.communicate(timeout=10)
    assert json.loads(out.splitlines()[-1]) == {"event": "done", "text": "At the temple."}
    assert "Where am I?" in desk.sent()["turn/start"]["input"][-1]["text"]


def test_a_long_save_is_cut_and_the_answer_still_comes_without_one(desk):
    desk.set(provider="claude")
    desk.write("saves/progress.json", {f"flag {n}": n for n in range(20_000)})
    text = desk.ask("--dry-run")[0]["text"]
    assert "progress.json" in text and len(text) < 60_000
    desk.shim("ludusavi", "raise SystemExit(1)")
    (desk.root / "state" / "ask" / "saves.json").unlink()
    assert desk.ask("--no-picture")[-1]["event"] == "done" and "save" not in desk.ask("--no-picture")[0]["sent"]


def test_a_save_no_model_can_read_is_told_apart_from_the_journal(desk):
    desk.set(provider="claude")
    (desk.saves / "slot.dat").write_bytes(b"\0\1\2")
    assert "slot.dat" in desk.ask("--dry-run")[0]["text"]
    assert "save" not in desk.ask("--no-picture")[0]["sent"], "named, not sent"
    desk.write("saves/progress.json", {"level": 14})
    (desk.root / "state" / "ask" / "saves.json").unlink()
    text = desk.ask("--dry-run")[0]["text"]
    assert '"level": 14' in text and "slot.dat" not in text


@pytest.fixture
def endpoint():
    class Chat(BaseHTTPRequestHandler):
        asked, blind, refuses = [], False, "Unsupported parameter: 'reasoning_effort'"

        def log_message(self, *_):
            pass

        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            Chat.asked.append(body)
            pictured = len(body["messages"][1]["content"]) > 1
            if "reasoning_effort" in body or (pictured and Chat.blind):
                what = Chat.refuses if "reasoning_effort" in body else "this model takes no image input"
                self.send_response(400)
                self.end_headers()
                self.wfile.write(json.dumps({"error": {"message": what}}).encode())
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            for delta in ({"reasoning": "hm"}, {"content": "At the "}, {"content": "temple.", "annotations": [{"url_citation": PAGE}]}):
                self.wfile.write(f"data: {json.dumps({'choices': [{'delta': delta}]})}\n\n".encode())
            self.wfile.write(b"data: [DONE]\n\n")

    server = ThreadingHTTPServer(("127.0.0.1", 0), Chat)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    yield Chat, f"http://127.0.0.1:{server.server_port}/v1"
    server.shutdown()
    server.server_close()


def test_an_endpoint_without_images_answers_from_the_text_and_says_so(desk, endpoint):
    chat, url = endpoint
    desk.set(provider="openai", base_url=url, model="big")
    events = desk.ask("--picture", str(desk.picture))
    assert events[0]["sees"] is True and events[-1]["text"] == "At the temple." and events[-2]["sources"] == [PAGE]
    assert "web_search_options" not in chat.asked[-1]
    chat.blind = True
    events = desk.ask("--picture", str(desk.picture))
    assert events[0]["sees"] is False and "picture" not in events[0]["sent"] and events[-1]["event"] == "done"
    assert len(chat.asked[-1]["messages"][1]["content"]) == 1

    desk.set(model="big-search")
    desk.ask("--no-picture")
    assert "web_search_options" in chat.asked[-1]
    chat.blind, chat.refuses = False, '"llama3.2-vision" does not support thinking'
    desk.set(provider="ollama", ollama_url=url, model="llama3.2-vision")
    events = desk.ask("--picture", str(desk.picture))
    assert events[0]["provider"] == "ollama" and events[0]["sees"] is True and events[-1]["event"] == "done"
    assert "web_search_options" not in chat.asked[-1] and "reasoning_effort" not in chat.asked[-1]
    desk.set(ollama_url="http://127.0.0.1:9/v1")
    assert desk.ask("--no-picture")[-1]["kind"] == "network"


@pytest.mark.skipif(bool(os.environ.get("UNIVERSE_TEST_PACKAGER")), reason="the CLI is called off mid-way")
def test_a_question_called_off_while_it_is_gathered_is_never_put(desk):
    desk.set(provider="claude")
    seeking = Path(f"{desk.asked}.child")
    desk.shim("ludusavi", f"import time\nopen({str(seeking)!r}, 'w').write('1')\ntime.sleep(60)")
    cli = subprocess.Popen([CLI, "ask", "quest", "Where?", "--json", "--no-picture"], env=desk.env, stdout=subprocess.PIPE, text=True)
    until(lambda: seeking.exists() and seeking.read_text())
    cli.send_signal(signal.SIGINT)
    out, _ = cli.communicate(timeout=10)
    assert [json.loads(line)["kind"] for line in out.splitlines()] == ["cancelled"] and cli.returncode == 130 and not desk.asked.exists()


@pytest.mark.skipif(bool(os.environ.get("UNIVERSE_TEST_PACKAGER")), reason="the CLI is called off mid-way")
@pytest.mark.parametrize("sig", [signal.SIGINT, signal.SIGTERM, signal.SIGKILL])
def test_a_question_called_off_leaves_no_process(desk, sig):
    desk.set(provider="claude")
    child = Path(f"{desk.asked}.child")
    cli = subprocess.Popen([CLI, "ask", "quest", "Where?", "--json", "--no-picture"], env={**desk.env, "SAYS": "hang"}, stdout=subprocess.PIPE, text=True)
    until(lambda: child.exists() and child.read_text())
    cli.send_signal(sig)
    out, _ = cli.communicate(timeout=10)
    if sig != signal.SIGKILL:
        assert cli.returncode == 130 and json.loads(out.splitlines()[-1])["kind"] == "cancelled"
    until(lambda: not running(desk.asked))


def until(true):
    end = time.monotonic() + 10 * float(os.environ.get("UNIVERSE_TEST_WAIT_SCALE", "1"))
    while not true():
        assert time.monotonic() < end
        time.sleep(0.01)


def running(asked):
    """The processes this test's question started, by the environment they were given."""
    out = []
    for environ in Path("/proc").glob("[0-9]*/environ"):
        try:
            if f"ASKED={asked}".encode() in environ.read_bytes():
                out.append(environ.parent.name)
        except OSError:
            continue
    return out
