import QtQuick
import "../core"
import "../../kit" as Kit

// A round system icon under the grid; it grows and takes the four corners.
Item {
    id: dock

    property url source
    property string label: ""
    property bool focused: false
    property real size: Theme.dp(122)

    signal picked

    width: size
    height: size

    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.focusable: true
    Accessible.focused: focused

    Image {
        anchors.fill: parent
        source: dock.source
        sourceSize: Qt.size(Math.ceil(dock.size * 1.2), Math.ceil(dock.size * 1.2))
        mipmap: true
        scale: dock.focused ? 1.18 : 1
        Behavior on scale {
            NumberAnimation {
                duration: 50
                easing.type: Easing.OutQuad
            }
        }
    }

    Cursor {
        anchors.centerIn: parent
        visible: dock.focused
        body: dock.size * 1.18 + Theme.dp(8)
    }

    Kit.Touch {
        current: dock.focused
        onPicked: dock.picked()
    }
}
