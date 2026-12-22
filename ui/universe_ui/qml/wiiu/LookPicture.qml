import QtQuick

// The Wii U look drawn small, in its own colours whatever look is running.
Rectangle {
    id: root

    readonly property real u: width / 320

    radius: u * 8
    color: "#e8eeee"
    clip: true

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.u * 10
        spacing: root.u * 5

        Repeater {
            model: 3

            Rectangle {
                width: root.u * (index === 0 ? 10 : 6)
                height: root.u * (index === 0 ? 7 : 5)
                radius: root.u * 2
                color: index === 0 ? "#05cad7" : "#babdba"
            }
        }
    }

    Grid {
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.u * 30
        columns: 5
        spacing: root.u * 11

        Repeater {
            model: 10

            Rectangle {
                width: root.u * 42
                height: width
                radius: root.u * 8
                color: index === 1 ? "#40c2d9" : "#ffffff"
                border.width: root.u
                border.color: "#c9d2d1"
                antialiasing: true

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: root.u * 4
                    radius: root.u * 5
                    color: ["#e0463c", "#3aa6c9", "#48c45a", "#d9a21b", "#8e5bd0"][index % 5]
                }
            }
        }
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.u * 14
        spacing: root.u * 18

        Repeater {
            model: ["#f4892f", "#3fae29", "#fbb814", "#1668d8", "#18b7c6", "#1c9be0"]

            Rectangle {
                width: root.u * 22
                height: width
                radius: root.u * 6
                color: modelData
            }
        }
    }
}
