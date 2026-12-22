import QtQuick
import "../core"

Rectangle {
    property real fraction: 0
    property color fill: Theme.text

    height: Theme.dp(8)
    radius: height / 2
    color: Theme.well

    Rectangle {
        width: parent.width * Math.max(0, Math.min(1, parent.fraction))
        height: parent.height
        radius: height / 2
        color: parent.fill
    }
}
