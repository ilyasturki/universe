import QtQuick
import "../core"
import "../sound"

Item {
    readonly property color ground: Theme.contrast ? "#14161c" : Qt.rgba(Theme.glassModal.r, Theme.glassModal.g, Theme.glassModal.b, 1)
    readonly property color edge: Theme.glassEdge
    readonly property color surface: Theme.well
    readonly property color text: Theme.text
    readonly property color second: Theme.textSecondary
    readonly property color muted: Theme.textMuted
    readonly property color accent: Theme.accent
    readonly property color ink: Theme.onLight
    readonly property real radius: 16
    readonly property real innerRadius: 10
    readonly property real leading: 1.12
    readonly property bool rich: true
    readonly property int weight: Font.Light
    readonly property int boldWeight: Font.DemiBold

    function face(text, bold) {
        return Theme.face(text, bold);
    }

    // Its bold is a family of its own, which only rich text switches to.
    function strong(run) {
        return "<span style=\"font-family:'" + Theme.face(run, true) + "'; font-weight:600\">" + run + "</span>";
    }

    function sound(name) {
        Sound.play({
            listen: "tick",
            sent: "ok"
        }[name] || name);
    }

    readonly property Component keyboard: TextSheet {
        function ask(title, answer) {
            show({
                title: title,
                max: 400
            }, value => answer(value || ""));
        }
        function close() {
            open = false;
        }
    }
}
