import QtQuick
import "../core"

// The focused icon's name: under it on the top row, over it below, held on screen.
Item {
    id: bubble

    property string text: ""
    property point tip: Qt.point(0, 0)
    property bool below: true
    property real bounds: 1920

    readonly property real point: Theme.dp(40)
    readonly property real plateWidth: Math.min(Theme.dp(900), Math.ceil(label.implicitWidth) + Theme.dp(74))
    readonly property real plateHeight: Math.max(Theme.dp(150), label.height + Theme.dp(48))

    x: Math.round(Math.max(Theme.dp(24), Math.min(tip.x - plateWidth / 2, bounds - plateWidth - Theme.dp(24))))
    y: Math.round(below ? tip.y : tip.y - point - plateHeight)
    width: plateWidth
    height: plateHeight + point
    visible: text !== ""
    opacity: 0

    function appear() {
        arrive.restart();
    }
    NumberAnimation {
        id: arrive
        target: bubble
        property: "opacity"
        from: 0
        to: 1
        duration: 34
    }

    Rectangle {
        width: Theme.dp(34)
        height: width
        x: Math.round(bubble.tip.x - bubble.x - width / 2)
        y: bubble.below ? Math.round(bubble.point - width / 2) : Math.round(bubble.plateHeight - width / 2)
        rotation: 45
        color: Theme.bubble
        opacity: 0.95
    }

    Rectangle {
        y: bubble.below ? bubble.point : 0
        width: bubble.plateWidth
        height: bubble.plateHeight
        radius: Theme.dp(34)
        color: Theme.bubble
        opacity: 0.95

        Text {
            id: label
            anchors.centerIn: parent
            width: Math.min(implicitWidth, Theme.dp(826))
            text: bubble.text
            color: Theme.text
            font.family: Theme.sans
            font.pixelSize: Theme.sp(58)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            elide: Text.ElideRight
            maximumLineCount: 2
        }
    }
}
