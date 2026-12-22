import base64
import contextlib
import json
import locale
import os
import pathlib
import shutil
import stat
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from types import SimpleNamespace

import pytest

MODULE_DIR = Path(__file__).resolve().parents[1]
BIN_DIR = MODULE_DIR / "bin"
sys.path.insert(0, str(BIN_DIR))

import images as img  # noqa: E402
import prompt as pr  # noqa: E402
import providers  # noqa: E402
from _common import CORE_ATTEMPTS, validate_entry  # noqa: E402

SID = "20260911-120000"


@pytest.fixture(autouse=True)
def c_locale(monkeypatch):
    monkeypatch.setenv("LC_ALL", "C.UTF-8")
    locale.setlocale(locale.LC_TIME, "C")


def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *args], check=True)


def make_png(path, color="blue"):
    path.parent.mkdir(parents=True, exist_ok=True)
    ffmpeg("-f", "lavfi", "-i", f"color=c={color}:size=64x48:duration=0.1:rate=10", "-frames:v", "1", "-update", "1", str(path))


def lavfi(source, seconds, size, rate):
    sep = ":" if "=" in source else "="
    return f"{source}{sep}duration={seconds}:size={size}:rate={rate}"


def make_mkv(path, source, seconds, size="320x240", rate=10, ending=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    graph = lavfi(source, seconds, size, rate)
    if ending:
        graph = f"{graph}[a];{lavfi(*ending, size, rate)}[b];[a][b]concat"
    ffmpeg("-f", "lavfi", "-i", graph, "-c:v", "mpeg4", "-q:v", "5", str(path))


def write_shim(path, body):
    path.write_text(f"#!{shutil.which('bash')}\n{body}\n")
    path.chmod(path.stat().st_mode | stat.S_IEXEC | stat.S_IXGRP | stat.S_IXOTH)


def test_select_screenshots_window(tmp_path):
    att = tmp_path / "attachments"
    att.mkdir()
    for name in ("20260911-115900.png", "20260911-120130.png", "20260911-120245.jpg", "20260911-130000.png", "20260911-120000-1.png", "notes.txt"):
        (att / name).write_bytes(b"x")
    start, end = datetime(2026, 9, 11, 12, 0, 0), datetime(2026, 9, 11, 12, 3, 20)
    shots = img.select_screenshots(str(att), start, end)
    assert [os.path.basename(s.file) for s in shots] == ["20260911-115900.png", "20260911-120130.png", "20260911-120245.jpg"]
    assert all(s.kind == "shot" for s in shots)


@pytest.fixture(scope="module")
def testsrc(tmp_path_factory):
    rec = tmp_path_factory.mktemp("rec") / "rec.mkv"
    make_mkv(rec, "testsrc", 120)
    return rec


def test_extract_frames_from_mkv(tmp_path, testsrc):
    rec = testsrc
    start = datetime(2026, 9, 11, 12, 0, 0)
    frames = img.extract_frames(str(rec), [], img.Timeline(start), 8, str(tmp_path / "frames"), 120)
    assert 1 <= len(frames) <= 8
    offs = [f.off for f in frames]
    assert offs == sorted(offs)
    tail_start = 120 - min(img.TAIL_WINDOW_SEC, 120 / 4)
    assert any(f.tail for f in frames) and all(f.tail == (f.off >= tail_start) for f in frames)
    assert all(os.path.getsize(f.file) > 0 and f.kind == "frame" for f in frames)
    for i, a in enumerate(frames):
        for b in frames[i + 1 :]:
            assert img.hamming(a.hash, b.hash) >= img.DUP_DISTANCE


def test_extract_frames_dedupes_static_and_drops_black(tmp_path):
    static = tmp_path / "static.mkv"
    make_mkv(static, "smptebars", 100, size="64x48", rate=1)
    start = datetime(2026, 9, 11, 12, 0, 0)
    assert len(img.extract_frames(str(static), [], img.Timeline(start), 4, str(tmp_path / "f1"), 100)) == 1
    black = tmp_path / "black.mkv"
    make_mkv(black, "color=c=black", 100, size="64x48", rate=1)
    assert img.extract_frames(str(black), [], img.Timeline(start), 1, str(tmp_path / "f2"), 100) == []


def test_timeline_skips_the_pauses_both_ways():
    t0 = datetime(2026, 9, 11, 12, 0, 0)
    tl = img.Timeline(t0, [(t0 + timedelta(minutes=10), t0 + timedelta(minutes=15)), (t0 + timedelta(minutes=30), t0 + timedelta(minutes=31))])
    for off, minutes in [(300, 5), (900, 20), (34 * 60, 40)]:
        assert (tl.offset(t0 + timedelta(minutes=minutes)), tl.time(off)) == (off, t0 + timedelta(minutes=minutes))
    assert tl.offset(t0 + timedelta(minutes=12)) == 600
    assert tl.time(600) == t0 + timedelta(minutes=15)
    parsed = img.Timeline.from_env(
        "2026-09-11T12:00:30", '[["2026-09-11T12:10:00", "2026-09-11T12:12:00"]]', t0, lambda s: datetime.fromisoformat(s) if s else None
    )
    assert parsed.start == t0 + timedelta(seconds=30) and parsed.offset(t0 + timedelta(minutes=13)) == 12 * 60 + 30 - 120
    fallback = img.Timeline.from_env("", "nope", t0, lambda s: None)
    assert fallback.start == t0 and fallback.pauses == []


def test_extract_frames_places_a_shot_after_a_pause_earlier_in_the_file(tmp_path, testsrc):
    rec = testsrc
    t0 = datetime(2026, 9, 11, 12, 0, 0)
    shot = img.Image(str(tmp_path / "s.png"), t0 + timedelta(seconds=100))
    straight = img.extract_frames(str(rec), [shot], img.Timeline(t0), 5, str(tmp_path / "f1"), 120)
    paused = img.extract_frames(str(rec), [shot], img.Timeline(t0, [(t0 + timedelta(seconds=20), t0 + timedelta(seconds=80))]), 5, str(tmp_path / "f2"), 120)
    # The shot sits at 100 s straight (past the tail window: one gap), at 40 s once the minute-long pause is skipped (two gaps).
    assert max(f.off for f in straight if f.gi == 0) > 40 and not any(f.gi == 1 for f in straight)
    assert all(f.off < 40 for f in paused if f.gi == 0)
    assert all(f.t >= t0 + timedelta(seconds=80) for f in paused if f.off >= 20)


def test_dhash_and_review_normalization():
    flat = bytes([10] * 72)
    ramp = bytes(range(71, -1, -1))
    assert img.dhash(flat) == 0
    assert img.hamming(img.dhash(flat), img.dhash(ramp)) == 64
    order, unusable = img.normalize_review({"gallery": [3, 1, 9, 3, True], "unusable": [2, 3, 0]}, 4)
    assert (order, unusable) == ([1, 4], {2, 3})
    assert img.normalize_review(None, 2) == ([1, 2], set())
    assert img.even_sample(list(range(10)), 4) == [0, 3, 6, 9]


SHOT = "20260911-120130.png"


@pytest.fixture
def fakebin(tmp_path):
    bindir = tmp_path / "fakebin"
    bindir.mkdir()
    write_shim(
        bindir / "universe",
        f'''printf "%s\\n" "$@" > "{bindir}/universe.args"
echo "$1" >> "{bindir}/universe.calls"
cat "$JOURNAL_DIR"/*.pending.json > "{bindir}/pending-at-add.json" 2>/dev/null
if [ "${{FAKE_UNIVERSE_EXIT:-0}}" != "0" ]; then echo "${{FAKE_UNIVERSE_STDERR:-universe: io: No such file or directory}}" >&2; exit "${{FAKE_UNIVERSE_EXIT}}"; fi
exit 0''',
    )
    return bindir


def fake_codex(fakebin, stderr, resets_at=None, account_error=None, stdout=""):
    """`exec` prints `stdout` (its JSON events) and fails with `stderr`; `app-server` answers the rate-limit read with `resets_at`
    (Unix seconds) at 100 %, with `account_error`, or nothing."""
    app_server = "exit 1"
    if account_error is not None:
        reply = json.dumps({"id": 2, "error": {"code": -32600, "message": account_error}})
        app_server = f"read -r _init; echo '{{\"id\":1,\"result\":{{}}}}'; read -r _initialized; read -r _req\necho '{reply}'\nexit 0"
    if resets_at is not None:
        app_server = (
            'read -r _init; echo \'{"id":1,"result":{}}\'; read -r _initialized; read -r _req\n'
            f'echo \'{{"id":2,"result":{{"rateLimits":{{"primary":{{"usedPercent":100,"windowDurationMins":10080,"resetsAt":{resets_at}}},"secondary":null}}}}}}\'\nexit 0'
        )
    events = f"cat <<'EVENTS'\n{stdout}EVENTS\n" if stdout else ""
    write_shim(
        fakebin / "codex", f'echo "$1" >> "{fakebin}/codex.calls"\nif [ "$1" = app-server ]; then\n{app_server}\nfi\n{events}echo "{stderr}" >&2\nexit 1'
    )


def run_process(tmp_path, fakebin, settings, extra_env=None, recording=None):
    journal_dir = tmp_path / "games" / "testgame" / "journal"
    journal_dir.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ)
    env.update(
        {
            "PATH": f"{fakebin}:{env.get('PATH', '')}",
            "UNIVERSE_BIN": str(fakebin / "universe"),
            "JOURNAL_CORE_BACKOFF_S": "0",
            "GAME_ID": "testgame",
            "GAME_SLUG": "testgame",
            "GAME_TITLE": "Test Game: Redux",
            "SESSION_ID": SID,
            "SESSION_STARTED_AT": "2026-09-11T12:00:00+02:00",
            "SESSION_ENDED_AT": "2026-09-11T12:03:20+02:00",
            "SESSION_DURATION_S": "200",
            "RECORDING_PATH": str(recording or ""),
            "JOURNAL_DIR": str(journal_dir),
            "SCREENSHOTS_DIR": str(tmp_path / "games" / "testgame" / "screenshots"),
            "MODULE_DATA_DIR": str(tmp_path / "data"),
            "MODULE_SETTINGS_JSON": json.dumps({"provider": "stub", "max_images": 40, **settings}),
        }
    )
    env.update(extra_env or {})
    res = subprocess.run([sys.executable, str(BIN_DIR / "process")], env=env, capture_output=True, text=True, check=False)
    return res, journal_dir


