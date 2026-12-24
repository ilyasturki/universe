import contextlib
import os
import sys
import traceback
from pathlib import Path

import pytest


@pytest.fixture(autouse=True)
def raising_slots_fail(request):
    """PySide6 prints an exception raised inside a slot and carries on; the test that let it happen fails instead."""
    caught = []
    previous = sys.excepthook
    sys.excepthook = lambda *exc: caught.append("".join(traceback.format_exception(*exc)))
    yield
    sys.excepthook = previous
    if caught and request.node.rep_call_passed:
        pytest.fail("an exception escaped a Qt slot:\n" + "\n".join(caught), pytrace=False)


@pytest.hookimpl(hookwrapper=True)
def pytest_runtest_makereport(item, call):
    outcome = yield
    if call.when == "call":
        item.rep_call_passed = outcome.get_result().passed


@pytest.fixture(autouse=True)
def fast_clock(monkeypatch):
    """FakeCore's delays and Home's poll of it in milliseconds, and a session that runs until the test stops it or calls `fake.core.end_session()`."""
    from universe_ui import ask, fake_ask, fake_core, home

    for name, seconds in {"STEP_S": 0.01, "WINDOW_S": 0.02, "UNLOCK_S": 0.05, "SESSION_S": None}.items():
        monkeypatch.setattr(fake_core, name, seconds)
    monkeypatch.setattr(fake_ask, "PACE", 0.01)
    monkeypatch.setattr(ask, "TURNING_MS", 60)
    monkeypatch.setattr(ask, "TAP_MS", 90)
    monkeypatch.setattr(ask, "CATCH_UP_S", 0.05)
    monkeypatch.setattr(home, "POLL_MS", 30)


@pytest.fixture(autouse=True)
def no_desktop_portal(monkeypatch):
    """The Switch 2 look's System mode asks the settings portal of the session bus: a test never reaches the desktop it runs on, whose scheme it would take."""
    monkeypatch.setenv("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent/session-bus")


# A key posted and never delivered would make the next test's own press of that key count as the pad's.
@pytest.fixture(autouse=True)
def posted_keys_cleared():
    from universe_ui import gamepad

    gamepad.POSTED.clear()
    yield
    gamepad.POSTED.clear()


NETWORK = []


@pytest.fixture(scope="session")
def app(xdg):
    from PySide6.QtGui import QGuiApplication
    from PySide6.QtNetwork import QHostAddress, QNetworkProxy, QTcpServer

    application = QGuiApplication.instance() or QGuiApplication([])
    from universe_ui import models  # noqa: F401  (registers the Universe QML module)

    # Every Qt request goes through this proxy, which answers none: the test that sent one fails with its request line.
    trap = QTcpServer(application)
    if not trap.listen(QHostAddress.SpecialAddress.LocalHost, 0):
        raise RuntimeError(f"the network trap: {trap.errorString()}")

    def caught():
        while trap.hasPendingConnections():
            sock = trap.nextPendingConnection()
            request = ["a request"]
            NETWORK.append(request)

            def read(sock=sock, request=request):
                request[0] = bytes(sock.readLine()).decode(errors="replace").strip()
                sock.abort()
                sock.deleteLater()

            sock.readyRead.connect(read)

    trap.newConnection.connect(caught)
    QNetworkProxy.setApplicationProxy(QNetworkProxy(QNetworkProxy.ProxyType.HttpProxy, "127.0.0.1", trap.serverPort()))
    return application


@pytest.fixture(autouse=True)
def no_network():
    NETWORK.clear()
    yield
    from PySide6.QtCore import QCoreApplication

    if QCoreApplication.instance() is not None:
        QCoreApplication.processEvents()
    if NETWORK:
        pytest.fail(f"the test reached for the network: {[r[0] for r in NETWORK]}", pytrace=False)


