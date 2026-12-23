import contextlib
import hashlib
import io
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import time
import urllib.error
import zlib
from pathlib import Path

import pytest

GOG = Path(__file__).resolve().parents[1]
CLI = os.environ.get("UNIVERSE_BIN", "")
MINI_METRO = "1434554947"

LIBRARY_PAGE = {
    "totalPages": 1,
    "products": [
        {"id": 1434554947, "title": "Mini Metro", "image": "//images-2.gog-statics.com/abc", "releaseDate": {"date": "2015-11-06 00:00:00.000000"}},
        {"id": 1136126792, "title": "Absolute Drift", "image": None, "releaseDate": None},
    ],
}

CATALOG_PAGE = {
    "products": [
        {"id": "1434554947", "title": "Mini Metro", "releaseDate": "2015.11.06", "coverVertical": "https://x/mm.jpg"},
        {"id": "999", "title": "Metro Exodus", "releaseDate": "2019.02.15", "coverVertical": "https://x/me.jpg"},
    ]
}

BUILDS = {
    "items": [
        {"build_id": "B1", "branch": None, "version_name": "1.0", "date_published": "2024-01-01T00:00:00+0000"},
        {"build_id": "B3", "branch": "beta", "version_name": "1.2b", "date_published": "2025-06-01T00:00:00+0000"},
        {"build_id": "B2", "branch": None, "version_name": "1.1", "date_published": "2025-03-01T00:00:00+0000"},
    ]
}


def not_found(body):
    return lambda url: urllib.error.HTTPError(url, 404, "Not Found", None, io.BytesIO(json.dumps(body).encode()))


UNSUPPORTED_OS = not_found({"error": "not_found", "error_description": "Unsupported OS"})


def write_info(folder, game_id, root_id, name, build="B1", exe="Game.exe"):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / f"goggame-{game_id}.info").write_text(
        json.dumps(
            {
                "gameId": game_id,
                "rootGameId": root_id,
                "name": name,
                "buildId": build,
                "playTasks": [{"isPrimary": True, "type": "FileTask", "path": exe}, {"type": "URLTask", "link": "http://gog.com"}],
            }
        )
    )


@pytest.fixture
def env(tmp_path, monkeypatch, shims):
    (tmp_path / "data").mkdir()
    (tmp_path / "data" / "umu.json").write_text(json.dumps({"1434554947": "umu-287980"}))
    log = tmp_path / "gogdl.log"
    games = tmp_path / "games"
    scan = tmp_path / "scan"
    write_info(scan / "Mini Metro", "1434554947", "1434554947", "Mini Metro", exe="Mini Metro.exe")
    monkeypatch.setenv("SHIM_LOG", str(log))
    monkeypatch.setenv("SOURCE_DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv(
        "SOURCE_SETTINGS_JSON",
        json.dumps(
            {
                "games_dir": str(games),
                "scan_dirs": f"{scan},{tmp_path / 'missing'}",
                "auth_path": str(tmp_path / "auth" / "auth.json"),
                "install_timeout_s": 30,
                "platform": "windows",
                "with_dlcs": True,
            }
        ),
    )
    return {"tmp": tmp_path, "log": log, "games": games, "scan": scan, "data": tmp_path / "data"}


def calls(env):
    if not env["log"].exists():
        return []
    return [json.loads(line) for line in env["log"].read_text().splitlines()]


def fake_fetch(web, responses):
    web.answers.update(responses)
    return web.seen


def seed_cache(env, products=None):
    env["data"].mkdir(exist_ok=True)
    (env["data"] / "library.json").write_text(json.dumps(LIBRARY_PAGE["products"] if products is None else products))


@pytest.mark.parametrize("comet", [True, False], ids=["comet", "no-comet"])
def test_check_reports_the_login_and_comet(src, env, run, settings, monkeypatch, comet):
    monkeypatch.setattr(src.shutil, "which", lambda name: "/nix/bin/comet" if comet else None)
    settings(achievements=True)
    code, lines, _ = run("check")
    assert code == 0 and [(c["check"], c["ok"]) for c in lines] == [("gog-auth", False), ("gog-comet", comet)]
    assert lines[1]["component"] == "comet", "doctor offers the comet component"
    assert "Settings › Stores" in lines[0]["fix"], "the place to sign in, not a command"
    auth = env["tmp"] / "auth" / "auth.json"
    auth.parent.mkdir(parents=True)
    auth.write_text(json.dumps({src.GALAXY_CLIENT_ID: {"refresh_token": "r"}}))
    settings(achievements=False)
    _, lines, _ = run("check")
    assert [(c["check"], c["ok"]) for c in lines] == [("gog-auth", True)], "signed in, and no comet asked for without achievements"


def test_login_takes_the_code_out_of_the_address_it_lands_on(web, src, env, run, monkeypatch):
    seen = fake_fetch(web, {src.USER_URL: {"username": "Yasso"}})
    code, events, _ = run("login", " https://embed.gog.com/on_login_success?origin=client&code=good ")
    assert code == 0 and events == [{"event": "logged_in", "user": "Yasso"}, {"event": "done"}]
    assert seen == [(src.USER_URL, "tok")]
    call = calls(env)[0]
    assert call["args"] == ["--auth-config-path", str(env["tmp"] / "auth" / "auth.json"), "auth", "--code", "good"]
    assert call["config"] == str(env["data"] / "gogdl")
    assert (env["tmp"] / "auth" / "auth.json").read_text() == "{}"


@pytest.mark.parametrize(("code", "gogdl"), [("bad", "ok"), ("good", "offline")], ids=["refused", "offline"])
def test_a_rejected_code_signs_nobody_in(web, src, env, run, monkeypatch, code, gogdl):
    monkeypatch.setenv("SHIM_MODE", gogdl)
    fake_fetch(web, {src.USER_URL: {"username": "Yasso"}})
    exit_code, events, err = run("login", code)
    assert exit_code == (src.UNREACHABLE_EXIT if gogdl == "offline" else 1) and events == []
    assert err.rstrip().endswith(src.UNREACHABLE) == (gogdl == "offline")


def test_status_names_the_user_only_while_gogdl_holds_a_session(web, src, env, run, monkeypatch):
    fake_fetch(web, {src.USER_URL: {"username": "Yasso"}})
    code, events, _ = run("status")
    assert code == 0 and events == [{"event": "logged_in", "user": "Yasso"}, {"event": "done"}]
    monkeypatch.setenv("SHIM_MODE", "noauth")
    code, events, _ = run("status")
    assert code == 0 and events == [{"event": "done"}]


def expired_session(**fields):
    return {"access_token": "old", "refresh_token": "r", "user_id": "4242", "expires_in": 3600, "loginTime": 1, **fields}


def write_auth(env, sessions):
    auth = env["tmp"] / "auth" / "auth.json"
    auth.parent.mkdir(parents=True, exist_ok=True)
    auth.write_text(json.dumps(sessions))


@pytest.mark.parametrize(
    ("session", "gogdl", "signed_in"),
    [
        (expired_session(), "offline", True),
        (expired_session(), "noauth", False),
        ({k: v for k, v in expired_session().items() if k != "refresh_token"}, "offline", False),
        (None, "offline", False),
        (expired_session(loginTime=time.time()), "offline", True),
        ({k: v for k, v in expired_session(loginTime=time.time()).items() if k != "refresh_token"}, "offline", True),
    ],
    ids=["offline", "revoked", "no-refresh-token", "empty-auth", "live-token", "live-token-no-refresh-token"],
)
def test_status_keeps_a_session_gogdl_could_not_refresh_only_offline(src, env, run, monkeypatch, session, gogdl, signed_in):
    monkeypatch.setenv("SHIM_MODE", gogdl)
    write_auth(env, {src.GALAXY_CLIENT_ID: session} if session else {})
    (env["data"] / "user.json").write_text(json.dumps({"username": "Yasso"}))
    code, events, _ = run("status")
    assert code == 0 and events == ([{"event": "logged_in", "user": "Yasso"}] if signed_in else []) + [{"event": "done"}]