def add_shot(tmp_path, name=SHOT):
    shots = tmp_path / "games" / "testgame" / "screenshots"
    shots.mkdir(parents=True, exist_ok=True)
    (shots / name).write_bytes(b"png")  # never decoded: selection keys on the name


def state_files(journal_dir):
    return sorted(p.name for p in journal_dir.iterdir() if p.name.endswith((".pending.json", ".deferred.json", ".failed.json", ".tmp")))


def pending_seen_by_core(fakebin):
    pending = json.loads((fakebin / "pending-at-add.json").read_text())
    assert pending == {"session": SID, "game": "testgame", "started_at": pending["started_at"], "provider": "stub"}
    assert datetime.fromisoformat(pending["started_at"]).tzinfo is not None
    return pending


def deferred_file(journal_dir):
    entry = json.loads((journal_dir / f"{SID}.deferred.json").read_text())
    assert entry["session"] == SID and entry["game"] == "testgame"
    assert datetime.fromisoformat(entry["written_at"]).tzinfo is not None
    assert state_files(journal_dir) == [f"{SID}.deferred.json"]
    return entry


def failed_file(journal_dir):
    failed = json.loads((journal_dir / f"{SID}.failed.json").read_text())
    assert failed == {"session": SID, "game": "testgame", "written_at": failed["written_at"], "reason": failed["reason"]}
    assert datetime.fromisoformat(failed["written_at"]).tzinfo is not None
    assert state_files(journal_dir) == [f"{SID}.failed.json"]
    return failed["reason"]


@pytest.mark.slow
def test_stub_pipeline_writes_entry_note_and_memory(tmp_path, fakebin):
    rec = tmp_path / "rec.mkv"
    make_mkv(rec, "testsrc2", 200 - img.TAIL_WINDOW_SEC, size="160x120", rate=1, ending=("smptebars", img.TAIL_WINDOW_SEC))
    shots_dir = tmp_path / "games" / "testgame" / "screenshots"
    for name in ("20260911-120130.png", "20260911-120245.png", "20260911-130000.png"):
        add_shot(tmp_path, name)
    (tmp_path / "games" / "testgame" / "sessions.jsonl").write_text(
        json.dumps(
            {
                "session": SID,
                "game": "testgame",
                "started_at": "2026-09-11T12:00:00+02:00",
                "ended_at": "2026-09-11T12:03:20+02:00",
                "duration_s": 200,
                "source": "daemon",
                "recording": str(rec),
            }
        )
        + "\n"
    )

    more_frames_before_the_ending_than_gallery_slots = img.GALLERY_FRAME_TARGET + img.TAIL_RESERVE
    res, journal_dir = run_process(
        tmp_path, fakebin, {"max_images": more_frames_before_the_ending_than_gallery_slots}, {"FAKE_UNIVERSE_EXIT": "1"}, recording=rec
    )
    assert res.returncode == 0, res.stderr
    assert "core unavailable" in res.stderr

    entry = json.loads((journal_dir / f"{SID}.json").read_text())
    assert validate_entry(entry) == []
    assert entry["session"] == SID and entry["game"] == "testgame" and entry["provider"] == "stub" and entry["lang"] == "en"
    assert entry["title"] == "Stub session of Test Game: Redux"
    assert entry["paragraphs"][0].startswith("You played Test Game: Redux")
    assert [p for p in entry["paragraphs"] if p.startswith("- ")] == [
        "- **Main quest:** Reached the first checkpoint.",
        "- **Exploration:** Looked at every image, all of them.",
    ]
    assert entry["next_up"] == "Resume at the first checkpoint and keep going."
    assert entry["written_at"][:10] == datetime.now().strftime("%Y-%m-%d") and entry["written_at"][19] in "+-"
    assert datetime.fromisoformat(entry["started_at"]) == datetime.fromisoformat("2026-09-11T12:00:00+02:00")
    assert datetime.fromisoformat(entry["ended_at"]) == datetime.fromisoformat("2026-09-11T12:03:20+02:00") and entry["duration_s"] == 200
    shots = [i for i in entry["images"] if "/" not in i]
    frames = [i for i in entry["images"] if "/" in i]
    assert shots == ["20260911-120130.png", "20260911-120245.png"]
    assert 1 <= len(frames) <= img.GALLERY_FRAME_TARGET - 2
    assert frames == [f"attachments/{SID}-{n}.png" for n in range(1, len(frames) + 1)]
    assert all((shots_dir / f).stat().st_size > 0 for f in shots)
    assert all((journal_dir / f).stat().st_size > 0 for f in frames)
    second_inside_the_ending = 200 - img.TAIL_WINDOW_SEC / 2
    with ThreadPoolExecutor(max_workers=2) as pool:
        last_frame = pool.submit(img.grab_frame, str(journal_dir / frames[-1]), 0, str(tmp_path / "last.png"))
        ending = pool.submit(img.grab_frame, str(rec), second_inside_the_ending, str(tmp_path / "ending.png"))
    assert img.hamming(last_frame.result()[0], ending.result()[0]) < img.DUP_DISTANCE

    args = (fakebin / "universe.args").read_text().splitlines()
    assert args[:2] == ["journal-add", SID]
    assert json.loads(args[2]) == entry
    pending_seen_by_core(fakebin)
    assert state_files(journal_dir) == []

    memory = json.loads((tmp_path / "data" / "memory" / "testgame.json").read_text())
    assert memory["profile"] == "arcade" and memory["language"] == "en" and "Stub Hero" in memory["entities"]["characters"]

    assert list((tmp_path / "data" / "work").iterdir()) == []


