import QtQuick

// The PS5 look drawn small, in its own colours whatever look is running.
Rectangle {
    id: root

    readonly property real u: width / 320

    radius: u * 14
    gradient: Gradient {
        GradientStop {
            position: 0
            color: "#1b4fa8"
        }
        GradientStop {
            position: 1
            color: "#050c22"
        }
    }
    clip: true

    Row {
        x: root.u * 18
        y: root.u * 14
        spacing: root.u * 14

        Repeater {
            model: 3

            Rectangle {
                width: root.u * (index === 0 ? 44 : 36)
                height: root.u * 6
                radius: root.u * 3
                color: index === 0 ? "#ffffff" : "#6f89bd"
            }
        }
    }

    Rectangle {
        x: root.u * 18
        y: root.u * 52
        width: root.u * 96
        height: root.u * 96
        radius: root.u * 12
        color: "#2f6be0"
        border.width: root.u * 3
        border.color: "#ffffff"
    }

    Column {
        x: root.u * 130
        y: root.u * 52
        spacing: root.u * 10

        Repeater {
            model: 3

            Rectangle {
                width: root.u * 56
                height: root.u * 28
                radius: root.u * 8
                color: "#ffffff"
                opacity: 0.16
            }
        }
    }

    Rectangle {
        x: root.u * 18
        y: root.u * 160
        width: root.u * 120
        height: root.u * 8
        radius: root.u * 4
        color: "#ffffff"
        opacity: 0.8
    }
}
