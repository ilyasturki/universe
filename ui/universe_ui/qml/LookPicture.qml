import QtQuick

// The Universe look drawn small, in its own colours whatever look is running.
Rectangle {
    id: root

    readonly property real u: width / 320

    radius: u * 14
    color: "#0e0f13"
    clip: true

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop {
                position: 0
                color: "#2a3f66"
            }
            GradientStop {
                position: 1
                color: "#0e0f13"
            }
        }
        opacity: 0.8
    }

    Row {
        x: root.u * 18
        y: root.u * 14
        spacing: root.u * 8

        Repeater {
            model: 4

            Rectangle {
                width: root.u * (index === 0 ? 46 : 34)
                height: root.u * 14
                radius: height / 2
                color: index === 0 ? "#5aa0ff" : "#3a3f4d"
            }
        }
    }

    Rectangle {
        x: root.u * 18
        y: root.u * 70
        width: root.u * 130
        height: root.u * 10
        radius: root.u * 3
        color: "#e8eaf0"
    }

    Rectangle {
        x: root.u * 18
        y: root.u * 88
        width: root.u * 90
        height: root.u * 6
        radius: root.u * 3
        color: "#7d8394"
    }

    Row {
        x: root.u * 18
        y: root.u * 128
        spacing: root.u * 10

        Repeater {
            model: 5

            Rectangle {
                width: root.u * 48
                height: root.u * 56
                radius: root.u * 6
                color: ["#5aa0ff", "#a06ad0", "#d08a4a", "#4ab080", "#c85a6a"][index]
                opacity: index === 0 ? 1 : 0.7
                border.width: index === 0 ? root.u * 2 : 0
                border.color: "#ffffff"
            }
        }
    }
}