def test_stub_pipeline_hands_off_to_the_core_in_the_forced_language(tmp_path, fakebin):
    add_shot(tmp_path)
    res, journal_dir = run_process(tmp_path, fakebin, {"language": "fr"})
    assert res.returncode == 0, res.stderr
    assert not (journal_dir / f"{SID}.json").exists()
    args = (fakebin / "universe.args").read_text().splitlines()
    entry = json.loads(args[2])
    assert args[:2] == ["journal-add", SID] and (entry["provider"], entry["lang"], entry["images"]) == ("stub", "fr", [SHOT])
    pending_seen_by_core(fakebin)
    assert state_files(journal_dir) == []


@pytest.mark.parametrize(
    ("stderr", "tries"), [("universe: not found: game testgame", 1), ("universe: io: No such file or directory", CORE_ATTEMPTS)], ids=["game gone", "core down"]
)
def test_only_an_unreachable_core_is_asked_again_before_the_entry_is_written_directly(tmp_path, fakebin, stderr, tries):
    add_shot(tmp_path)
    res, journal_dir = run_process(tmp_path, fakebin, {}, {"FAKE_UNIVERSE_EXIT": "1", "FAKE_UNIVERSE_STDERR": stderr})
    assert res.returncode == 0, res.stderr
    assert (fakebin / "universe.calls").read_text().splitlines() == ["journal-add"] * tries
    assert validate_entry(json.loads((journal_dir / f"{SID}.json").read_text())) == []


@pytest.mark.parametrize(
    ("settings", "shot"), [({"enabled": False}, True), ({"provider": ""}, True), ({}, False)], ids=["disabled", "no model chosen", "nothing to journal"]
)
def test_a_session_with_nothing_to_write_is_left_alone(tmp_path, fakebin, settings, shot):
    if shot:
        add_shot(tmp_path)
    res, journal_dir = run_process(tmp_path, fakebin, settings)
    assert res.returncode == 0, res.stderr
    assert not (fakebin / "universe.args").exists() and list(journal_dir.iterdir()) == []


def test_codex_quota_defers_the_session_until_the_wall_lifts(tmp_path, fakebin):
    add_shot(tmp_path)
    resets_at = int((datetime.now() + timedelta(days=3)).replace(microsecond=0).timestamp())
    fake_codex(fakebin, "You have hit your usage limit.", resets_at=resets_at)
    res, journal_dir = run_process(tmp_path, fakebin, {"provider": "codex"})
    assert res.returncode == 75 and "usage limit reached" in res.stderr
    assert not (fakebin / "universe.args").exists() and (fakebin / "codex.calls").read_text() == "app-server\nexec\napp-server\n"
    entry = deferred_file(journal_dir)
    assert entry["reason"] == "codex quota reached" and entry["provider"] == "codex"
    assert datetime.fromisoformat(entry["until"]).timestamp() == resets_at, "the entry waits for codex's own reset instant"
    assert entry["attempts"] == 0, "a wall nobody can climb is not a try"
    saved = json.loads((tmp_path / "data" / "quota.json").read_text())
    assert datetime.fromisoformat(saved["until"]).timestamp() == resets_at and saved["provider"] == "codex"

    res, _ = run_process(tmp_path, fakebin, {"provider": "codex"})
    assert res.returncode == 75 and "deferring" in res.stderr
    assert (fakebin / "codex.calls").read_text() == "app-server\nexec\napp-server\n", "the wall is read from the file, codex is not asked again"
    assert deferred_file(journal_dir)["reason"] == "codex quota reached"


def test_a_failing_model_defers_then_gives_up(tmp_path, fakebin):
    add_shot(tmp_path)
    fake_codex(fakebin, "Reconnecting... 5/5")
    seen = []
    for run in range(1, 4):
        res, journal_dir = run_process(tmp_path, fakebin, {"provider": "codex"})
        seen.append(res.returncode)
        if run < 3:
            entry = deferred_file(journal_dir)
            assert entry["attempts"] == run and "codex exited 1" in entry["reason"]
            assert datetime.fromisoformat(entry["until"]) > datetime.now().astimezone(), "the session waits before another try"
            (journal_dir / f"{SID}.deferred.json").write_text(json.dumps({**entry, "until": "2020-01-01T00:00:00+01:00"}))
    assert seen == [75, 75, 1], "two tries put the session off, the third gives up"
    assert "gave up after 3 tries" in failed_file(journal_dir)
    assert not (fakebin / "universe.args").exists()
    assert (fakebin / "codex.calls").read_text().splitlines().count("exec") == 3 * providers.ATTEMPTS


def signed_out_entry(journal_dir):
    entry = deferred_file(journal_dir)
    assert entry["reason"] == "codex is signed out: run codex login" and entry["attempts"] == 0, "signing in again is the user's, not a try"
    wait = datetime.fromisoformat(entry["until"]) - datetime.now().astimezone()
    assert timedelta(minutes=14) < wait <= timedelta(minutes=15), "a check costs a second: soon after the sign-in, the entry follows"
    (journal_dir / f"{SID}.deferred.json").write_text(json.dumps({**entry, "until": "2020-01-01T00:00:00+01:00"}))


@pytest.mark.parametrize("before_any_work", [True, False], ids=["the account says no", "the model's run says no"])
def test_a_signed_out_codex_puts_the_session_off_without_spending_a_try(tmp_path, fakebin, before_any_work):
    add_shot(tmp_path)
    if before_any_work:
        fake_codex(fakebin, "never run", account_error="codex account authentication required to read rate limits")
    else:
        event = '{"type":"turn.failed","error":{"message":"workspace routing discovery unauthorized (401)"}}'
        write_shim(fakebin / "codex", f'echo "$1" >> "{fakebin}/codex.calls"\n[ "$1" = exec ] || exit 1\necho \'{event}\'\nexit 1')
    for _ in range(4):
        res, journal_dir = run_process(tmp_path, fakebin, {"provider": "codex"})
        assert res.returncode == 75, res.stderr
        signed_out_entry(journal_dir)
    assert (fakebin / "codex.calls").read_text() == ("app-server\n" if before_any_work else "app-server\nexec\n") * 4, "the model is asked once a run at most"
    assert (tmp_path / "data" / "work" / SID).exists() != before_any_work, "no frame is taken for an account that says no"