REFRESH_FAILED = "[AUTH] ERROR: Failed to refresh credentials"
REACH_FAILED = "[AUTH] ERROR: Failed to reach GOG (ConnectionError)"
GAME_CLIENT = ["--client-id", "1111", "--client-secret", "s"]
LIVE = expired_session(loginTime=time.time())
LIVE_NO_REFRESH = {k: v for k, v in LIVE.items() if k != "refresh_token"}
EXPIRED_NO_REFRESH = {k: v for k, v in expired_session().items() if k != "refresh_token"}


# Each row is what gogdl 1.3.1 and 1.4.0 do with no network.
@pytest.mark.parametrize(
    ("galaxy", "client", "args", "exit_code", "answer", "log"),
    [
        (None, None, ["--code", "c"], 0, {"error": True}, [REACH_FAILED]),
        (expired_session(), None, ["--code", "c"], 0, {"error": True}, [REFRESH_FAILED, REACH_FAILED]),
        (expired_session(), None, [], 0, None, [REFRESH_FAILED, REFRESH_FAILED]),
        (expired_session(), LIVE, GAME_CLIENT, 0, LIVE, [REFRESH_FAILED]),
        (LIVE, expired_session(), GAME_CLIENT, 0, None, [REFRESH_FAILED]),
        (LIVE_NO_REFRESH, None, [], 0, LIVE_NO_REFRESH, []),
        (EXPIRED_NO_REFRESH, LIVE, GAME_CLIENT, 1, None, []),
    ],
    ids=["code-empty-auth", "code-expired", "expired", "client-live-galaxy-expired", "client-expired", "live-no-refresh-token", "galaxy-read-first"],
)
def test_the_shim_answers_offline_as_gogdl_does(src, env, monkeypatch, galaxy, client, args, exit_code, answer, log):
    monkeypatch.setenv("SHIM_MODE", "offline")
    write_auth(env, {k: v for k, v in {src.GALAXY_CLIENT_ID: galaxy, "1111": client}.items() if v})
    path = env["tmp"] / "auth" / "auth.json"
    proc = subprocess.run(["gogdl", "--auth-config-path", str(path), "auth", *args], capture_output=True, text=True, check=False)
    assert proc.returncode == exit_code
    assert [line for line in proc.stderr.splitlines() if line.startswith("[AUTH]")] == log
    assert exit_code or json.loads(proc.stdout) == answer


def test_status_names_the_remembered_user_when_a_live_token_cannot_reach_gog(web, src, env, run):
    (env["data"] / "user.json").write_text(json.dumps({"username": "Yasso"}))
    fake_fetch(web, {src.USER_URL: OSError("offline")})
    code, events, _ = run("status")
    assert code == 0 and events == [{"event": "logged_in", "user": "Yasso"}, {"event": "done"}]


def test_library_offline_says_so_rather_than_asking_to_sign_in_again(src, env, run, monkeypatch):
    monkeypatch.setenv("SHIM_MODE", "offline")
    write_auth(env, {src.GALAXY_CLIENT_ID: expired_session()})
    code, events, err = run("library")
    assert code == src.UNREACHABLE_EXIT and events == [] and err.rstrip().endswith(src.UNREACHABLE)


def test_library_lists_the_owned_games_with_the_installs_found_on_disk(web, src, env, run, monkeypatch):
    seen = fake_fetch(web, {"https://embed.gog.com/account/getFilteredProducts": LIBRARY_PAGE})
    code, events, _ = run("library")
    assert code == 0
    assert seen == [("https://embed.gog.com/account/getFilteredProducts?mediaType=1&page=1", "tok")]
    assert [e["id"] for e in events[:-1]] == ["1434554947", "1136126792"]
    mini, drift = events[0], events[1]
    info_size = (env["scan"] / "Mini Metro" / "goggame-1434554947.info").stat().st_size
    assert mini == {
        "event": "game",
        "id": "1434554947",
        "title": "Mini Metro",
        "owned": True,
        "installed": True,
        "dir": str(env["scan"] / "Mini Metro"),
        "exe": "Mini Metro.exe",
        "build": "B1",
        "dlcs": [],
        "release_year": 2015,
        "image": "https://images-2.gog-statics.com/abc.jpg",
        "disk_size": info_size,
        "store": "gog",
        "umu_id": "umu-287980",
    }
    assert drift["installed"] is False and drift["dir"] is None and drift["release_year"] is None
    assert "disk_size" not in drift
    assert not (env["data"] / "library.json").exists(), "the core owns the library cache"


def test_library_follows_every_page(web, src, env, run, monkeypatch):
    pages = {1: {"totalPages": 2, "products": [{"id": 1, "title": "A"}]}, 2: {"totalPages": 2, "products": [{"id": 2, "title": "B"}]}}
    web.answers["https://embed.gog.com/account/getFilteredProducts"] = lambda url: pages[int(url[-1])]
    code, events, _ = run("library")
    assert code == 0 and [e["id"] for e in events[:-1]] == ["1", "2"]


def test_library_offline_fails_even_with_cache(web, src, env, run, monkeypatch):
    seed_cache(env)
    fake_fetch(web, {"https://embed.gog.com/account/getFilteredProducts": OSError("offline")})
    code, events, err = run("library")
    assert code == 1 and events == [] and "offline" in err, "the core keeps its cache; a silent fallback would hide new purchases"


def test_library_marks_partial_downloads(web, src, env, run, monkeypatch):
    fake_fetch(web, {"https://embed.gog.com/account/getFilteredProducts": LIBRARY_PAGE})
    folder = env["games"] / "Absolute Drift"
    folder.mkdir(parents=True)
    (folder / "part.bin").write_bytes(b"x" * 300)
    (folder / ".gogdl-resume").write_text("h:game:part.bin\n")
    write_info(folder, "1136126792", "1136126792", "Absolute Drift")
    (env["data"] / "partials.json").write_text(json.dumps({"1136126792": {"dir": str(folder), "download_size": 800, "disk_size": 1000}}))
    code, events, _ = run("library")
    assert code == 0
    drift = events[1]
    assert drift["installed"] is False, "a folder still holding .gogdl-resume is a download, not an install"
    assert drift["partial_dir"] == str(folder) and drift["partial_bytes"] > 300
    assert drift["download_size"] == 800 and drift["disk_size"] == 1000


def test_a_stopped_update_stays_an_install(web, src, env, run, monkeypatch):
    fake_fetch(web, {"https://embed.gog.com/account/getFilteredProducts": LIBRARY_PAGE})
    (env["scan"] / "Mini Metro" / ".gogdl-resume").write_text("h:game:part.bin\n")
    code, events, _ = run("library")
    assert code == 0
    mini = events[0]
    assert mini["installed"] is True and mini["build"] == "B1" and "partial_dir" not in mini, "the old build is still there; update resumes"


