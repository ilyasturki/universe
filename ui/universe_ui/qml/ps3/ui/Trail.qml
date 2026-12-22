import QtQuick
import "../core"

// Left of a column entered from another: the icon it was entered from, and the arrow back.
Item {
    id: trail

    property string icon: ""
    property string picture: ""
    property string badge: ""

    anchors.fill: parent

    // The folder's icon leaves its column for the left on the cross's curve.
    property real entered: 0
    Behavior on entered {
        NumberAnimation {
            duration: Theme.durSlide
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.slide
        }
    }
    Component.onCompleted: entered = 1

    XIcon {
        x: Theme.dp(565 - 298 * trail.entered) - width / 2
        y: Theme.dp(Theme.itemY + 10) - height / 2
        width: Theme.dp(trail.picture !== "" ? 170 : 96)
        height: Theme.dp(96)
        kind: trail.icon
        picture: trail.picture
    }

    Rectangle {
        visible: trail.badge !== ""
        x: Theme.dp(168 + 298 * (1 - trail.entered))
        y: Theme.dp(Theme.itemY - 68)
        width: Theme.dp(60)
        height: width
        radius: width / 2
        color: "#c6c4d8"

        XIcon {
            anchors.fill: parent
            anchors.margins: parent.width * 0.16
            kind: trail.badge
            flat: "#5d577c"
        }
    }

    XIcon {
        opacity: trail.entered
        x: Theme.dp(426 + 32 * (1 - trail.entered)) - width / 2
        y: Theme.dp(Theme.itemY) - height / 2
        width: Theme.dp(32)
        height: width
        kind: "caret"
    }
}
