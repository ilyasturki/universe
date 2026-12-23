import QtQuick
import "../core"
import "../../kit" as Kit

// The way out for a finger or the mouse, over the pages that show no hints. Narrow enough to sit left of what a page holds.
Rectangle {
    objectName: "backHint"
    width: Theme.dp(68)
    height: width
    radius: width / 2
    color: Qt.rgba(0, 0, 0, 0.72)

    Glyph {
        anchors.centerIn: parent
        width: Theme.dp(36)
        height: width
        kind: "back"
        tint: Theme.text
        stroke: 2.2
    }

    Kit.HintTouch {
        glyph: "B"
    }
}
