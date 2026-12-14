import QtQuick

// A look drawn small, in its own colours whatever look is running: `look` is a built-in look's id.
Item {
    id: root

    property string look: "reprise"

    implicitWidth: 320
    implicitHeight: 200

    readonly property real u: width / 320

    Rectangle {
        anchors.fill: parent
        radius: root.u * (root.look === "switch2" ? 8 : 14)
        clip: true
        color: root.look === "switch2" ? "#ebebeb" : root.look === "ps5" ? "#0a1a3c" : "#0e0f13"
        gradient: root.look === "ps5" ? ps5Ground : null

        Gradient {
            id: ps5Ground

            GradientStop {
                position: 0
                color: "#1b4fa8"
            }
            GradientStop {
                position: 1
                color: "#050c22"
            }
        }

        Loader {
            anchors.fill: parent
            sourceComponent: root.look === "switch2" ? switch2 : root.look === "ps5" ? ps5 : reprise
        }
    }

    Component {
        id: reprise

        Item {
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
    }

    Component {
        id: switch2

        Item {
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
    }

    Component {
        id: ps5

        Item {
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
    }
}