def test_the_check_hook_says_whether_codex_is_signed_in(tmp_path, fakebin):
    def check(provider):
        env = {**os.environ, "PATH": f"{fakebin}:{os.environ.get('PATH', '')}", "MODULE_SETTINGS_JSON": json.dumps({"provider": provider})}
        res = subprocess.run([sys.executable, str(BIN_DIR / "check")], env=env, capture_output=True, text=True, check=False)
        assert res.returncode == 0, res.stderr
        return [json.loads(line) for line in res.stdout.splitlines()]

    fake_codex(fakebin, "never run", account_error="failed to fetch codex rate limits: GET https://chatgpt.com/backend-api/wham/usage failed: 401 Unauthorized")
    assert [(c["check"], c["ok"]) for c in check("codex")] == [("codex-signin", False)]
    fake_codex(fakebin, "never run", resets_at=int(datetime.now().timestamp()) + 3600)
    assert [(c["check"], c["ok"]) for c in check("codex")] == [("codex-signin", True)]
    fake_codex(fakebin, "never run")
    assert [(c["check"], c["ok"]) for c in check("codex")] == [("codex-signin", True)], "no answer is no alarm"
    assert check("openai") == [] and check("") == []


CLI_LOGIN = {"claude": "claude auth login", "antigravity": "agy login", "grok": "grok login", "copilot": "copilot login", "vibe": "vibe --setup"}
CLI_BIN = {"claude": "claude", "antigravity": "agy", "grok": "grok", "copilot": "copilot", "vibe": "vibe"}
CLIS_UNDER_TEST = list(CLI_LOGIN)


def cli_success(provider):
    if provider == "claude":
        return json.dumps({"is_error": False, "result": "{}", "structured_output": ANSWER})
    if provider == "antigravity":
        return json.dumps({"status": "SUCCESS", "response": json.dumps(ANSWER), "structured_output": ANSWER})
    return "```json\n" + json.dumps(ANSWER) + "\n```"


def cli_failure(provider, text, reset=None):
    """What `provider` prints when `text` is the account's complaint."""
    if provider == "claude":
        return json.dumps({"is_error": True, "result": text + (f"|{reset}" if reset else "")}), ""
    if provider == "antigravity":
        return json.dumps({"status": "ERROR", "error": text}), ""
    return "", text


def fake_cli(fakebin, provider, stdout="", stderr="", code=0, signed_in=None):
    """The `provider` CLI as a shim: records argv and stdin of a run, answers the sign-in check with `signed_in`."""
    binary = CLI_BIN[provider]
    check = ""
    if provider == "claude":
        reply = json.dumps({"loggedIn": signed_in})
        check = f'if [ "$1 $2" = "auth status" ]; then echo \'{reply}\'; exit 0; fi\n'
    if provider == "antigravity":
        check = f'if [ "$1 $2" = "login --status" ]; then exit {0 if signed_in else 1}; fi\n'
    write_shim(
        fakebin / binary,
        f"""{check}echo run >> "{fakebin}/{binary}.runs"
printf '%s\\n' "$@" > "{fakebin}/{binary}.args"
cat > "{fakebin}/{binary}.stdin"
cat <<'OUT'
{stdout}
OUT
echo '{stderr}' >&2
exit {code}""",
    )


@pytest.mark.parametrize("provider", CLIS_UNDER_TEST)
def test_a_subscription_cli_is_run_headless_and_its_entry_lands(tmp_path, fakebin, provider):
    add_shot(tmp_path)
    fake_cli(fakebin, provider, cli_success(provider), signed_in=True)
    res, journal_dir = run_process(tmp_path, fakebin, {"provider": provider, "model": "m-x"})
    assert res.returncode == 0, res.stderr
    binary = CLI_BIN[provider]
    args = (fakebin / f"{binary}.args").read_text().splitlines()
    sent = "\n".join(args) + (fakebin / f"{binary}.stdin").read_text()
    shot = str(tmp_path / "games" / "testgame" / "screenshots" / SHOT)
    assert args[0] in ("-p", "--no-auto-update") and "m-x" in args
    assert (shot in sent) == (provider in ("claude", "copilot")), "only the CLIs that take a picture are handed its path"
    assert (providers.NO_IMAGES in sent) == (provider not in ("claude", "copilot"))
    if provider in ("claude", "antigravity"):
        assert json.loads(args[args.index("--json-schema") + 1]) == pr.OUTPUT_SCHEMA
    if provider == "claude":
        assert "--add-dir" in args and "Read,WebSearch" in args
    if provider == "copilot":
        assert args[args.index("--attachment") + 1] == shot
    entry = json.loads((fakebin / "universe.args").read_text().splitlines()[2])
    assert entry["title"] == ANSWER["title"] and state_files(journal_dir) == []


@pytest.mark.parametrize("provider", ["claude", "antigravity"])
def test_a_subscription_cli_answering_in_prose_is_tried_again(tmp_path, fakebin, provider):
    add_shot(tmp_path)
    prose = {"claude": {"is_error": False, "result": "sorry, no"}, "antigravity": {"status": "SUCCESS", "response": "sorry, no"}}[provider]
    fake_cli(fakebin, provider, json.dumps(prose), signed_in=True)
    res, _ = run_process(tmp_path, fakebin, {"provider": provider})
    assert (fakebin / f"{CLI_BIN[provider]}.runs").read_text().count("run") == providers.ATTEMPTS, res.stderr


@pytest.mark.parametrize("provider", CLIS_UNDER_TEST)
def test_a_subscription_cli_out_of_quota_defers_the_session(tmp_path, fakebin, provider):
    add_shot(tmp_path)
    resets_at = int((datetime.now() + timedelta(days=2)).replace(microsecond=0).timestamp())
    stdout, stderr = cli_failure(provider, "Claude AI usage limit reached" if provider == "claude" else "rate limit exceeded: quota", resets_at)
    fake_cli(fakebin, provider, stdout, stderr, code=1, signed_in=True)
    for _ in range(2):
        res, journal_dir = run_process(tmp_path, fakebin, {"provider": provider})
        assert res.returncode == 75, res.stderr
        entry = deferred_file(journal_dir)
        assert entry["reason"] == f"{provider} quota reached" and entry["attempts"] == 0
    until = datetime.fromisoformat(entry["until"])
    if provider == "claude":
        assert until.timestamp() == resets_at, "claude says when the window reopens"
    else:
        assert timedelta(hours=5) < until - datetime.now().astimezone() <= timedelta(hours=6)
    assert (fakebin / f"{CLI_BIN[provider]}.runs").read_text().count("run") == 1, "the second run reads the wall from the file and asks nothing"


@pytest.mark.parametrize("provider", ["claude", "antigravity"])
def test_an_answer_that_mentions_quota_or_signing_in_is_no_failure_of_the_account(tmp_path, fakebin, provider):
    add_shot(tmp_path)
    text = "Out of quota again, so I had to sign in: not logged in, please run /login, error 429 and 401"
    fake_cli(fakebin, provider, text, signed_in=True)
    res, journal_dir = run_process(tmp_path, fakebin, {"provider": provider})
    assert (fakebin / f"{CLI_BIN[provider]}.runs").read_text().count("run") == providers.ATTEMPTS, "a try each, as for any answer that is no entry"
    assert not (tmp_path / "data" / "quota.json").exists(), "no wall is recorded"
    reason = deferred_file(journal_dir)["reason"]
    assert "quota reached" not in reason and "signed out" not in reason, res.stderr


