import QtQuick
import "../core"

// Left of a column entered from another: the icon it was entered from, and the arrow back.
Item {
    id: trail

    property string icon: ""
    property string picture: ""
    property string badge: ""

    anchors.fill: parent

    XIcon {
        x: Theme.dp(316) - width / 2
        y: Theme.dp(Theme.itemY + 10) - height / 2
        width: Theme.dp(trail.picture !== "" ? 146 : 96)
        height: Theme.dp(96)
        kind: trail.icon
        picture: trail.picture
    }

    Rectangle {
        visible: trail.badge !== ""
        x: Theme.dp(217)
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
        x: Theme.dp(443) - width / 2
        y: Theme.dp(Theme.itemY) - height / 2
        width: Theme.dp(32)
        height: width
        kind: "caret"
    }
}