def test_search_asks_the_catalogue_and_marks_what_the_library_owns(web, src, env, run, monkeypatch):
    seed_cache(env)
    seen = fake_fetch(web, {src.CATALOG_URL: CATALOG_PAGE})
    code, events, _ = run("search", "mini", "metro")
    assert code == 0
    assert seen == [(f"{src.CATALOG_URL}?query=like%3Amini%20metro&productType=in%3Agame&limit=20", None)]
    assert [e["id"] for e in events[:-1]] == ["1434554947", "999"]
    assert events[0]["owned"] is True and events[0]["installed"] is True and events[0]["release_year"] == 2015
    assert events[0]["image"] == "https://x/mm.jpg" and events[0]["art"] == {"box_front": "https://x/mm.jpg"}
    assert events[1]["owned"] is False and events[1]["installed"] is False


def test_search_without_a_listed_library_leaves_ownership_unknown(web, src, env, run, monkeypatch):
    fake_fetch(web, {src.CATALOG_URL: CATALOG_PAGE})
    code, events, _ = run("search", "metro")
    assert code == 0 and events[0]["owned"] is None


def test_info_adds_the_shared_language_and_dlc_sizes_of_the_set_platform(env, run, settings):
    code, events, _ = run("info", "1434554947")
    assert code == 0 and events[0]["data"]["folder_name"] == "Mini Metro"
    assert (events[0]["download_size"], events[0]["disk_size"]) == (700 + 100 + 10, 1000 + 200 + 20), "shared + en-US + owned dlcs"
    assert calls(env)[0]["args"][2:] == ["info", "1434554947", "--platform", "windows", "--with-dlcs"]
    settings(with_dlcs=False, platform="linux")
    _, events, _ = run("info", "1")
    assert calls(env)[1]["args"][-3:] == ["--platform", "linux", "--skip-dlcs"]
    assert (events[0]["download_size"], events[0]["disk_size"]) == (700, 1000), "gogdl's Linux shape: the sizes at the top"


def test_size_total_falls_back_to_the_first_language(src):
    assert src.size_total({"*": {"download_size": 1, "disk_size": 2}, "de-DE": {"download_size": 10, "disk_size": 20}}) == {
        "download_size": 11,
        "disk_size": 22,
    }
    assert src.size_total({}) is None and src.size_total(None) is None


def test_install_downloads_into_the_games_folder_and_lands_the_game(env, run):
    seed_cache(env)
    code, events, _ = run("install", "1434554947")
    assert code == 0
    assert [(e["done"], e["total"]) for e in events[:2]] == [(0, 1000), (1000, 1000)], "the 50% line falls inside the interval"
    assert events[2] == {
        "event": "game",
        "id": "1434554947",
        "title": "Mini Metro",
        "owned": True,
        "installed": True,
        "dir": str(env["games"] / "Mini Metro"),
        "exe": "Mini Metro.exe",
        "build": "B2",
        "dlcs": [],
        "release_year": 2015,
        "image": "https://images-2.gog-statics.com/abc.jpg",
        "disk_size": (env["games"] / "Mini Metro" / "goggame-1434554947.info").stat().st_size,
        "store": "gog",
        "umu_id": "umu-287980",
    }
    info, call = calls(env)
    assert info["args"][2] == "info", "the folder and the sizes come from info before the download"
    assert call["args"][2:] == ["download", "1434554947", "--platform", "windows", "--with-dlcs", "--path", str(env["games"])]
    assert call["config"] == str(env["data"] / "gogdl")
    assert json.loads((env["data"] / "partials.json").read_text()) == {}, "a finished install leaves no partial"


@pytest.fixture
def universe(tmp_path, shims):
    root = tmp_path / "profile"
    env = {name: value for name, value in os.environ.items() if not name.startswith(("UNIVERSE_", "XDG_", "SHIM_"))}
    env |= {f"UNIVERSE_{kind.upper()}_HOME": str(root / kind) for kind in ("data", "config", "state", "cache")}
    env |= {"HOME": str(root / "home"), "XDG_DATA_HOME": str(root / "home" / "share"), "XDG_CONFIG_HOME": str(root / "home" / "config")}
    env |= {"UNIVERSE_MODULES_PATH": str(root / "modules"), "UNIVERSE_SOURCES_PATH": str(GOG.parent), "SHIM_LOG": str(tmp_path / "gogdl.log")}
    env |= {"DBUS_SESSION_BUS_ADDRESS": "unix:path=/dev/null/bus", "XDG_RUNTIME_DIR": str(root / "run")}
    env |= dict.fromkeys(("http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY"), "http://127.0.0.1:9")
    games = root / "games"
    for name in ("config", "modules", "run", "home", "data/sources/gog"):
        (root / name).mkdir(parents=True)
    (root / "config" / "config.toml").write_text(
        f'schema = 1\n[desktop]\nprofile = "none"\n[sources]\nenabled = ["gog"]\n[sources.gog]\ngames_dir = "{games}"\n'
    )
    (root / "data/sources/gog/library.json").write_text(json.dumps([{"id": MINI_METRO, "title": "Mini Metro", "owned": True, "installed": False}]))
    (root / "data/sources/gog/umu.json").write_text(json.dumps({MINI_METRO: "umu-287980"}))

    def universe(*args, build="B2"):
        done = subprocess.run([CLI, *args], env={**env, "SHIM_BUILD": build}, capture_output=True, text=True, check=False, timeout=20)
        assert done.returncode == 0, f"universe {' '.join(args)}: {done.stderr}"
        return done.stdout

    universe.folder = games / "Mini Metro"
    universe.trashed = root / "home" / "share" / "Trash" / "files" / "Mini Metro"
    return universe


@pytest.mark.skipif(not os.path.isfile(CLI), reason="UNIVERSE_BIN names no built CLI")
@pytest.mark.parametrize("build", ["B2", "B3"], ids=["same-build", "newer-build"])
@pytest.mark.parametrize("route", ["library-game", "not-in-your-library"])
def test_a_game_trashed_by_the_core_installs_again_whole(universe, route, build):
    universe("install", MINI_METRO, "--source", "gog")
    if route == "library-game":
        universe("uninstall", "mini-metro", "--yes")
    else:
        universe("rm", "mini-metro", "--yes")
        universe("uninstall", MINI_METRO, "--source", "gog", "--yes")
    assert not universe.folder.exists() and universe.trashed.is_dir(), "the trash, so the player can have it back"
    universe("install", MINI_METRO, "--source", "gog", build=build)
    assert sorted(p.name for p in universe.folder.iterdir()) == sorted([f"goggame-{MINI_METRO}.info", "Mini Metro.exe"])
    game = json.loads(universe("info", "mini-metro", "--json"))
    assert (game["source"]["dir"], game["source"]["build_id"]) == (str(universe.folder), build)


def test_install_over_a_whole_install_keeps_gogdls_manifest(src, env, run):
    seed_cache(env)
    assert run("install", "1434554947")[0] == 0
    manifest = env["data"] / "gogdl" / "heroic_gogdl" / "manifests" / "1434554947"
    assert manifest.is_file(), "the shim keeps gogdl's cache where gogdl does"
    kept = manifest.stat().st_mtime_ns
    code, events, err = run("install", "1434554947")
    assert code == 0 and events[-2]["installed"] is True
    assert "Nothing to do" in err and manifest.stat().st_mtime_ns == kept, "the install is there, so gogdl's diff fetches nothing"