@pytest.mark.parametrize("provider", CLIS_UNDER_TEST)
def test_a_signed_out_subscription_cli_puts_the_session_off_without_a_try(tmp_path, fakebin, provider):
    add_shot(tmp_path)
    stdout, stderr = cli_failure(provider, "Not logged in. Please run /login")
    fake_cli(fakebin, provider, stdout, stderr, code=1, signed_in=False)
    res, journal_dir = run_process(tmp_path, fakebin, {"provider": provider})
    assert res.returncode == 75, res.stderr
    entry = deferred_file(journal_dir)
    assert entry["reason"] == f"{CLI_BIN[provider]} is signed out: run {CLI_LOGIN[provider]}" and entry["attempts"] == 0
    asked_before_any_work = provider in ("claude", "antigravity")
    assert (tmp_path / "data" / "work" / SID).exists() != asked_before_any_work, "a CLI that can say refuses before a frame is taken"


def test_the_check_hook_says_whether_a_subscription_cli_is_signed_in(tmp_path, fakebin):
    def check(provider, **settings):
        env = {**os.environ, "PATH": f"{fakebin}:{os.environ.get('PATH', '')}", "MODULE_SETTINGS_JSON": json.dumps({"provider": provider, **settings})}
        res = subprocess.run([sys.executable, str(BIN_DIR / "check")], env=env, capture_output=True, text=True, check=False)
        assert res.returncode == 0, res.stderr
        return [(c["check"], c["ok"], c["fix"]) for c in map(json.loads, res.stdout.splitlines())]

    for provider in ("claude", "antigravity"):
        fake_cli(fakebin, provider, signed_in=False)
        assert check(provider) == [(f"{provider}-signin", False, f"run {CLI_LOGIN[provider]} in a terminal")]
        fake_cli(fakebin, provider, signed_in=True)
        assert check(provider)[0][:2] == (f"{provider}-signin", True)
    for provider in ("grok", "copilot", "vibe"):
        runs = fakebin / f"{CLI_BIN[provider]}.runs"
        fake_cli(fakebin, provider, "", "Error: not logged in, run login", code=1, signed_in=False)
        assert check(provider)[0][:2] == (f"{provider}-signin", True), "unasked, no alarm"
        assert not runs.exists(), "and no request spent on a metered plan"
        fake_cli(fakebin, provider, "ok", signed_in=True)
        assert check(provider, test_signin=True)[0][:2] == (f"{provider}-signin", True)
        assert runs.exists(), "asked, the one-word request goes out"
        fake_cli(fakebin, provider, "", "Error: not logged in, run login", code=1, signed_in=False)
        assert check(provider, test_signin=True)[0][:2] == (f"{provider}-signin", False), "no status command: a one-word prompt shows the refusal"
        fake_cli(fakebin, provider, "", "network down", code=1, signed_in=False)
        assert check(provider, test_signin=True)[0][:2] == (f"{provider}-signin", True), "any other failure is no alarm"


def test_blank_recording_marks_the_session_failed(tmp_path, fakebin):
    rec = tmp_path / "rec.mkv"
    make_mkv(rec, "color=c=black", 60, size="64x48", rate=1)
    res, journal_dir = run_process(tmp_path, fakebin, {"max_images": 1}, recording=rec)
    assert res.returncode == 1 and "holds no picture" in res.stderr
    assert not (fakebin / "universe.args").exists()
    assert failed_file(journal_dir) == "the recording holds no picture and no screenshot covers the session"


