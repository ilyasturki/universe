import QtQuick
import "../core"
import "../sound"

Item {
    readonly property color ground: Theme.card
    readonly property color edge: Theme.hairline
    readonly property color surface: Theme.washStrong
    readonly property color text: Theme.text
    readonly property color second: Theme.textSecondary
    readonly property color muted: Theme.textMuted
    readonly property color accent: Theme.accent
    readonly property color ink: Theme.card
    readonly property real radius: 40
    readonly property real innerRadius: 24
    readonly property real leading: 1.36
    readonly property bool rich: false
    readonly property int weight: Font.Normal
    readonly property int boldWeight: Font.Medium

    function face(text, bold) {
        return Theme.sans;
    }

    function strong(run) {
        return "<b>" + run + "</b>";
    }

    function sound(name) {
        Sound.play({
            listen: "open",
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