def test_install_stopped_by_sigterm_keeps_a_resumable_partial(src, env, run, interrupt, monkeypatch):
    monkeypatch.setenv("SHIM_MODE", "partial")
    interrupt("install", "1434554947")
    folder = env["games"] / "Mini Metro"
    assert (folder / ".gogdl-resume").exists() and (folder / "part.bin").exists(), "the files stay for the resume"
    assert json.loads((env["data"] / "partials.json").read_text()) == {
        "1434554947": {"dir": str(folder), "title": "Mini Metro", "download_size": 810, "disk_size": 1220}
    }
    assert src.partial_of("1434554947")["bytes"] > 300
    assert src.scan_installs(src.load_settings(), [str(env["games"])]) == [], "not an install yet"
    shutil.rmtree(env["scan"] / "Mini Metro")
    code, events, _ = run("scan")
    stopped = next(e for e in events if e.get("id") == "1434554947" and not e["installed"])
    assert stopped["partial_dir"] == str(folder) and stopped["partial_bytes"] > 300 and stopped["title"] == "Mini Metro"
    assert stopped["disk_size"] == 1220 and stopped["download_size"] == 810
    monkeypatch.delenv("SHIM_MODE")
    code, events, _ = run("install", "1434554947")
    assert code == 0 and events[-2]["installed"] is True, "installing again resumes over the folder"
    assert not (folder / ".gogdl-resume").exists() and src.partial_of("1434554947") is None


@pytest.mark.parametrize(("mode", "timeout_s"), [("critical", 30), ("hang", 1)])
def test_an_install_gogdl_stalls_on_is_killed(env, run, settings, monkeypatch, mode, timeout_s):
    monkeypatch.setenv("SHIM_MODE", mode)
    settings(install_timeout_s=timeout_s)
    started = time.monotonic()
    code, events, _ = run("install", "1434554947")
    assert time.monotonic() - started < 5, "gogdl sleeps a minute"
    assert code == 1 and events == []


def test_an_install_gogdl_fails_lands_no_game(env, run, monkeypatch):
    monkeypatch.setenv("SHIM_EXIT", "2")
    code, events, _ = run("install", "1434554947")
    assert code == 1 and [e["event"] for e in events] == ["progress", "progress"]


def test_updates_list_every_install_against_the_published_build(web, src, env, run, monkeypatch):
    write_info(env["scan"] / "Current", "2", "2", "Current", build="B2")
    write_info(env["scan"] / "Unowned", "3", "3", "Unowned", build="B0")
    write_info(env["scan"] / "Unknown", "4", "4", "Unknown", build=None)
    seed_cache(env, LIBRARY_PAGE["products"] + [{"id": 2, "title": "Current"}, {"id": 4, "title": "Unknown"}])
    fake_fetch(web, {"https://content-system.gog.com/products/": BUILDS})
    code, events, _ = run("update")
    assert code == 0
    latest = {"remote_build": "B2", "version": "1.1", "date": "2025-03-01"}
    assert events == [
        {"event": "update", "id": "2", "title": "Current", "local_build": "B2", **latest, "local_version": "1.1", "current": True},
        {"event": "update", "id": "1434554947", "title": "Mini Metro", "local_build": "B1", **latest, "local_version": "1.0"},
        {"event": "update", "id": "4", "title": "Unknown", "local_build": None, **latest, "local_version": None},
        {"event": "update", "id": "3", "title": "Unowned", "local_build": "B0", **latest, "local_version": None, "skipped": "not owned"},
        {"event": "done"},
    ]
    assert calls(env) == []


def test_updates_without_an_answer_fail_and_one_unanswered_install_is_named(web, src, env, run, monkeypatch):
    fake_fetch(web, {"https://content-system.gog.com/products/": OSError("boom")})
    code, events, err = run("update")
    assert code == src.UNREACHABLE_EXIT and events == [] and "boom" in err and err.rstrip().endswith(src.UNREACHABLE), (
        "the cause in the log, then GOG out of reach"
    )

    write_info(env["scan"] / "Current", "2", "2", "Current", build="B2")
    write_info(env["scan"] / "Unlisted", "3", "3", "Unlisted", build="B0")
    web.answers.clear()
    fake_fetch(
        web,
        {
            "https://content-system.gog.com/products/2/": BUILDS,
            "https://content-system.gog.com/products/3/": {"items": []},
            "https://content-system.gog.com/products/": OSError("boom"),
        },
    )
    code, events, err = run("update")
    assert code == 0
    assert [(e["event"], e.get("id"), e.get("unanswered")) for e in events] == [
        ("update", "2", None),
        ("update", "1434554947", True),
        ("done", None, None),
    ], "a store with no build for it has answered; the unanswered install stays in the list"
    assert "Mini Metro" in err and "boom" in err


def test_a_windows_install_is_judged_by_its_windows_builds_whatever_the_depot_platform(web, src, env, run, settings):
    settings(platform="linux")
    write_info(env["scan"] / "Current", "2", "2", "Current", build="B2")
    products = "https://content-system.gog.com/products/"
    seen = fake_fetch(web, {f"{products}2/": BUILDS, products: UNSUPPORTED_OS})
    code, events, err = run("update")
    assert code == 0 and [(e["event"], e.get("id"), e.get("unanswered")) for e in events] == [("update", "2", None), ("done", None, None)]
    assert "no Windows build published" in err
    assert sorted(url for url, _ in seen) == [f"{products}{i}/os/windows/builds?generation=2" for i in ("1434554947", "2")]

    web.answers.clear()
    fake_fetch(web, {products: BUILDS})
    code, _, err = run("update", MINI_METRO)
    assert code == 0, err
    assert [c["args"][c["args"].index("--platform") + 1] for c in calls(env) if "update" in c["args"]] == ["windows"]

    web.answers.clear()
    fake_fetch(web, {products: UNSUPPORTED_OS})
    code, events, _ = run("update")
    assert code == 0 and events == [{"event": "done"}], "every install answered, none of them has a build to list"

    for failure in (OSError("boom"), not_found({"error": "not_found"}), lambda url: urllib.error.HTTPError(url, 404, "Not Found", None, io.BytesIO(b"<html>"))):
        web.answers.clear()
        fake_fetch(web, {f"{products}2/": BUILDS, products: failure})
        code, events, _ = run("update")
        assert code == 0 and [(e["event"], e.get("id"), e.get("unanswered")) for e in events] == [
            ("update", "2", None),
            ("update", "1434554947", True),
            ("done", None, None),
        ], "only GOG's Unsupported OS is its word"
        web.answers.clear()
        fake_fetch(web, {products: failure})
        code, events, _ = run("update")
        assert code == (src.UNREACHABLE_EXIT if isinstance(failure, OSError) else 1) and events == [], "an HTTP error is GOG answering"


