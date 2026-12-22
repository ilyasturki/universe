import QtQuick

// The Switch 2 look drawn small, in its own colours whatever look is running.
Rectangle {
    id: root

    readonly property real u: width / 320

    radius: u * 8
    color: "#ebebeb"
    clip: true

    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.u * 34
        color: "#ebebeb"

        Rectangle {
            x: root.u * 18
            y: root.u * 9
            width: root.u * 18
            height: width
            radius: width / 2
            color: "#a8a8a8"
        }

        Rectangle {
            anchors.right: parent.right
            anchors.rightMargin: root.u * 18
            y: root.u * 12
            width: root.u * 44
            height: root.u * 10
            radius: root.u * 5
            color: "#c4c4c4"
        }
    }

    Row {
        x: root.u * 18
        y: root.u * 62
        spacing: root.u * 10

        Repeater {
            model: 4

            Rectangle {
                width: root.u * 62
                height: root.u * 62
                radius: root.u * 5
                color: ["#e60012", "#1656b9", "#2aa84a", "#f2a900"][index]
                border.width: index === 0 ? root.u * 3 : 0
                border.color: "#ffffff"
                antialiasing: true

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -root.u * 3
                    visible: index === 0
                    radius: parent.radius + root.u * 3
                    color: "transparent"
                    border.width: root.u * 3
                    border.color: "#1656b9"
                }
            }
        }
    }

    Rectangle {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.u * 36
        color: "#f7f7f7"

        Row {
            anchors.centerIn: parent
            spacing: root.u * 14

            Repeater {
                model: 5

                Rectangle {
                    width: root.u * 16
                    height: width
                    radius: width / 2
                    color: index === 0 ? "#1656b9" : "#c4c4c4"
                }
            }
        }
    }
}