def test_codex_exec_arguments(tmp_path, monkeypatch):
    calls = []
    answer = {
        "title": "Into the Dome",
        "body": "You did things.\n\n- **Boss:** Beat it.",
        "next": "Go on.",
        "images": {"gallery": [2, 1], "unusable": []},
        "memory": {"synopsis": "s", "entities": {"characters": [], "places": [], "bosses": []}, "language": "en", "profile": "narrative"},
    }

    def fake_run(args, **kw):
        calls.append((args, kw))
        Path(args[args.index("-o") + 1]).write_text(json.dumps(answer))
        return subprocess.CompletedProcess(args, 0, "", "")

    monkeypatch.setattr(providers.subprocess, "run", fake_run)
    ims = [img.Image("/tmp/a.png", datetime(2026, 9, 11, 12, 1), "frame"), img.Image("/tmp/b.png", datetime(2026, 9, 11, 12, 2), "frame", True)]
    brief = pr.build_user_prompt("Test", datetime(2026, 9, 11, 12, 0), datetime(2026, 9, 11, 12, 30), 1800, 1, 1800, ims, "", None)
    opts = providers.Options(provider="codex", model="gpt-5.6-sol")
    out = providers.run_codex(opts, pr.system_prompt(), brief, ims, str(tmp_path))
    assert out == answer
    args, kw = calls[0]
    schema = str(tmp_path / "schema.json")

    def values(flag):
        return [args[i + 1] for i, a in enumerate(args[:-1]) if a == flag]

    assert args[:2] == ["codex", "exec"] and {"--json", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check"} <= set(args)
    assert (values("-C"), values("-s"), values("--disable")) == ([str(tmp_path)], ["read-only"], ["browser_use", "computer_use"])
    assert {
        "approval_policy=never",
        "model=gpt-5.6-sol",
        "model_reasoning_effort=high",
        "project_doc_max_bytes=0",
        "tools.web_search=true",
        "mcp_servers={}",
    } <= set(values("-c"))
    assert (values("-i"), values("--output-schema"), values("-o")) == (["/tmp/a.png", "/tmp/b.png"], [schema], [str(tmp_path / "entry.json")])
    assert args[-1].startswith(pr.SYSTEM_PROMPT + "\n\n---\n\nGame: Test\nSession: 2026-09-11, 12:00 to 12:30 (30 min)\nHistory: 1st session")
    assert (
        "- image 1: image auto-extracted from the recording, around 12:01\n- image 2: image auto-extracted from the recording, FINAL MOMENTS of the session, around 12:02"
        in args[-1]
    )
    assert kw["cwd"] == str(tmp_path) and kw["timeout"] == providers.TIMEOUT_S
    assert json.loads(Path(schema).read_text()) == pr.OUTPUT_SCHEMA

    for latest in ("latest", ""):
        providers.run_codex(providers.Options(provider="codex", model=latest), pr.system_prompt(), brief, ims, str(tmp_path))
        args = calls[-1][0]
        assert not [v for v in values("-c") if v.startswith("model=")], "Latest leaves the model to codex's own default"


def test_codex_quota_wall_and_retry(tmp_path, fakebin, monkeypatch):
    monkeypatch.setenv("PATH", f"{fakebin}:{os.environ['PATH']}")

    def run():
        (fakebin / "codex.calls").unlink(missing_ok=True)
        providers.run_codex(providers.Options(model="m"), "system", "brief", [], str(tmp_path))

    def execs():
        return (fakebin / "codex.calls").read_text().splitlines().count("exec")

    fake_codex(fakebin, "You've hit your usage limit. Try again at Sep 7th, 2026 12:07 PM.")
    with pytest.raises(providers.QuotaExceeded) as info:
        run()
    assert info.value.until == datetime(2026, 9, 7, 12, 7) and execs() == 1, "codex cannot say when: the prose does"

    # The typed event decides, not everything codex printed; codex's own instant wins over the prose
    chatter = '{"type":"item.completed","item":{"type":"agent_message","text":"you hit your usage limit? no"}}\n'
    walled = '{"type":"turn.failed","error":{"message":"You have hit your usage limit. Try again at 3:40 PM."}}\n'
    fake_codex(fakebin, "", resets_at=int(datetime(2026, 9, 27, 15, 40).timestamp()), stdout=chatter + walled)
    with pytest.raises(providers.QuotaExceeded) as info:
        run()
    assert info.value.until == datetime(2026, 9, 27, 15, 40)

    # A limit or a 401 mentioned outside the failure event is neither the wall nor a sign-out
    for said in ("the tool output said: you hit your usage limit", "tool output: HTTP 401"):
        fake_codex(fakebin, said, stdout='{"type":"turn.failed","error":{"message":"stream disconnected"}}\n')
        with pytest.raises(providers.Transient):
            run()

    assert providers.limit_reset_from(
        {"rateLimits": {"primary": {"usedPercent": 100, "resetsAt": 1700000000}, "secondary": {"usedPercent": 100, "resetsAt": 1700003600}}}
    ) == datetime.fromtimestamp(1700003600)
    assert providers.limit_reset_from(
        {"rateLimits": {"primary": {"usedPercent": 100, "resetsAt": 1700003600}, "secondary": {"usedPercent": 5, "resetsAt": 1700900000}}}
    ) == datetime.fromtimestamp(1700003600)
    assert providers.limit_reset_from({"rateLimits": {"primary": {"usedPercent": 12, "resetsAt": 1700003600}}}) is None
    assert providers.limit_reset_from(None) is None

    fake_codex(fakebin, "Reconnecting... 5/5")
    with pytest.raises(providers.Transient):
        run()
    assert execs() == providers.ATTEMPTS


def test_acceptance_of_model_fields():
    assert pr.accept_result({"body": "Je vais vérifier les noms.", "next": "x"}) is None
    r = pr.accept_result(
        {
            "title": '"The Dome — Again."',
            "body": "Voici le résumé de la session :\nTu as fait X — puis Y.\n\n**Reprise :** Continue.",
            "next": "**Next up:** Go on – now.",
        }
    )
    assert r["title"] == "The Dome, Again" and r["body"] == "Tu as fait X, puis Y." and r["next"] == "Go on, now."
    assert pr.paragraphs_from_body("Intro.\nMore.\n\n- a\n* b\n\nOutro.") == ["Intro. More.", "- a", "- b", "Outro."]
    merged = pr.merge_memory(
        {
            "synopsis": "A long synopsis about the whole story so far.",
            "entities": {"characters": ["Zach"], "places": [], "bosses": []},
            "language": "en",
            "profile": "narrative",
        },
        {"synopsis": "Short.", "entities": {"characters": ["zach", "Amelia"], "places": ["Ophir"], "bosses": []}, "language": "french", "profile": "arcade"},
    )
    assert merged == {
        "synopsis": "A long synopsis about the whole story so far.",
        "entities": {"characters": ["Zach", "Amelia"], "places": ["Ophir"], "bosses": []},
        "language": "fr",
        "profile": "narrative",
    }


def run_choices(tmp_path, settings, codex_body, key="model"):
    bindir = tmp_path / "fakebin"
    bindir.mkdir(exist_ok=True)
    write_shim(bindir / "codex", codex_body)
    env = dict(os.environ)
    env.update({"PATH": f"{bindir}:{env.get('PATH', '')}", "MODULE_SETTINGS_JSON": json.dumps(settings)})
    return subprocess.run([sys.executable, str(BIN_DIR / "choices"), key], env=env, capture_output=True, text=True, check=False)


def model_list(*rows):
    """A codex whose `app-server` answers `model/list` with `rows`: (model, efforts, isDefault, hidden)."""
    data = [
        {"id": m, "model": m, "isDefault": default, "hidden": hidden, "supportedReasoningEfforts": [{"reasoningEffort": e, "description": ""} for e in efforts]}
        for m, efforts, default, hidden in rows
    ]
    reply = json.dumps({"id": 2, "result": {"data": data, "nextCursor": None}})
    return f'[ "$1" = app-server ] || exit 2\nread -r _init; echo \'{{"id":1,"result":{{}}}}\'; read -r _initialized; read -r _req\necho \'{reply}\'\nexit 0'


def test_choices_lists_the_providers_models(tmp_path):
    codex = model_list(
        ("gpt-6.1-sol", ["low", "medium", "high", "xhigh", "max", "ultra"], True, False),
        ("gpt-reserve", ["low"], False, True),
        ("gpt-5.6-luna", ["low", "medium", "high", "xhigh"], False, False),
    )
    res = run_choices(tmp_path, {"provider": "codex"}, codex)
    assert res.returncode == 0, res.stderr
    assert json.loads(res.stdout) == ["latest", "gpt-6.1-sol", "gpt-5.6-luna"], "Latest first, then codex's catalog in its order"

    efforts = {
        model: json.loads(run_choices(tmp_path, {"provider": "codex", "model": model}, codex, "effort").stdout) for model in ("latest", "", "gpt-5.6-luna")
    }
    assert efforts == {
        "latest": ["low", "medium", "high", "xhigh", "max", "ultra"],
        "": ["low", "medium", "high", "xhigh", "max", "ultra"],
        "gpt-5.6-luna": ["low", "medium", "high", "xhigh"],
    }, "the efforts follow the chosen model, Latest's being codex's default"

    res = run_choices(tmp_path, {"provider": "stub"}, "exit 2")
    assert json.loads(res.stdout) == []

    res = run_choices(tmp_path, {"provider": "codex"}, "exit 1")
    assert res.returncode == 0 and json.loads(res.stdout) == ["latest"]
    res = run_choices(tmp_path, {"provider": "codex", "model": "gpt-5.6-luna"}, "exit 1", "effort")
    assert res.returncode == 0 and json.loads(res.stdout) == providers.EFFORTS


ANSWER = {
    "title": "Into the Dome",
    "body": "You walked in.",
    "next": "Walk out.",
    "images": {"gallery": [1], "unusable": []},
    "memory": {"synopsis": "s", "entities": {"characters": [], "places": [], "bosses": []}, "language": "en", "profile": "arcade"},
}


def answering_codex(fakebin, answer=ANSWER):
    """`codex exec` writes `answer` to its -o file, unless a `codex.broken` marker is there."""
    body = "\n".join(
        [
            f'echo "$1" >> "{fakebin}/codex.calls"',
            'if [ "$1" != exec ]; then exit 1; fi',
            f'if [ -e "{fakebin}/codex.broken" ]; then echo \'{{"type":"turn.failed","error":{{"message":"stream disconnected"}}}}\'; exit 1; fi',
            'out=""',
            'while [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; shift; done',
            "cat > \"$out\" <<'JSON'",
            json.dumps(answer),
            "JSON",
            "exit 0",
        ]
    )
    write_shim(fakebin / "codex", body)


def test_a_rejected_entry_is_kept_for_the_next_run(tmp_path, fakebin):
    """The answer the model gave outlives a failed handoff: the next run delivers it without asking again."""
    add_shot(tmp_path)
    answering_codex(fakebin)
    settings = {"provider": "codex"}
    res, journal_dir = run_process(tmp_path, fakebin, settings, {"FAKE_UNIVERSE_EXIT": "1", "FAKE_UNIVERSE_STDERR": "universe: invalid: bad"})
    assert res.returncode == 1 and failed_file(journal_dir) == "the core rejected the entry"
    assert not (tmp_path / "data" / "memory").exists()
    saved = json.loads((tmp_path / "data" / "work" / SID / "answer.json").read_text())
    assert saved["raw"] == ANSWER, "the model's answer waits in the work directory"

    (fakebin / "codex.broken").write_text("")
    res, journal_dir = run_process(tmp_path, fakebin, settings)
    assert res.returncode == 0, res.stderr
    assert "reusing the answer" in res.stderr
    entry = json.loads((fakebin / "universe.args").read_text().splitlines()[2])
    assert entry["title"] == "Into the Dome" and entry["paragraphs"] == ["You walked in."]
    assert (fakebin / "codex.calls").read_text().splitlines() == ["app-server", "exec"], "the model is asked once, and a kept answer needs no account"
    assert not (tmp_path / "data" / "work" / SID).exists(), "a delivered entry takes its work with it"


def test_a_rewrite_replaces_the_entry_and_asks_again(tmp_path, fakebin):
    add_shot(tmp_path)
    res, journal_dir = run_process(tmp_path, fakebin, {}, {"FAKE_UNIVERSE_EXIT": "1"})
    assert res.returncode == 0 and (journal_dir / f"{SID}.json").exists()
    first = json.loads((journal_dir / f"{SID}.json").read_text())

    res, _ = run_process(tmp_path, fakebin, {}, {"FAKE_UNIVERSE_EXIT": "1"})
    assert "already exists" in res.stderr
    res, _ = run_process(tmp_path, fakebin, {}, {"FAKE_UNIVERSE_EXIT": "1", "JOURNAL_REWRITE": "1"})
    assert res.returncode == 0, res.stderr
    again = json.loads((journal_dir / f"{SID}.json").read_text())
    assert again["written_at"] >= first["written_at"] and again["title"] == first["title"]
    assert state_files(journal_dir) == []


def test_a_prompt_file_replaces_the_built_in_prompt(tmp_path, fakebin):
    add_shot(tmp_path)
    prompt_file = tmp_path / "house-style.txt"
    prompt_file.write_text("Write it like a ship's log.")
    write_shim(fakebin / "codex", f'printf "%s" "${{@: -1}}" > "{fakebin}/codex.prompt"\nexit 1')
    run_process(tmp_path, fakebin, {"provider": "codex", "prompt_file": str(prompt_file), "web_search": False})
    sent = (fakebin / "codex.prompt").read_text()
    assert sent.startswith("Write it like a ship's log.")
    assert pr.LOCATING_OFFLINE in sent and "You keep the user's play journal." not in sent
    assert "-c\ntools.web_search=false" in "\n".join(providers.codex_args("m", [], "s", "o", "p", ".", web_search=False))


@pytest.fixture
def endpoint():
    """An OpenAI-style endpoint on localhost: `answer(payload)` gives (status, body, headers) for each request, `seen` keeps them."""
    seen = []
    state = SimpleNamespace(answer=lambda payload: (200, chat_reply(), {}))

    class Handler(BaseHTTPRequestHandler):
        def answer(self):
            sent = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            payload = json.loads(sent) if sent else None
            seen.append(SimpleNamespace(method=self.command, path=self.path, auth=self.headers.get("Authorization"), payload=payload))
            status, body, headers = state.answer(payload)
            data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
            self.send_response(status)
            for name, value in headers.items():
                self.send_header(name, value)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        do_GET = do_POST = answer

        def log_message(self, *args):
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()
    state.url, state.seen = f"http://127.0.0.1:{server.server_port}/v1", seen
    yield state
    server.shutdown()
    server.server_close()


def chat_reply(answer=ANSWER):
    return {"choices": [{"message": {"content": answer if isinstance(answer, str) else json.dumps(answer)}}]}


def openai_opts(endpoint, **kw):
    return providers.Options(provider="openai", model="gpt-x", base_url=endpoint.url, api_key="sk-test", **kw)


def png(tmp_path, name="a.png"):
    make_png(tmp_path / name)
    return img.Image(str(tmp_path / name), datetime(2026, 9, 11, 12, 1), "shot")


def test_the_endpoint_gets_the_schema_the_prompt_and_the_shots_inline_and_the_entry_lands(tmp_path, fakebin, endpoint):
    make_png(tmp_path / "games" / "testgame" / "screenshots" / SHOT)
    settings = {"provider": "openai", "model": "gpt-x", "base_url": endpoint.url, "api_key": "sk-test", "effort": "medium"}
    res, journal_dir = run_process(tmp_path, fakebin, settings)
    assert res.returncode == 0, res.stderr
    [sent] = endpoint.seen
    assert (sent.method, sent.path, sent.auth) == ("POST", "/v1/chat/completions", "Bearer sk-test")
    payload = sent.payload
    assert payload["model"] == "gpt-x" and payload["messages"][0]["role"] == "system" and payload["messages"][0]["content"]
    content = payload["messages"][1]["content"]
    assert content[0]["type"] == "text" and content[0]["text"]
    [shot] = [c for c in content if c["type"] == "image_url"]
    assert shot["image_url"]["url"].startswith("data:image/jpeg;base64,")
    assert base64.b64decode(shot["image_url"]["url"].split(",", 1)[1])[:2] == b"\xff\xd8", "a real jpeg, whatever the shot was"
    schema = payload["response_format"]["json_schema"]
    assert schema["strict"] is True and schema["schema"] == pr.OUTPUT_SCHEMA
    assert payload["reasoning_effort"] == "medium" and payload["web_search_options"] == {}
    entry = json.loads((fakebin / "universe.args").read_text().splitlines()[2])
    assert entry["title"] == ANSWER["title"] and state_files(journal_dir) == []


def test_the_endpoint_is_asked_again_without_a_field_it_refuses(tmp_path, endpoint):
    def answer(payload):
        if "web_search_options" in payload:
            return 400, {"error": {"message": "Unrecognized request argument supplied: web_search_options"}}, {}
        if payload["response_format"]["type"] == "json_schema":
            return 400, {"error": {"message": "response_format.json_schema is not supported by this model"}}, {}
        return 200, chat_reply(), {}

    endpoint.answer = answer
    assert providers.run_openai(openai_opts(endpoint), "SYSTEM", "BRIEF", [], str(tmp_path)) == ANSWER
    fields = [sorted(k for k in s.payload if k in ("web_search_options", "reasoning_effort", "response_format")) for s in endpoint.seen]
    assert fields == [
        ["reasoning_effort", "response_format", "web_search_options"],
        ["reasoning_effort", "response_format"],
        ["reasoning_effort", "response_format"],
    ], "one field dropped per refusal, and a rebuilt payload does not bring back a dropped one"


# (status, body, headers) the endpoint answers -> the failure run_openai raises, and how long a quota waits.
FAILURES = {
    "rate limit": ((429, {"error": {"message": "Rate limit reached. Try again in 30s"}}, {}), providers.QuotaExceeded, (20, 40)),
    "spent account": (
        (429, {"error": {"message": "You exceeded your current quota", "code": "insufficient_quota"}}, {}),
        providers.QuotaExceeded,
        (3600, None),
    ),
    "retry-after": ((429, {"error": {"message": "slow down"}}, {"Retry-After": "120"}), providers.QuotaExceeded, (100, 140)),
    "bad key": ((401, {"error": {"message": "bad key"}}, {}), providers.Permanent, None),
    "overloaded": ((503, {"error": {"message": "overloaded"}}, {}), providers.Transient, None),
    "prose": ((200, chat_reply("sorry, no"), {}), providers.Transient, None),
    "not json": ((200, "<html>proxy</html>", {}), providers.Transient, None),
}


def test_the_endpoints_failures_are_told_apart(tmp_path, endpoint):
    for case, (reply, raised, waits) in FAILURES.items():
        endpoint.answer = lambda payload, reply=reply: reply
        with pytest.raises(raised) as info:
            providers.run_openai(openai_opts(endpoint, attempts=1), "S", "B", [], str(tmp_path))
        if waits:
            low, high = waits
            wait = (info.value.until - datetime.now()).total_seconds()
            assert low < wait and (high is None or wait < high), case
            assert info.value.provider == "openai"
    for opts in (
        providers.Options(provider="openai", model="m", base_url="https://api.example.com/v1"),
        providers.Options(provider="openai", base_url=endpoint.url, api_key="k"),
        providers.Options(provider="openai", model="latest", base_url=endpoint.url, api_key="k"),
    ):
        with pytest.raises(providers.Permanent):
            providers.run_openai(opts, "S", "B", [], str(tmp_path))
    assert len(endpoint.seen) == len(FAILURES), "no key or no model asks nothing"


def test_a_local_endpoint_such_as_ollama_needs_no_key(tmp_path, endpoint):
    endpoint.answer = lambda payload: (200, chat_reply(), {})
    opts = providers.Options(provider="openai", model="llava", base_url=endpoint.url)
    assert providers.run_openai(opts, "S", "B", [], str(tmp_path))["body"]
    assert [s.auth for s in endpoint.seen] == [None], "no key, no Authorization header"


def test_ollama_is_its_own_entry_with_the_localhost_default_and_no_key(tmp_path, endpoint):
    assert providers.endpoint_setting({"provider": "ollama"}) == "http://localhost:11434/v1", "nothing typed: the local default"
    assert providers.endpoint_setting({"provider": "ollama", "base_url": "https://api.openai.com/v1"}) == "http://localhost:11434/v1"
    assert providers.endpoint_setting({"provider": "ollama", "ollama_url": endpoint.url}) == endpoint.url
    assert providers.endpoint_setting({"provider": "openai", "base_url": "https://x/v1", "ollama_url": endpoint.url}) == "https://x/v1"
    assert "ollama" in providers.PROVIDERS and 'ollama = "' in (BIN_DIR.parent / "module.toml").read_text()
    remote = providers.Options(provider="ollama", model="llava", base_url="http://gpu-box:11434/v1")
    assert providers.api_key(remote) == "", "a remote Ollama still needs no key"
    opts = providers.Options(provider="ollama", model="llava", base_url=endpoint.url)
    endpoint.answer = lambda payload: (200, chat_reply(), {})
    assert providers.run_openai(opts, "S", "B", [], str(tmp_path))["body"]
    endpoint.answer = lambda payload: (200, {"data": [{"id": "llava"}]}, {})
    assert providers.models(opts, str(tmp_path)) == ["llava"]
    endpoint.answer = lambda payload: (429, {"error": {"message": "slow down"}}, {})
    with pytest.raises(providers.QuotaExceeded) as info:
        providers.run_openai(providers.Options(provider="ollama", model="llava", base_url=endpoint.url, attempts=1), "S", "B", [], str(tmp_path))
    assert info.value.provider == "ollama"


def test_ollama_writes_the_entry_through_the_process_hook(tmp_path, fakebin, endpoint):
    make_png(tmp_path / "games" / "testgame" / "screenshots" / SHOT)
    res, _ = run_process(tmp_path, fakebin, {"provider": "ollama", "model": "llava", "ollama_url": endpoint.url})
    assert res.returncode == 0, res.stderr
    [sent] = endpoint.seen
    assert (sent.path, sent.auth, sent.payload["model"]) == ("/v1/chat/completions", None, "llava")
    assert json.loads((fakebin / "universe.args").read_text().splitlines()[2])["title"] == ANSWER["title"]


def test_the_payload_drops_frames_until_the_request_fits(tmp_path, monkeypatch):
    monkeypatch.setattr(providers, "PAYLOAD_BUDGET_BYTES", 4000)
    shots = [png(tmp_path, "s.png")]
    frames = [img.Image(str(tmp_path / f"f{i}.png"), datetime(2026, 9, 11, 12, 2 + i), "frame") for i in range(4)]
    for f in frames:
        make_png(pathlib.Path(f.file), color="red")
    urls = providers.inline_images(shots + frames, str(tmp_path / "work"), 64)
    assert sum(len(u) for _, u in urls) <= providers.PAYLOAD_BUDGET_BYTES
    assert urls[0][0].kind == "shot", "the player's own shots are the last to go"


def test_the_endpoint_lists_its_models(tmp_path, endpoint):
    endpoint.answer = lambda payload: (200, {"data": [{"id": "gpt-x"}, {"id": "llama-3"}, {"nope": 1}]}, {})
    assert providers.models(openai_opts(endpoint), str(tmp_path)) == ["gpt-x", "llama-3"]
    assert [(s.method, s.path, s.auth) for s in endpoint.seen] == [("GET", "/v1/models", "Bearer sk-test")]
    endpoint.answer = lambda payload: (500, "down", {})
    assert providers.models(openai_opts(endpoint), str(tmp_path)) == ["gpt-x", "llama-3"], "down, the endpoint's last list stands"
    assert providers.models(openai_opts(endpoint)) == []
    assert providers.models(providers.Options(provider="stub")) == []


def test_a_stopped_run_leaves_the_session_deferred_soon(tmp_path, fakebin):
    """SIGTERM (a stopped unit, a shutdown) mid-request is not a failure of the model: the session waits minutes, not hours."""
    add_shot(tmp_path)
    pid_file = tmp_path / "codex.pid"
    write_shim(fakebin / "codex", f'[ "$1" = exec ] || exit 1\necho $$ > {pid_file}\nkill -TERM $PPID\nexec sleep 30')
    # Held between the fork and Popen's return, where the signal lands on a loaded machine and no one has the child's handle yet.
    (tmp_path / "late").mkdir()
    (tmp_path / "late" / "sitecustomize.py").write_text(
        "import subprocess, time\nfork = subprocess._fork_exec\ndef late(*args):\n    pid = fork(*args)\n    time.sleep(0.3)\n    return pid\n"
        "subprocess._fork_exec = late\n"
    )
    res, journal_dir = run_process(tmp_path, fakebin, {"provider": "codex"}, {"PYTHONPATH": str(tmp_path / "late")})
    assert res.returncode == 75
    codex = Path(f"/proc/{pid_file.read_text().strip()}/stat")
    deadline = time.monotonic() + 5
    with contextlib.suppress(FileNotFoundError, ProcessLookupError):
        while codex.read_text().rpartition(") ")[2][0] != "Z":
            assert time.monotonic() < deadline, "codex outlives the run that started it"
            time.sleep(0.01)
    entry = deferred_file(journal_dir)
    assert entry["attempts"] == 0 and "signal 15" in entry["reason"]
    waits = datetime.fromisoformat(entry["until"]) - datetime.now().astimezone()
    assert timedelta(minutes=1) < waits < timedelta(hours=1), f"the first backoff, not the last: {waits}"
