import QtQuick
import "../core"
import "../../kit" as Kit

Item {
    id: trail

    property string icon: ""
    property string picture: ""
    property string badge: ""
    property string category: ""
    property var siblings: []
    property bool menued: false

    anchors.fill: parent

    property real entered: 0
    Behavior on entered {
        NumberAnimation {
            duration: Theme.durSlide
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.slide
        }
    }
    Component.onCompleted: entered = 1

    property real aside: menued ? 1 : 0
    Behavior on aside {
        NumberAnimation {
            duration: Theme.durPanel
            easing.type: Easing.OutCubic
        }
    }

    XIcon {
        visible: trail.category !== ""
        opacity: 0.5 * trail.entered
        x: Theme.dp(565 - 298 * trail.entered - 86 * trail.aside) - width / 2
        y: Theme.dp(Theme.catY) - height / 2
        width: Theme.dp(Theme.catIcon)
        height: width
        kind: trail.category
    }

    Repeater {
        model: trail.siblings

        XIcon {
            required property string modelData
            required property int index

            opacity: 0.2 * trail.entered
            x: Theme.dp(420 - 86 * trail.aside) - width / 2
            y: Theme.dp(Theme.itemY + 150 + 80 * index) - height / 2
            width: Theme.dp(52)
            height: width
            kind: modelData
        }
    }

    XIcon {
        objectName: "trailBack"
        x: Theme.dp(565 - 298 * trail.entered - 86 * trail.aside) - width / 2
        y: Theme.dp(Theme.itemY + 10) - height / 2
        width: Theme.dp(trail.picture !== "" ? 170 : 96)
        height: Theme.dp(96)
        kind: trail.icon
        picture: trail.picture

        Kit.Touch {
            direct: true
            action: "Cancel"
        }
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
        x: Theme.dp(426 + 32 * (1 - trail.entered) - 86 * trail.aside) - width / 2
        y: Theme.dp(Theme.itemY) - height / 2
        width: Theme.dp(32)
        height: width
        kind: "caret"
    }
}
