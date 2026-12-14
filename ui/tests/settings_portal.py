"""The desktop's settings portal as an appearance reader sees it, a python-dbusmock template: `org.freedesktop.appearance`'s
`color-scheme` (0 no preference, 1 dark, 2 light) answered by ReadOne, or by Read alone for the `legacy` parameter, and
announced by SettingChanged whenever the mock's SetScheme sets it."""

import dbus
import dbusmock

BUS_NAME = "org.freedesktop.portal.Desktop"
MAIN_OBJ = "/org/freedesktop/portal/desktop"
MAIN_IFACE = "org.freedesktop.portal.Settings"
SYSTEM_BUS = False
NAMESPACE = "org.freedesktop.appearance"
KEY = "color-scheme"
UNKNOWN = "org.freedesktop.portal.Error.NotFound"


def load(mock, parameters):
    mock.scheme = int(parameters.get("scheme", 0))
    mock.legacy = bool(parameters.get("legacy", False))


def _check(mock, namespace, key):
    if str(namespace) != NAMESPACE or str(key) != KEY:
        raise dbus.exceptions.DBusException("no such setting", name=UNKNOWN)


@dbus.service.method(MAIN_IFACE, in_signature="ss", out_signature="v")
def ReadOne(self, namespace, key):
    if self.legacy:
        raise dbus.exceptions.DBusException("no such method", name="org.freedesktop.DBus.Error.UnknownMethod")
    _check(self, namespace, key)
    return dbus.UInt32(self.scheme)


@dbus.service.method(MAIN_IFACE, in_signature="ss", out_signature="v")
def Read(self, namespace, key):
    _check(self, namespace, key)
    return dbus.UInt32(self.scheme, variant_level=2)


@dbus.service.method(dbusmock.MOCK_IFACE, in_signature="u", out_signature="")
def SetScheme(self, scheme):
    self.scheme = int(scheme)
    self.EmitSignal(MAIN_IFACE, "SettingChanged", "ssv", [NAMESPACE, KEY, dbus.UInt32(scheme)])