def test_a_linux_install_is_judged_by_gogdls_linux_listing(web, src, env, run, settings, monkeypatch):
    settings(platform="linux")
    shutil.rmtree(env["scan"])
    monkeypatch.setenv("SHIM_LINUX_VERSION", "1.0 (gog-1)")
    code, events, err = run("install", MINI_METRO)
    assert code == 0, err
    root = env["games"] / "Mini Metro"
    unrecorded = env["games"] / "Imported"
    write_info(unrecorded / "game", "2", "2", "Imported")
    (unrecorded / "gameinfo").write_text("Imported\n1.0\n")

    def rows():
        code, events, err = run("update")
        assert code == 0, err
        return {e["id"]: e for e in events if e["event"] == "update"}

    monkeypatch.setenv("SHIM_LINUX_VERSION", "1.1 (gog-2)")
    listed = rows()
    assert (listed[MINI_METRO]["remote_build"], listed[MINI_METRO]["version"], listed[MINI_METRO]["local_version"]) == ("", "1.1 (gog-2)", "1.0 (gog-1)")
    assert "current" not in listed[MINI_METRO] and "unanswered" not in listed[MINI_METRO], "a newer installer is pending"
    assert listed["2"].get("unanswered") is True, "a Linux install Universe never recorded is no answer, never current"
    assert not web.seen, "GOG's content system lists no Linux builds: gogdl's listing is asked"
    assert ["info", MINI_METRO, "--platform", "linux", "--skip-dlcs"] in [c["args"][2:] for c in calls(env)]

    for mode in ("info-fail", "info-unknown"):
        monkeypatch.setenv("SHIM_MODE", mode)
        code, events, _ = run("update")
        assert code == 1 and events == [], f"{mode}: no install answered"
    monkeypatch.delenv("SHIM_MODE")

    code, events, err = run("update", MINI_METRO)
    assert code == 0, err
    assert calls(env)[-1]["args"][2:] == ["update", MINI_METRO, "--platform", "linux", "--with-dlcs", "--path", str(root)]
    assert rows()[MINI_METRO].get("current") is True, "updated, it is at the installer listed"
    code, events, err = run("update", MINI_METRO)
    assert code == 0 and events == [{"event": "done"}] and "already current" in err


def test_updates_with_nothing_installed_ask_nobody(web, src, env, run):
    shutil.rmtree(env["scan"])
    code, events, _ = run("update")
    assert code == 0 and events == [{"event": "done"}] and web.seen == []


def test_update_of_a_current_install_leaves_gogdl_alone(web, src, env, run, monkeypatch):
    write_info(env["scan"] / "Mini Metro", "1434554947", "1434554947", "Mini Metro", build="B2")
    fake_fetch(web, {"https://content-system.gog.com/products/": BUILDS})
    code, events, _ = run("update", "1434554947")
    assert code == 0 and events == [{"event": "done"}]
    assert calls(env) == []


def test_update_brings_the_install_to_the_published_build(web, src, env, run, monkeypatch):
    seed_cache(env)
    seen = fake_fetch(web, {"https://content-system.gog.com/products/": BUILDS})
    code, events, _ = run("update", "1434554947")
    assert code == 0
    assert seen == [("https://content-system.gog.com/products/1434554947/os/windows/builds?generation=2", None)]
    assert events[2]["build"] == "B2" and events[2]["dir"] == str(env["scan"] / "Mini Metro")
    assert calls(env)[0]["args"][2:] == ["update", "1434554947", "--platform", "windows", "--with-dlcs", "--path", str(env["scan"] / "Mini Metro")]


def test_an_update_that_lands_another_build_fails(web, src, env, run, monkeypatch):
    monkeypatch.setenv("SHIM_BUILD", "B1")
    fake_fetch(web, {"https://content-system.gog.com/products/": BUILDS})
    code, events, _ = run("update", "1434554947")
    assert code == 1 and [e["event"] for e in events] == ["progress", "progress"]


def test_update_refuses_a_game_not_installed_or_not_owned(web, src, env, run, monkeypatch):
    fake_fetch(web, {})
    code, events, _ = run("update", "42")
    assert code == 1 and events == []
    seed_cache(env, [{"id": 5, "title": "Other"}])
    code, events, _ = run("update", "1434554947")
    assert code == 1 and events == []
    assert calls(env) == []


def test_scan_finds_the_installs_with_their_dlcs_down_to_a_wine_prefix(env, run):
    folder = env["scan"] / "Dead Cells"
    write_info(folder, "1237807960", "1237807960", "Dead Cells", build="B5", exe="deadcells.exe")
    write_info(folder, "1114691340", "1237807960", "Dead Cells - The Bad Seed", build="B5", exe="")
    write_info(env["scan"] / "prefix" / "drive_c" / "GOG Games" / "Deep", "7", "7", "Deep", build="B7")
    write_info(env["scan"] / "OnlyDlc", "8", "9", "Orphan DLC")
    code, events, _ = run("scan")
    assert code == 0
    assert [e["id"] for e in events[:-1]] == ["1237807960", "1434554947", "7"], "a DLC without its game is no install"
    assert events[0] == {
        "event": "game",
        "id": "1237807960",
        "title": "Dead Cells",
        "owned": None,
        "installed": True,
        "dir": str(folder),
        "exe": "deadcells.exe",
        "build": "B5",
        "dlcs": ["1114691340"],
        "release_year": None,
        "image": None,
        "disk_size": sum(p.stat().st_size for p in folder.iterdir()),
        "store": "gog",
        "umu_id": None,
    }
    assert calls(env) == []


def test_scan_marks_ownership_from_the_listed_library(env, run):
    seed_cache(env)
    write_info(env["scan"] / "Other", "3", "3", "Other")
    code, events, _ = run("scan")
    assert code == 0
    by_id = {e["id"]: e for e in events[:-1]}
    assert by_id["1434554947"]["owned"] is True and by_id["1434554947"]["release_year"] == 2015
    assert by_id["3"]["owned"] is False


def test_an_unknown_verb_is_a_usage_error(src):
    assert src.main([]) == 2
    assert src.main(["bogus"]) == 2


MANIFEST = {"clientId": "5010", "clientSecret": "s3cret", "baseProductId": "1434554947"}


def achievement(key, unlocked=None, visible=True):
    return {
        "achievement_key": key,
        "name": key.title(),
        "description": f"Do {key}",
        "image_url_unlocked": f"https://img/{key}_gac_60.jpg",
        "image_url_locked": f"https://img/{key}-locked.png",
        "visible": visible,
        "date_unlocked": unlocked,
        "rarity": 12.5,
    }


def fake_manifest(web, manifest=MANIFEST):
    web.answers["https://cdn/manifest"] = zlib.compress(json.dumps(manifest).encode())


def test_a_games_client_comes_from_its_windows_builds_when_gog_has_none_for_the_depot_platform(web, src, env, settings):
    settings(platform="linux")
    fake_manifest(web)
    fake_fetch(
        web,
        {
            "https://content-system.gog.com/products/1434554947/os/linux/": UNSUPPORTED_OS,
            "https://content-system.gog.com/products/1434554947/os/windows/": {"items": [{"link": "https://cdn/manifest"}]},
        },
    )
    assert src.game_client(src.load_settings(), "1434554947")["client_id"] == MANIFEST["clientId"]


def test_achievements_page_through_the_games_client(web, src, env, run, monkeypatch):
    fake_manifest(web)
    base = src.ACHIEVEMENTS_URL.format(client="5010", user="4242")
    seen = fake_fetch(
        web,
        {
            f"{base}?page_token=p2": {"total_count": 3, "page_token": "", "items": [achievement("hidden", visible=False)]},
            base: {"total_count": 3, "page_token": "p2", "items": [achievement("first", "2024-05-01T20:11:04+0000"), achievement("second")]},
            "https://content-system.gog.com/": {"items": [{"link": "https://cdn/manifest"}]},
        },
    )
    code, events, _ = run("achievements", "1434554947")
    assert code == 0
    assert [e.get("key") for e in events] == ["first", "second", "hidden", None]
    assert events[0] == {
        "event": "achievement",
        "key": "first",
        "name": "First",
        "description": "Do first",
        "unlocked_at": "2024-05-01T20:11:04+0000",
        "hidden": False,
        "icon": "https://img/first.jpg",
        "icon_locked": "https://img/first-locked.png",
        "rarity": 12.5,
    }
    assert events[1]["unlocked_at"] == "" and events[2]["hidden"] is True
    assert [t for u, t in seen if u.startswith(base)] == ["tok-5010", "tok-5010"], "the game's own client token, not Galaxy's"
    auth = [c["args"] for c in calls(env) if "auth" in c["args"]]
    assert auth[-1][-4:] == ["--client-id", "5010", "--client-secret", "s3cret"]

    seen.clear()
    run("achievements", "1434554947")
    assert not any(u.startswith("https://content-system") for u, _ in seen), "the client id is kept"


