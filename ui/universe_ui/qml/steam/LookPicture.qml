import QtQuick

// The Steam Big Picture look drawn small, in its own colours whatever look is running.
Rectangle {
    id: root

    readonly property real u: width / 320

    radius: u * 14
    color: "#1a2532"
    clip: true

    Rectangle {
        x: root.u * 234
        y: root.u * 9
        width: root.u * 30
        height: root.u * 14
        radius: height / 2
        color: "#445260"
    }

    Rectangle {
        x: root.u * 270
        y: root.u * 9
        width: root.u * 34
        height: root.u * 14
        radius: height / 2
        color: "#445260"
    }

    Row {
        x: root.u * 16
        y: root.u * 38
        spacing: root.u * 6

        Rectangle {
            width: root.u * 132
            height: root.u * 66
            color: "#2f5f8a"
            border.width: root.u * 2
            border.color: "#c8ccd0"
        }

        Repeater {
            model: ["#5a3b6e", "#2f6e58", "#7a4a2b"]

            Rectangle {
                width: root.u * 44
                height: root.u * 66
                color: modelData
                opacity: 0.85
            }
        }
    }

    Rectangle {
        x: root.u * 16
        y: root.u * 120
        width: root.u * 58
        height: root.u * 12
        radius: height / 2
        color: "#445260"
    }

    Row {
        x: root.u * 16
        y: root.u * 140
        spacing: root.u * 6

        Repeater {
            model: 3

            Rectangle {
                width: root.u * 72
                height: root.u * 22
                color: "#2d3b49"
            }
        }
    }

    // Qt caps a corner's radius at half its rectangle's height: the bar is drawn twice as tall, then half covered.
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: root.radius * 2
        radius: root.radius
        color: "#000000"
    }

    Rectangle {
        y: root.height - root.radius * 2
        width: parent.width
        height: root.radius
        color: root.color
    }
}
