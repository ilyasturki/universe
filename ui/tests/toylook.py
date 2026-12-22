import tempfile
from pathlib import Path

from universe_ui import themes

PICTURE = 'import QtQuick\nRectangle { radius: width * 0.04; color: "%s" }\n'
SHELL = """import QtQuick
FocusScope {
    id: root
    property bool onHome: true
    property var topPage: home
    property alias confirm: question
    focus: true
    Rectangle { anchors.fill: parent; color: "#203040" }
    FocusScope { id: home; objectName: "homePage"; anchors.fill: parent; focus: true }
    Item { id: question; objectName: "dialog"; property bool open: false }
}
"""
PLACEHOLDERS = [("steam", "Steam Big Picture", "#1a9fff"), ("wiiu", "Wii U", "#009ac7"), ("xbox360", "Xbox 360", "#5dc21e")]


def row(ident, name, accent, folder):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "theme.qml").write_text(SHELL)
    (folder / "LookPicture.qml").write_text(PICTURE % accent)
    base = {k: themes.THEMES[0][k] for k in ("overlay", "osd", "frame", "unlocked")}
    return {
        **base,
        "id": ident,
        "name": name,
        "entry": str(folder / "theme.qml"),
        "ground": "#101010",
        "accent": accent,
        "detail": "A placeholder.",
        "schemes": ["dark"],
    }


def placeholders(folder=None):
    """Three rows standing in for looks to come."""
    root = Path(folder or tempfile.mkdtemp())
    return [row(*look, root / look[0]) for look in PLACEHOLDERS]