@pytest.mark.parametrize(
    ("sessions", "gogdl", "offline"),
    [
        ({}, "offline", True),
        ({"5010": expired_session()}, "offline", True),
        ({}, "noauth", False),
    ],
    ids=["offline", "game-client-offline", "revoked"],
)
def test_achievements_offline_say_so_rather_than_asking_to_sign_in_again(src, env, run, monkeypatch, sessions, gogdl, offline):
    monkeypatch.setenv("SHIM_MODE", gogdl)
    galaxy = expired_session(loginTime=time.time()) if sessions else expired_session()
    write_auth(env, {src.GALAXY_CLIENT_ID: galaxy, **sessions})
    (env["data"] / "clients.json").write_text(json.dumps({MINI_METRO: {"client_id": "5010", "client_secret": "s3cret"}}))
    code, events, err = run("achievements", MINI_METRO)
    assert code == (src.UNREACHABLE_EXIT if offline else 1) and events == []
    assert err.rstrip().endswith(src.UNREACHABLE) == offline and ("Settings › Stores" in err) == (not offline)


def test_achievements_of_a_game_without_a_client(web, src, env, run, monkeypatch):
    fake_manifest(web, {"baseProductId": "1"})
    fake_fetch(web, {"https://content-system.gog.com/": {"items": [{"link": "https://cdn/manifest"}]}})
    code, events, _ = run("achievements", "1")
    assert code == 1 and events == []


def test_has_galaxy_looks_a_few_levels_down(src, tmp_path):
    assert not src.has_galaxy("")
    assert not src.has_galaxy(str(tmp_path))
    deep = tmp_path / "Game_Data" / "Plugins" / "x86_64"
    deep.mkdir(parents=True)
    (deep / "Galaxy64.dll").write_bytes(b"")
    assert src.has_galaxy(str(tmp_path))


@pytest.fixture
def hooks(src, env, monkeypatch, tmp_path):
    game = tmp_path / "game"
    game.mkdir()
    (game / "Galaxy64.dll").write_bytes(b"")
    ran, failing = [], set()
    real_run = src.subprocess.run

    def fake_run(cmd, **kwargs):
        if cmd[0] == "gogdl":
            return real_run(cmd, **kwargs)
        ran.append(cmd)
        if cmd[0] in failing and kwargs.get("check"):
            raise src.subprocess.CalledProcessError(1, cmd)
        return src.subprocess.CompletedProcess(cmd, 1 if cmd[0] in failing else 0, "", "")

    monkeypatch.setattr(src.subprocess, "run", fake_run)
    monkeypatch.setattr(src.shutil, "which", lambda name: "/nix/bin/comet" if name == "comet" else None)
    monkeypatch.setattr(src, "port_open", lambda port: True)
    monkeypatch.setenv("GAME_DIR", str(game))
    monkeypatch.setenv("GAME_ID", "mini-metro")
    monkeypatch.setenv("SOURCE_GAME_ID", "1434554947")
    monkeypatch.setenv("SESSION_ID", "20260924-200000")
    monkeypatch.setenv("SESSION_STARTED_AT", "2026-09-24T20:00:00.123456789+02:00")
    monkeypatch.setenv("XDG_DATA_HOME", str(tmp_path / "xdg"))
    monkeypatch.setenv("UNIVERSE_BIN", "/nix/bin/universe")
    auth = tmp_path / "auth" / "auth.json"
    auth.parent.mkdir(parents=True, exist_ok=True)
    auth.write_text(json.dumps({src.GALAXY_CLIENT_ID: {"access_token": "tok", "refresh_token": "r", "user_id": "4242"}}))
    return {"ran": ran, "failing": failing, "game": game, "auth": auth, **env}


def test_pre_launch_starts_one_comet_on_gogdls_tokens(src, hooks, capsys):
    src.remember_user(username="Yasso")
    assert src.main(["pre-launch"]) == 0
    stop, start = hooks["ran"]
    assert stop == ["systemctl", "--user", "--quiet", "stop", src.COMET_UNIT]
    assert start[0] == "systemd-run" and f"--unit={src.COMET_UNIT}" in start
    assert start[-5:] == ["/nix/bin/comet", "--from-heroic", "--username", "Yasso", "-q"]
    assert not any("tok" in a for a in start), "no token on a command line"
    config = Path(next(a for a in start if a.startswith("--setenv=XDG_CONFIG_PATH=")).split("=", 2)[2])
    assert os.readlink(config / "heroic" / "gog_store" / "auth.json") == str(hooks["tmp"] / "auth" / "auth.json")
    assert f"--setenv=XDG_DATA_HOME={hooks['tmp'] / 'xdg'}" in start
    session = json.loads((hooks["data"] / "comet-session.json").read_text())
    assert session == {"session": "20260924-200000", "user_id": "4242", "data_home": str(hooks["tmp"] / "xdg")}


@pytest.mark.parametrize("case", ["off", "no-comet", "no-galaxy", "logged-out"])
def test_pre_launch_leaves_comet_alone(src, hooks, settings, monkeypatch, capsys, case):
    if case == "off":
        settings(achievements=False)
    elif case == "no-comet":
        monkeypatch.setattr(src.shutil, "which", lambda name: None)
    elif case == "no-galaxy":
        (hooks["game"] / "Galaxy64.dll").unlink()
    else:
        hooks["auth"].write_text("{}")
    assert src.main(["pre-launch"]) == 0
    assert hooks["ran"] == []
    assert not (hooks["data"] / "comet-session.json").exists()


@pytest.mark.parametrize(("gogdl", "offline"), [("offline", True), ("noauth", False)], ids=["offline", "revoked"])
def test_pre_launch_starts_comet_on_the_tokens_it_has(src, hooks, monkeypatch, capsys, gogdl, offline):
    monkeypatch.setenv("SHIM_MODE", gogdl)
    hooks["auth"].write_text(json.dumps({src.GALAXY_CLIENT_ID: expired_session()}))
    assert src.main(["pre-launch"]) == 0
    assert any(cmd[0] == "systemd-run" and "/nix/bin/comet" in cmd for cmd in hooks["ran"])
    assert (hooks["data"] / "comet-session.json").exists()
    assert ("Settings › Stores" in capsys.readouterr().err) == (not offline)


def test_pre_launch_goes_on_when_comet_fails(src, hooks):
    hooks["failing"].add("systemd-run")
    assert src.main(["pre-launch"]) == 0
    assert any(cmd[0] == "systemd-run" and "/nix/bin/comet" in cmd for cmd in hooks["ran"]), "comet was asked for"
    assert not (hooks["data"] / "comet-session.json").exists()


@pytest.fixture
def prefix(src, hooks, web, monkeypatch, tmp_path):
    pfx = tmp_path / "pfx"
    (pfx / "drive_c" / "windows").mkdir(parents=True)
    web.answers[src.GALAXY_SERVICE_URL] = b"MZ stub"
    monkeypatch.setattr(src, "GALAXY_SERVICE_SHA256", hashlib.sha256(b"MZ stub").hexdigest())
    game = {
        "effective": {"runner_kind": "proton", "runner_path": "/nix/bin/umu-run", "proton_path": "/nix/proton-ge", "prefix": str(pfx), "umu_id": "umu-578330"},
        "launch": {"umu_id": "", "arch": ""},
    }
    monkeypatch.setenv("UNIVERSE_GAME_JSON", json.dumps(game))
    return pfx


