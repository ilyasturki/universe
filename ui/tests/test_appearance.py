from pathlib import Path

import pytest
from uitest import until

from universe_ui.api import Memory
from universe_ui.appearance import SystemScheme
from universe_ui.themes import ThemeSelector

PORTAL = str(Path(__file__).with_name("settings_portal.py"))
NO_PREFERENCE, DARK, LIGHT = 0, 1, 2


@pytest.fixture(params=[False, True], ids=["ReadOne", "legacy Read"])
def portal(request, app, monkeypatch):
    """The settings portal on a private session bus, `portal(scheme)` the scheme the desktop sets now; the bus's address is the environment's."""
    import dbus
    import dbusmock
    from dbusmock import BusType, PrivateDBus, SpawnedMock

    monkeypatch.delenv("DBUS_SESSION_BUS_ADDRESS", raising=False)
    with PrivateDBus(BusType.SESSION) as bus:
        monkeypatch.setenv("DBUS_SESSION_BUS_ADDRESS", bus.address)
        parameters = {"scheme": NO_PREFERENCE, "legacy": request.param}
        with SpawnedMock.spawn_with_template(PORTAL, parameters, BusType.SESSION) as mock:
            yield lambda scheme: dbus.Interface(mock.obj, dbusmock.MOCK_IFACE).SetScheme(dbus.UInt32(scheme))


def test_the_system_scheme_follows_the_desktop_portal_live(portal):
    portal(DARK)
    system = SystemScheme()
    flips = []
    system.changed.connect(lambda: flips.append(system.dark))
    until(lambda: system.dark, "the scheme the portal held when it started")
    portal(LIGHT)
    until(lambda: not system.dark, "a change to light")
    portal(DARK)
    until(lambda: system.dark, "a change back to dark")
    portal(NO_PREFERENCE)
    until(lambda: not system.dark, "no preference is light")
    assert flips == [True, False, True, False]
    system.close()


def test_system_is_light_when_nothing_answers(app, monkeypatch):
    monkeypatch.setenv("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent/bus")
    system = SystemScheme()
    assert system.dark is False
    system.close()


def test_the_system_mode_of_the_switch_2_look_follows_the_portal(portal, tmp_path):
    selector = ThemeSelector(Memory(str(tmp_path / "memory.json")), "switch2")
    flips = []
    selector.schemeChanged.connect(lambda: flips.append(selector.dark))
    assert selector.colorMode == "system" and selector.dark is False
    portal(DARK)
    until(lambda: selector.dark, "System draws dark once the desktop does")
    assert selector.ground == "#1c1c1c"
    selector.colorMode = "light"
    assert selector.dark is False
    portal(LIGHT)
    portal(DARK)
    assert selector.dark is False, "a chosen mode ignores the desktop"
    assert flips[-1] is False
