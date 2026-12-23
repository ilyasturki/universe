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

    readonly property Item stage: {
        var i = parent;
        while (i && i.slid === undefined)
            i = i.parent;
        return i;
    }
    readonly property real entered: stage ? stage.slid : 1

    // Its icon lands where the cross's own goes, whatever the page's drift.
    x: stage ? -stage.x : 0
    width: parent.width
    height: parent.height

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
        scale: 1 + (Theme.catIconOn / Theme.catIcon - 1) * (1 - trail.entered)
        kind: trail.category
    }

    Repeater {
        model: trail.siblings

        XIcon {
            required property string modelData
            required property int index

            opacity: 0.2 * trail.entered
            x: Theme.dp(565 - 145 * trail.entered - 86 * trail.aside) - width / 2
            y: Theme.dp(Theme.itemY + 150 + 80 * index) - height / 2
            width: Theme.dp(52)
            height: width
            kind: modelData
        }
    }

    XIcon {
        id: back

        x: Theme.dp(565 - 298 * trail.entered - 86 * trail.aside) - width / 2
        y: Theme.dp(Theme.itemY + 10 * trail.entered) - height / 2
        scale: trail.picture !== "" ? 1 : 1 + (Theme.itemIconOn / 96 - 1) * (1 - trail.entered)
        width: Theme.dp(trail.picture !== "" ? 170 : 96)
        height: Theme.dp(96)
        kind: trail.icon
        picture: trail.picture
    }

    // At rest while the icon slides, or a press would lose it.
    Item {
        objectName: "trailBack"
        x: Theme.dp(trail.menued ? 181 : 267) - width / 2
        y: Theme.dp(Theme.itemY + 10) - height / 2
        width: back.width
        height: back.height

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