def test_pre_launch_registers_galaxys_service_in_the_prefix(src, hooks, prefix, web, capsys):
    assert src.main(["pre-launch"]) == 0
    sc, reg, _stop, start = hooks["ran"]
    assert sc[:4] == ["systemd-run", "--user", "--wait", "--pipe"], "through the user manager: gamescope's capabilities stop at the hook"
    assert sc[sc.index("/nix/bin/umu-run") :] == ["/nix/bin/umu-run", "sc", "create", "GalaxyCommunication", f"binpath={src.GALAXY_SERVICE_EXE}"]
    assert reg[reg.index("/nix/bin/umu-run") :][:4] == ["/nix/bin/umu-run", "reg", "add", src.GALAXY_PATHS_KEY]
    env = dict(a.removeprefix("--setenv=").split("=", 1) for a in sc if a.startswith("--setenv="))
    assert (env["WINEPREFIX"], env["PROTONPATH"], env["GAMEID"], env["PROTON_VERB"]) == (str(prefix), "/nix/proton-ge", "umu-578330", "run"), (
        "the GAMEID the game launches with"
    )
    assert env["PATH"] == os.environ["PATH"]
    service = prefix / "drive_c/ProgramData/GOG.com/Galaxy/redists/GalaxyCommunication.exe"
    assert service.read_bytes() == b"MZ stub"
    assert start[0] == "systemd-run"
    service.unlink()
    assert src.main(["pre-launch"]) == 0
    assert service.read_bytes() == b"MZ stub"
    assert [url for url, _ in web.seen if url == src.GALAXY_SERVICE_URL] == [src.GALAXY_SERVICE_URL], "fetched from comet's release once, then kept"


def test_pre_launch_leaves_a_registered_prefix_alone(src, hooks, prefix, capsys):
    (prefix / "system.reg").write_text(
        "[System\\\\ControlSet001\\\\Services\\\\GalaxyCommunication] 1790289668\n[Software\\\\Wow6432Node\\\\GOG.com\\\\GalaxyClient\\\\paths] 1790289688\n"
    )
    assert src.main(["pre-launch"]) == 0
    assert [cmd[0] for cmd in hooks["ran"]] == ["systemctl", "systemd-run"]


@pytest.mark.parametrize("case", ["unmade-prefix", "linux", "offline", "tampered"])
def test_pre_launch_skips_the_service_yet_starts_comet(src, hooks, prefix, web, monkeypatch, capsys, case):
    if case == "unmade-prefix":
        (prefix / "drive_c" / "windows").rmdir()
    elif case == "linux":
        monkeypatch.setenv("UNIVERSE_GAME_JSON", json.dumps({"effective": {"runner_kind": "linux", "prefix": ""}}))
    else:
        web.answers[src.GALAXY_SERVICE_URL] = OSError("offline") if case == "offline" else b"MZ other"
    assert src.main(["pre-launch"]) == 0
    assert [cmd[0] for cmd in hooks["ran"]] == ["systemctl", "systemd-run"]
    assert not (hooks["data"] / "GalaxyCommunication.exe").exists(), "no stub is kept without a fetch that matches its hash"


def test_pre_launch_starts_comet_when_wine_hangs(src, hooks, prefix, monkeypatch, capsys):
    fake_run = src.subprocess.run

    def hang(cmd, **kwargs):
        if "/nix/bin/umu-run" in cmd:
            raise src.subprocess.TimeoutExpired(cmd, src.WINE_STEP_S)
        return fake_run(cmd, **kwargs)

    monkeypatch.setattr(src.subprocess, "run", hang)
    assert src.main(["pre-launch"]) == 0
    assert [cmd[0] for cmd in hooks["ran"]] == ["systemctl", "systemd-run"], "no reg add after a failed sc"


def test_pre_launch_logs_why_the_runner_refused(src, hooks, prefix, monkeypatch, capsys):
    fake_run = src.subprocess.run

    def refuse(cmd, **kwargs):
        if "/nix/bin/umu-run" in cmd:
            raise src.subprocess.CalledProcessError(1, cmd, b"", b"steamrt4 updates disabled\nFileNotFoundError: no such runtime\n")
        return fake_run(cmd, **kwargs)

    monkeypatch.setattr(src.subprocess, "run", refuse)
    assert src.main(["pre-launch"]) == 0
    assert "status 1.: steamrt4 updates disabled | FileNotFoundError: no such runtime" in capsys.readouterr().err


COMET_ROW = "INSERT INTO achievement (key, name, description, visible_while_locked, unlock_time, image_url_locked, image_url_unlocked, changed, rarity) VALUES (?, ?, '', 1, ?, '', '', 0, 1.5)"


