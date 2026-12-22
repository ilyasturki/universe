import QtQuick
import "../core"

// The ground of every screen: pale, with faint pad shapes lying about.
Rectangle {
    id: ground

    gradient: Gradient {
        GradientStop {
            position: 0
            color: Theme.groundTop
        }
        GradientStop {
            position: 1
            color: Theme.groundBottom
        }
    }

    // Placed on a 1920 by 1080 field: a cross, a ring or a pill, turned.
    readonly property var shapes: [[140, 330, 0, -35], [520, 80, 1, 2], [980, 930, 2, 39], [1500, 110, 0, -28], [1760, 760, 1, 9], [430, 800, 2, -24], [1200, 420, 1, 13], [760, 520, 0, -4], [1640, 420, 2, 33]]

    Repeater {
        model: ground.shapes

        Item {
            id: shape

            required property var modelData
            readonly property int kind: modelData[2]

            x: modelData[0] * ground.width / 1920
            y: modelData[1] * ground.height / 1080
            rotation: modelData[3]
            opacity: 0.55

            Rectangle {
                visible: shape.kind === 0
                anchors.centerIn: parent
                width: Theme.dp(128)
                height: Theme.dp(44)
                radius: Theme.dp(8)
                color: "white"
            }
            Rectangle {
                visible: shape.kind === 0
                anchors.centerIn: parent
                width: Theme.dp(44)
                height: Theme.dp(128)
                radius: Theme.dp(8)
                color: "white"
            }
            Rectangle {
                visible: shape.kind === 1
                anchors.centerIn: parent
                width: Theme.dp(104)
                height: width
                radius: width / 2
                color: "transparent"
                border.width: Theme.dp(30)
                border.color: "white"
            }
            Rectangle {
                visible: shape.kind === 2
                anchors.centerIn: parent
                width: Theme.dp(180)
                height: Theme.dp(92)
                radius: Theme.dp(40)
                color: "white"
            }
        }
    }
}
