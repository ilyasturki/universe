import logging
import os

from PySide6.QtCore import SLOT, QObject, Qt, Signal, Slot
from PySide6.QtDBus import QDBusConnection, QDBusMessage, QDBusPendingCallWatcher, QDBusVariant
from PySide6.QtGui import QGuiApplication

log = logging.getLogger("universe.appearance")

PORTAL = "org.freedesktop.portal.Desktop"
PORTAL_PATH = "/org/freedesktop/portal/desktop"
SETTINGS = "org.freedesktop.portal.Settings"
NAMESPACE = "org.freedesktop.appearance"
KEY = "color-scheme"
# The portal's values for color-scheme: 0 no preference, 1 prefer dark, 2 prefer light
PREFER_DARK = 1


def _unwrap(value):
    # Read answers a variant inside a variant, ReadOne and SettingChanged one
    while isinstance(value, QDBusVariant):
        value = value.variant()
    return value


class SystemScheme(QObject):
    """Whether the computer's colour scheme is dark, live: Qt's own hint, else the desktop portal's `color-scheme`, else light."""

    changed = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._portal_dark = False
        self._hints = QGuiApplication.styleHints()
        self._hints.colorSchemeChanged.connect(self._qt_changed)
        address = os.environ.get("DBUS_SESSION_BUS_ADDRESS")
        self._name = f"universe-appearance-{id(self)}"
        self._bus = QDBusConnection.connectToBus(address, self._name) if address else QDBusConnection.sessionBus()
        self._watchers = []
        if self._bus.isConnected():
            self._bus.connect(PORTAL, PORTAL_PATH, SETTINGS, "SettingChanged", self, SLOT("_setting(QString,QString,QDBusVariant)"))  # pyright: ignore[reportArgumentType]
            self._ask("ReadOne")
        self._dark = self._resolve()

    def _ask(self, method):
        message = QDBusMessage.createMethodCall(PORTAL, PORTAL_PATH, SETTINGS, method)
        message.setArguments([NAMESPACE, KEY])
        watcher = QDBusPendingCallWatcher(self._bus.asyncCall(message, 2000), self)
        self._watchers.append(watcher)
        watcher.finished.connect(lambda done, method=method: self._answered(done, method))

    def _answered(self, watcher, method):
        self._watchers.remove(watcher)
        reply = watcher.reply()
        watcher.deleteLater()
        if reply.type() == QDBusMessage.MessageType.ErrorMessage:
            # A portal older than ReadOne has the original Read
            if method == "ReadOne":
                self._ask("Read")
            else:
                log.debug("no colour scheme from the portal: %s", reply.errorMessage())
            return
        args = reply.arguments()
        if args:
            self._portal_changed(_unwrap(args[0]))

    @Slot(str, str, QDBusVariant)
    def _setting(self, namespace, key, value):
        if namespace == NAMESPACE and key == KEY:
            self._portal_changed(_unwrap(value))

    def _portal_changed(self, value):
        self._portal_dark = value == PREFER_DARK
        self._update()

    @Slot(Qt.ColorScheme)
    def _qt_changed(self, _scheme):
        self._update()

    def _resolve(self):
        scheme = self._hints.colorScheme()
        if scheme == Qt.ColorScheme.Unknown:
            return self._portal_dark
        return scheme == Qt.ColorScheme.Dark

    def _update(self):
        dark = self._resolve()
        if dark != self._dark:
            self._dark = dark
            self.changed.emit()

    @property
    def dark(self):
        return self._dark

    def close(self):
        if self._name and self._bus.name() == self._name:
            QDBusConnection.disconnectFromBus(self._name)
        self._name = ""
