import QtQuick
import "../core"

// The console's button: a white slab standing off the panel.
Item {
    id: raised

    property color face: "white"
    property color foot: "#e2e6e5"

    Rectangle {
        y: Theme.dp(6)
        width: parent.width
        height: parent.height - y
        radius: slab.radius
        color: Qt.rgba(0.1, 0.15, 0.15, 0.2)
    }

    Rectangle {
        id: slab

        anchors.fill: parent
        anchors.bottomMargin: Theme.dp(6)
        radius: Math.min(Theme.dp(34), height / 2)
        border.width: Theme.dp(2)
        border.color: Theme.hairline
        gradient: Gradient {
            GradientStop {
                position: 0.45
                color: raised.face
            }
            GradientStop {
                position: 1
                color: raised.foot
            }
        }
    }
}
