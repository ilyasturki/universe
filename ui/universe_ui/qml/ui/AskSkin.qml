import QtQuick
import "../core"
import "../sound"

Item {
    readonly property color ground: Theme.hc("#121318", "#0b0c10")
    readonly property color edge: Theme.surfaceBorder
    readonly property color surface: Theme.surface
    readonly property color text: Theme.text
    readonly property color second: Theme.textHint
    readonly property color muted: Theme.textMuted
    readonly property color accent: Theme.accent
    readonly property color ink: Theme.onLight
    readonly property real radius: 30
    readonly property real innerRadius: 18
    readonly property real leading: 1.36
    readonly property bool rich: false
    readonly property int weight: Font.Normal
    readonly property int boldWeight: Font.DemiBold

    function face(text, bold) {
        return Theme.sans;
    }

    function strong(run) {
        return "<b>" + run + "</b>";
    }

    function sound(name) {
        if (name === "ok" || name === "sent")
            Sound.enter();
        else if (name === "back")
            Sound.cancel();
        else if (name === "edge")
            Sound.edge();
        else if (name === "open")
            Sound.panel();
        else
            Sound.tick();
    }

    readonly property Component keyboard: KeyboardSheet {
        property var done: null

        function ask(title, answer) {
            done = answer;
            show(title, "", "text");
        }
        function close() {
            open = false;
        }

        onAccepted: value => done(value)
        onDismissed: done("")
    }
}
