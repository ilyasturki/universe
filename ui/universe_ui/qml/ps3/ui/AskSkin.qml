import QtQuick
import "../core"
import "../sound"

Item {
    readonly property color ground: Theme.contrast ? "#050509" : "#1f1e2a"
    readonly property color edge: Theme.hairline
    readonly property color surface: Theme.well
    readonly property color text: Theme.text
    readonly property color second: Theme.textSecondary
    readonly property color muted: Theme.textMuted
    readonly property color accent: Theme.accent
    readonly property color ink: "#14131b"
    readonly property real radius: 6
    readonly property real innerRadius: 4
    readonly property real leading: 1.12
    readonly property bool rich: true
    readonly property int weight: Font.Normal
    readonly property int boldWeight: Font.Medium

    function face(text, bold) {
        return bold ? Theme.mediumFamily : Theme.family;
    }

    // Its bold is a family of its own, which only rich text switches to.
    function strong(run) {
        return "<span style=\"font-family:'" + Theme.mediumFamily + "'\">" + run + "</span>";
    }

    function sound(name) {
        Sound.play({
            listen: "tick",
            sent: "select"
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