def comet_db(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    with contextlib.closing(sqlite3.connect(path)) as con:
        if not rows or rows[0][0] != "later":
            con.execute(
                "CREATE TABLE achievement (id INTEGER PRIMARY KEY, key TEXT, name TEXT, description TEXT, visible_while_locked INTEGER, "
                "unlock_time TEXT, image_url_locked TEXT, image_url_unlocked TEXT, changed INTEGER, rarity REAL)"
            )
        con.executemany(COMET_ROW, [(key, key.title(), at) for key, at in rows])
        con.commit()


def test_post_launch_files_the_unlocks_of_this_session(src, hooks, monkeypatch, capsys):
    src.save_json(src.clients_path(), {"1434554947": {"client_id": "5010", "client_secret": "s"}})
    src.save_json(src.session_path(), {"session": "20260924-200000", "user_id": "4242", "data_home": str(hooks["tmp"] / "xdg")})
    db = hooks["tmp"] / "xdg" / "comet" / "gameplay" / "5010" / "4242" / "gameplay.db"
    comet_db(db, [("old", "2025-01-01T10:00:00+0000"), ("new", "2026-09-24T18:30:00+0000"), ("locked", None)])
    ticks = []

    def sleep(s):
        ticks.append(s)
        if len(ticks) > 1:
            raise SystemExit(0)
        comet_db(db, [("later", "2026-09-24T18:45:00"), ("epoch", "1970-01-01T00:00:00+00:00")])

    handlers = {}
    monkeypatch.setattr(src.time, "sleep", sleep)
    monkeypatch.setattr(src.signal, "signal", handlers.__setitem__)
    with pytest.raises(SystemExit):
        src.main(["post-launch"])
    with pytest.raises(SystemExit) as stopped:
        handlers[src.signal.SIGTERM](15, None)
    assert stopped.value.code == 0, "the session's end stopping the watcher is no failure"
    assert all(c[:3] == ["/nix/bin/universe", "achievement-unlocked", "mini-metro"] for c in hooks["ran"])
    reported = [json.loads(c[3]) for c in hooks["ran"]]
    assert [r["key"] for r in reported] == ["new", "later", "epoch"], "an unlock from before the session is no news; a naive time is UTC"
    assert reported[1]["unlocked_at"] == "2026-09-24T18:45:00"
    assert reported[2]["unlocked_at"] >= "2026-09-24", "a game's zero time is stamped now: the key only appeared this session"
    assert reported[0] == {
        "key": "new",
        "name": "New",
        "description": "",
        "unlocked_at": "2026-09-24T18:30:00+0000",
        "hidden": False,
        "icon": "",
        "icon_locked": "",
        "rarity": 1.5,
    }


def test_post_launch_without_this_sessions_comet_does_nothing(src, hooks, capsys):
    src.save_json(src.session_path(), {"session": "an-older-one", "user_id": "4242", "data_home": "/x"})
    assert src.main(["post-launch"]) == 0
    assert hooks["ran"] == []


def test_a_pre_launch_killed_while_comet_comes_up_leaves_its_session_end_the_comet(src, hooks, monkeypatch):
    class Killed(BaseException):
        pass

    def killed(port):
        raise Killed

    monkeypatch.setattr(src, "port_open", killed)
    with pytest.raises(Killed):
        src.main(["pre-launch"])
    hooks["ran"].clear()
    assert src.main(["session-end"]) == 0
    assert hooks["ran"] == [["systemctl", "--user", "--quiet", "--no-block", "stop", src.COMET_UNIT]]


def test_session_end_stops_its_own_comet_only(src, hooks, monkeypatch, capsys):
    src.save_json(src.session_path(), {"session": "20260924-200000", "user_id": "4242", "data_home": "/x"})
    assert src.main(["session-end"]) == 0
    assert hooks["ran"] == [["systemctl", "--user", "--quiet", "--no-block", "stop", src.COMET_UNIT]]
    hooks["ran"].clear()
    monkeypatch.setenv("SESSION_ID", "another")
    assert src.main(["session-end"]) == 0
    assert hooks["ran"] == []


def test_post_process_refreshes_the_cache(src, hooks, capsys):
    assert src.main(["post-process"]) == 0
    assert hooks["ran"] == [["/nix/bin/universe", "achievements", "mini-metro", "--refresh", "--json"]]


def test_umu_id_is_asked_once_and_a_failed_lookup_again(web, src, env, monkeypatch):
    seen = fake_fetch(web, {"https://umu.openwinecomponents.org/umu_api.php?store=gog&codename=20920": [{"title": "W2", "umu_id": "umu-20920"}]})
    assert src.umu_id("20920") == "umu-20920"
    assert src.umu_id("20920") == "umu-20920" and len(seen) == 1, "kept"
    assert src.umu_id("404") is None and src.umu_id("404") is None and len(seen) == 3, "no answer is not kept: asked again"
    web.answers.clear()
    web.seen.clear()
    fake_fetch(web, {"https://umu.openwinecomponents.org": []})
    assert src.umu_id("1") is None and src.umu_id("1") is None and len(web.seen) == 1, "an empty answer is kept"
    week = src.UMU_MISS_TTL_S
    ids = json.loads((env["data"] / "umu.json").read_text())
    ids.update({"1": {"missed_at": time.time() - week - 60}, "2": "", "3": {"missed_at": time.time() - week + 60}})
    (env["data"] / "umu.json").write_text(json.dumps(ids))
    web.answers.clear()
    web.seen.clear()
    fake_fetch(web, {"https://umu.openwinecomponents.org/umu_api.php?store=gog&codename=1": [{"umu_id": "umu-578330"}], "https://umu": []})
    assert (src.umu_id("1"), src.umu_id("2"), src.umu_id("3")) == ("umu-578330", None, None)
    assert [url for url, _ in web.seen] == [src.UMU_URL.format(id="1"), src.UMU_URL.format(id="2")], (
        "an expired miss and an old empty one are asked again, a fresh one is not"
    )


def test_a_stopped_download_discarded_goes_to_the_trash_and_leaves_no_paused_row(core, tmp_path, monkeypatch):
    monkeypatch.setenv("SHIM_MODE", "partial")
    monkeypatch.setenv("SHIM_LOG", str(tmp_path / "gogdl.log"))
    (core.data / "gog").mkdir(parents=True)
    (core.data / "gog" / "library.json").write_text(json.dumps([{"id": "1434554947", "title": "Mini Metro", "owned": True, "installed": False}]))
    universe = core("gog", {"games_dir": str(tmp_path / "games")})
    folder = tmp_path / "games" / "Mini Metro"
    assert core.stopped(universe, "gog", "1434554947")["partial_dir"] == str(folder)
    assert universe.trash("gog", "1434554947") == str(folder)
    assert not folder.exists() and (core.trash / "Mini Metro" / "part.bin").is_file(), "to the trash"
    row = next(r for r in universe.library("gog", False) if r["id"] == "1434554947")
    assert (row["installed"], row["partial_dir"]) == (False, None), "no phantom Paused row"
    assert "1434554947" not in json.loads((core.data / "gog" / "partials.json").read_text()), "the store's record is cleared"


def test_a_linux_install_reads_unknown_without_an_answer_and_update_behind_a_newer_installer(core, tmp_path, monkeypatch):
    monkeypatch.setenv("SHIM_LOG", str(tmp_path / "gogdl.log"))
    monkeypatch.setenv("SHIM_LINUX_VERSION", "1.0 (gog-1)")
    universe = core("gog", {"games_dir": str(tmp_path / "games"), "platform": "linux"})
    game = universe.install("gog", MINI_METRO)

    def status():
        return universe.get(game)["version"]["status"]

    monkeypatch.setenv("SHIM_MODE", "info-fail")
    universe.check_versions(game)
    assert status() == "unknown", "gogdl gave no listing: no answer, not current"
    monkeypatch.delenv("SHIM_MODE")
    monkeypatch.setenv("SHIM_LINUX_VERSION", "1.1 (gog-2)")
    universe.check_versions("")
    assert status() == "update", "a newer installer listed"
    universe.update("gog", MINI_METRO)
    assert status() == "current", "its goggame build may not move with the installer: the store's word decides"


@pytest.mark.parametrize("platform", ["windows", "linux"])
def test_update_everything_and_install_offline_say_gog_is_out_of_reach(core, src, tmp_path, monkeypatch, platform):
    monkeypatch.setenv("SHIM_LOG", str(tmp_path / "gogdl.log"))
    monkeypatch.setenv("SHIM_MODE", "offline")
    auth = tmp_path / "auth.json"
    auth.write_text(json.dumps({src.GALAXY_CLIENT_ID: expired_session(loginTime=time.time())}))
    root = tmp_path / "games" / "Mini Metro"
    write_info(root / "game" if platform == "linux" else root, MINI_METRO, MINI_METRO, "Mini Metro")
    if platform == "linux":
        (root / "gameinfo").write_text("Mini Metro\n1.0\n")
    universe = core("gog", {"games_dir": str(tmp_path / "games"), "platform": platform, "auth_path": str(auth)})
    for attempt in (lambda: universe.update("gog", ""), lambda: universe.install("gog", "2")):
        with pytest.raises(sys.modules["universe_core"].UniverseError) as failed:
            attempt()
        assert failed.value.args == ("Unavailable", src.UNREACHABLE), "a live token, so gogdl itself meets the network first"


def test_an_install_the_disk_cannot_hold_says_the_disk_is_full(core, src, tmp_path, monkeypatch):
    monkeypatch.setenv("SHIM_MODE", "full")
    monkeypatch.setenv("SHIM_LOG", str(tmp_path / "gogdl.log"))
    universe = core("gog", {"games_dir": str(tmp_path / "games")})
    with pytest.raises(sys.modules["universe_core"].UniverseError) as failed:
        universe.install("gog", "1434554947")
    assert failed.value.args[1] == src.FULL_DISK, "gogdl's own line, not its exit code"
