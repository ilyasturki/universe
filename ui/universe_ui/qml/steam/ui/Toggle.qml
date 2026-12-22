import QtQuick
import "../core"

Rectangle {
    id: root

    property bool on: false

    width: Theme.dp(56)
    height: Theme.dp(32)
    radius: height / 2
    color: on ? Theme.accentStrong : Theme.toggleOff

    Behavior on color {
        ColorAnimation {
            duration: Theme.durToggle
        }
    }

    Rectangle {
        width: parent.height
        height: width
        radius: width / 2
        x: root.on ? parent.width - width : 0
        color: Theme.onArt

        Behavior on x {
            NumberAnimation {
                duration: Theme.durToggle
                easing.type: Easing.InOutSine
            }
        }
    }
}
