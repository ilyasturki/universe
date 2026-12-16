import QtQuick
import "../core"

Rectangle {
    id: root

    property string kind: "missing"
    property string label: ""
    property bool onLight: false
    property bool compact: false

    readonly property real fullWidth: dotWidth + Theme.dp(7) + words.width + Theme.dp(22)
    readonly property real dotWidth: Theme.dp(9)

    readonly property color tint: kind === "picked" ? "#5fd48a" : kind === "default" ? "#7fb2ff" : "#e0655a"

    width: compact ? dotWidth + Theme.dp(14) : fullWidth
    Accessible.name: label
    height: Theme.dp(28)
    radius: height / 2
    color: root.onLight ? Qt.rgba(0, 0, 0, 0.10) : Qt.rgba(0, 0, 0, 0.62)
    border.width: 1
    border.color: root.onLight ? Qt.rgba(0, 0, 0, 0.18) : Qt.rgba(1, 1, 1, 0.14)

    TextMetrics {
        id: words
        text: root.label
        font: text.font
    }

    Row {
        id: body
        anchors.centerIn: parent
        spacing: Theme.dp(7)

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: root.dotWidth
            height: width
            radius: width / 2
            color: root.tint
        }

        Text {
            id: text
            visible: !root.compact
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            color: root.onLight ? Theme.onLight : "#f2f3f5"
            font.family: Theme.sans
            font.weight: Font.DemiBold
            font.pixelSize: Theme.sp(16)
        }
    }
}
