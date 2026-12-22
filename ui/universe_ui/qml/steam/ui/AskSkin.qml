import QtQuick
import "../core"
import "../sound"

Item {
    readonly property color ground: Theme.dialog
    readonly property color edge: Theme.hairlineSoft
    readonly property color surface: Theme.button
    readonly property color text: Theme.text
    readonly property color second: Theme.textSecondary
    readonly property color muted: Theme.textMuted
    readonly property color accent: Theme.accent
    readonly property color ink: Theme.glyphInk
    readonly property real radius: 6
    readonly property real innerRadius: Theme.radiusButton
    readonly property real leading: 1.3
    readonly property bool rich: false
    readonly property int weight: Font.Normal
    readonly property int boldWeight: Font.Bold

    function face(text, bold) {
        return Theme.sans;
    }

    function strong(run) {
        return "<b>" + run + "</b>";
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