# A FakeCore paints the fixture's art into the cache when it finds none: once a run, each xdist worker taking a copy, rather than in a first test's 2 s.
@pytest.fixture(scope="session")
def fixture_art(app, xdg, tmp_path_factory):
    import fcntl
    import json
    import shutil

    from universe_ui.fake_core import FIXTURE
    from universe_ui.fixtures.art import paint_library, paint_store

    base = tmp_path_factory.getbasetemp()
    painted = (base.parent if os.environ.get("PYTEST_XDIST_WORKER") else base) / "fake-art"
    with open(f"{painted}.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with open(FIXTURE) as f:
            data = json.load(f)
        paint_library(data["games"], str(painted))
        paint_store(data, str(painted))
    shutil.copytree(painted, os.path.join(os.environ["XDG_CACHE_HOME"], "universe", "fake-art"), dirs_exist_ok=True)


# A process's first window on a look, and its first Settings page, cost about a second its next ones do not: paid here, rather than in the first test's 2 s.
@pytest.fixture(scope="session")
def rendered_looks(app, fixture_art, tmp_path_factory):
    from looks import LOOKS, Look

    from universe_ui.api import Api
    from universe_ui.fake_core import FIXTURE, FakeCore
    from universe_ui.screens.network import FAKE as FAKE_NET
    from universe_ui.screens.power import FAKE
    from universe_ui.universe_client import CoreClient

    root = tmp_path_factory.mktemp("warm")
    client = CoreClient(FakeCore(FIXTURE, root / "core"))
    api = Api(client, memory_path=str(root / "memory.json"), power_root=FAKE, net_root=FAKE_NET)
    for name in LOOKS:
        shown = Look(api, name)
        # A load slower than the wait under heavy load is left to the first test, rather than failing every test of the worker.
        with contextlib.suppress(AssertionError):
            shown.settings("about")
        shown.close()
    api.shutdown()
    client.shutdown()


@pytest.fixture
def fake(app, xdg, fixture_art, tmp_path):
    from universe_ui.fake_core import FIXTURE, FakeCore
    from universe_ui.universe_client import CoreClient

    client = CoreClient(FakeCore(FIXTURE, tmp_path / "core"))
    yield client
    client.shutdown()


@pytest.fixture
def held(tmp_path):
    """`pipe(path)` is a pipe, one per path, a separate process fills with `path`'s first bytes, and with the rest only once the test calls `release()`: a player's open of it lasts until then."""
    import subprocess
    import threading
    from types import SimpleNamespace

    gate, feeders, pipes, lock = tmp_path / "gate", [], {}, threading.Lock()
    feed = 'exec > "$3"; head -c 4096 "$1"; i=0; while [ ! -e "$2" ] && [ $i -lt 1000 ]; do sleep 0.01; i=$((i + 1)); done; tail -c +4097 "$1"'

    def pipe(path):
        with lock:
            if path not in pipes:
                out = tmp_path / f"held-{len(pipes)}{Path(path).suffix}"
                os.mkfifo(out)
                feeders.append(subprocess.Popen(["sh", "-c", feed, "sh", str(path), gate, out], start_new_session=True))
                pipes[path] = str(out)
            return pipes[path]

    yield SimpleNamespace(pipe=pipe, pipes=pipes, release=gate.touch)
    gate.touch()
    for feeder in feeders:
        try:
            feeder.wait(2)
        except subprocess.TimeoutExpired:
            feeder.kill()


@pytest.fixture(params=[False, True], ids=["desktop", "session"])
def universe_session(request, monkeypatch):
    """Outside, then inside the Universe session a display manager started; asked for before `api`, which reads it once."""
    monkeypatch.setenv("UNIVERSE_FAKE_SESSION", "1" if request.param else "0")
    return request.param


# CI's shards (flake.nix's uiShards): `i/n` keeps every nth test from the ith. After `-m`, so the n shards add up to the suite.
@pytest.hookimpl(trylast=True)
def pytest_collection_modifyitems(config, items):
    if not (shard := os.environ.get("UNIVERSE_TEST_SHARD")):
        return
    i, n = map(int, shard.split("/"))
    config.hook.pytest_deselected(items=[item for at, item in enumerate(items) if at % n != i - 1])
    items[:] = items[i - 1 :: n]


def pytest_generate_tests(metafunc):
    if "look" in metafunc.fixturenames and not any("look" in m.args[0] for m in metafunc.definition.iter_markers("parametrize")):
        from looks import LOOKS

        metafunc.parametrize("look", LOOKS, indirect=True)


@pytest.fixture
def look(request, api):
    """A window on each look in turn, or on the looks a test's own `parametrize("look", …, indirect=True)` names."""
    from looks import Look

    shown = Look(api, request.param)
    yield shown
    shown.close()


@pytest.fixture
def api(fake, rendered_looks, tmp_path):
    from universe_ui.api import Api
    from universe_ui.screens.network import FAKE as FAKE_NET
    from universe_ui.screens.power import FAKE

    api = Api(fake, memory_path=str(tmp_path / "memory.json"), power_root=FAKE, net_root=FAKE_NET)
    yield api
    api.shutdown()


@pytest.fixture
def user_systemd(tmp_path, monkeypatch):
    """The user's systemd on a private session bus (user_systemd.py): the path of its JSON lines, one per unit started and one
    per game's ExecStopPost. A game started there outlives the bus: the test stops it."""
    from dbusmock import BusType, PrivateDBus, SpawnedMock

    log = tmp_path / "units.jsonl"
    monkeypatch.delenv("DBUS_SESSION_BUS_ADDRESS", raising=False)
    with PrivateDBus(BusType.SESSION) as bus:
        monkeypatch.setenv("DBUS_SESSION_BUS_ADDRESS", bus.address)
        template = str(Path(__file__).with_name("user_systemd.py"))
        with open(tmp_path / "systemd.log", "w") as out, SpawnedMock.spawn_with_template(template, {"log": str(log)}, BusType.SESSION, out, out):
            yield log
