import QtQuick

// The PS3 look drawn small, in its own colours whatever look is running.
Rectangle {
    id: root

    readonly property real u: width / 320

    radius: u * 14
    gradient: Gradient {
        GradientStop {
            position: 0
            color: "#3a2a6e"
        }
        GradientStop {
            position: 1
            color: "#141028"
        }
    }
    clip: true

    Repeater {
        model: [112, 120, 130]

        Rectangle {
            required property int modelData
            required property int index

            x: -root.u * 30
            y: root.u * modelData
            width: root.u * 380
            height: root.u * (10 - index * 3)
            rotation: -7 + index * 2
            radius: height / 2
            color: "#ffffff"
            opacity: 0.14
        }
    }

    Repeater {
        model: 5

        Rectangle {
            required property int index

            x: root.u * (index === 1 ? 80 : 36 + index * 56 + (index > 1 ? 14 : 0))
            y: root.u * (index === 1 ? 40 : 46)
            width: root.u * (index === 1 ? 34 : 22)
            height: width
            radius: root.u * 6
            color: "#ffffff"
            opacity: index === 1 ? 1 : 0.55
        }
    }

    Repeater {
        model: 3

        Row {
            required property int index

            x: root.u * (index === 0 ? 74 : 82)
            y: root.u * (94 + index * 28 + (index > 0 ? 6 : 0))
            spacing: root.u * 14

            Rectangle {
                width: root.u * (index === 0 ? 40 : 24)
                height: root.u * (index === 0 ? 28 : 18)
                radius: root.u * 4
                color: "#ffffff"
                opacity: index === 0 ? 0.95 : 0.45
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: root.u * (index === 0 ? 100 : 70)
                height: root.u * 7
                radius: root.u * 3
                color: "#ffffff"
                opacity: index === 0 ? 0.9 : 0.35
            }
        }
    }
}
