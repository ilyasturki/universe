import QtQuick
import "../core"

Item {
    id: pad

    property QtObject pin: api.lock
    readonly property bool pointing: api.keys.mode === "mouse"
    readonly property real keyW: Theme.dp(150)
    readonly property real keyH: Theme.dp(76)
    readonly property real gap: Theme.dp(8)

    Wave {
        anchors.fill: parent
        running: pad.visible && !Theme.covered
    }

    Frame {
        id: frame
        icon: "lock"
        title: pad.pin.asking ? pad.pin.title : "Lock"
        touched: false
    }

    Column {
        anchors.horizontalCenter: parent.horizontalCenter
        y: (frame.contentTop + frame.contentBottom - height) / 2
        spacing: Theme.dp(22)

        Label {
            objectName: "lockTitle"
            anchors.horizontalCenter: parent.horizontalCenter
            text: pad.pin.asking ? pad.pin.prompt : pad.pin.title
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }

        Row {
            objectName: "lockDots"
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.dp(12)

            Repeater {
                model: 6

                Rectangle {
                    required property int index
                    readonly property bool filled: index < pad.pin.entered

                    width: Theme.dp(52)
                    height: Theme.dp(60)
                    color: Theme.shade
                    border.width: Math.max(1, Theme.dp(2))
                    border.color: index === pad.pin.entered ? Theme.text : Theme.hairline

                    Rectangle {
                        anchors.centerIn: parent
                        width: Theme.dp(18)
                        height: width
                        radius: width / 2
                        visible: parent.filled
                        color: Theme.text
                    }
                }
            }
        }

        Label {
            objectName: "lockMessage"
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(pad.width - Theme.dp(80), Theme.dp(900))
            height: Math.ceil(font.pixelSize * 1.4)
            horizontalAlignment: Text.AlignHCenter
            text: pad.pin.message
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: pad.gap

            Grid {
                columns: 3
                spacing: pad.gap

                Repeater {
                    model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "back"]

                    Item {
                        id: cell

                        required property string modelData
                        width: pad.keyW
                        height: pad.keyH

                        PinKey {
                            anchors.fill: parent
                            visible: cell.modelData !== ""
                            key: cell.modelData
                        }
                    }
                }
            }

            PinKey {
                width: 3 * pad.keyW + 2 * pad.gap
                height: Math.max(pad.keyH, Theme.sp(Theme.fontBody) * 1.6)
                key: pad.pin.asking ? "cancel" : "logout"
            }
        }
    }

    component PinKey: Rectangle {
        id: button

        property string key
        readonly property bool current: pad.pin.cursor === key && !pad.pointing

        objectName: "lockKey"
        radius: Theme.dp(4)
        color: area.pressed ? Qt.rgba(1, 1, 1, 0.4) : current || area.containsMouse ? Qt.rgba(1, 1, 1, 0.28) : Qt.rgba(0, 0, 0, 0.3)
        border.width: current ? Theme.dp(2) : Math.max(1, Theme.dp(1))
        border.color: current ? "white" : Theme.hairline

        Accessible.ignored: key === ""
        Accessible.role: Accessible.Button
        Accessible.name: key === "logout" ? "Log out" : key === "cancel" ? "Cancel" : key === "back" ? "Delete" : key
        Accessible.onPressAction: pad.pin.tap(key)

        Label {
            anchors.centerIn: parent
            text: button.key === "logout" ? "Log out" : button.key === "cancel" ? "Cancel" : button.key === "back" ? "⌫" : button.key
            font.pixelSize: Theme.sp(button.key.length > 1 ? Theme.fontBody : 32)
        }

        MouseArea {
            id: area

            anchors.fill: parent
            hoverEnabled: true
            onClicked: pad.pin.tap(button.key)
        }
    }
}
