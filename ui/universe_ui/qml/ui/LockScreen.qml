import QtQuick

// Over every look, the installed ones too; the keys reach it from api.lock, so it never takes the focus.
Item {
    id: lock

    objectName: "lockScreen"

    property string look: ""

    readonly property QtObject pin: api.lock
    readonly property real dp: Math.min(width / 1920, height / 1080)
    readonly property real ts: api.theme.textScale
    readonly property bool contrast: api.theme.highContrast
    readonly property bool light: Qt.color(api.theme.ground).hslLightness > 0.5
    readonly property color ink: light ? "#101116" : "#f2f3f5"
    readonly property color muted: Qt.rgba(ink.r, ink.g, ink.b, contrast ? 0.85 : 0.6)
    readonly property color fill: Qt.rgba(ink.r, ink.g, ink.b, contrast ? 0.16 : 0.08)
    readonly property color accent: contrast ? ink : api.theme.accent
    readonly property bool pointing: api.keys.mode === "mouse"
    readonly property real key: Math.min(112 * dp, (height * 0.9 - (330 * ts + 64) * dp) / 4.72)
    readonly property real gap: key * 0.24

    visible: pin.locked || pin.asking

    Connections {
        target: api.lock
        function onLoggingOut() {
            Qt.quit();
        }
    }

    Rectangle {
        anchors.fill: parent
        color: api.theme.ground
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onWheel: wheel => wheel.accepted = true
    }

    // The look's own pad; one that fails to load leaves the plain one.
    Loader {
        id: own

        anchors.fill: parent
        source: lock.look
    }

    Loader {
        anchors.fill: parent
        active: lock.look === "" || own.status === Loader.Error
        sourceComponent: Item {
            Column {
                anchors.centerIn: parent
                spacing: 28 * lock.dp

                Column {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 10 * lock.dp

                    Text {
                        objectName: "lockAsked"
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: lock.pin.asking
                        text: lock.pin.title
                        color: lock.muted
                        font.pixelSize: 26 * lock.dp * lock.ts
                        font.weight: Font.Light
                    }

                    Text {
                        objectName: "lockTitle"
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: lock.pin.asking ? lock.pin.prompt : lock.pin.title
                        color: lock.ink
                        font.pixelSize: 44 * lock.dp * lock.ts
                        font.weight: Font.Light
                    }
                }

                Row {
                    objectName: "lockDots"
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 22 * lock.dp

                    Repeater {
                        model: 6

                        Rectangle {
                            required property int index
                            width: 18 * lock.dp
                            height: width
                            radius: width / 2
                            color: index < lock.pin.entered ? lock.ink : "transparent"
                            border.width: Math.max(1, 2 * lock.dp)
                            border.color: index < lock.pin.entered ? lock.ink : lock.muted
                        }
                    }
                }

                Text {
                    objectName: "lockMessage"
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(lock.width - 80 * lock.dp, 900 * lock.dp)
                    height: Math.ceil(font.pixelSize * 1.4)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: lock.pin.message
                    color: lock.ink
                    font.pixelSize: 26 * lock.dp * lock.ts
                    font.weight: Font.Light
                }

                Grid {
                    anchors.horizontalCenter: parent.horizontalCenter
                    columns: 3
                    spacing: lock.gap

                    Repeater {
                        model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "back"]

                        Item {
                            id: cell

                            required property string modelData
                            width: lock.key
                            height: lock.key

                            LockKey {
                                anchors.fill: parent
                                visible: cell.modelData !== ""
                                key: cell.modelData
                                round: true
                            }
                        }
                    }
                }

                LockKey {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 3 * lock.key + 2 * lock.gap
                    height: Math.max(64 * lock.dp, label.implicitHeight + 24 * lock.dp)
                    key: lock.pin.asking ? "cancel" : "logout"
                }
            }
        }
    }

    component LockKey: Rectangle {
        id: button

        property string key
        property bool round: false
        readonly property bool current: lock.pin.cursor === key && !lock.pointing
        property alias label: text

        objectName: "lockKey"
        radius: round ? width / 2 : height / 2
        color: area.pressed ? Qt.rgba(lock.ink.r, lock.ink.g, lock.ink.b, 0.22) : round || area.containsMouse ? lock.fill : "transparent"
        border.width: current ? Math.max(2, 3 * lock.dp) : 0
        border.color: lock.accent

        MenuGlyph {
            anchors.centerIn: parent
            visible: button.key === "back"
            width: 40 * lock.dp * lock.ts
            height: width
            kind: "backspace"
            tint: lock.ink
        }

        Text {
            id: text

            anchors.centerIn: parent
            visible: button.key !== "back"
            text: button.key === "logout" ? "Log out" : button.key === "cancel" ? "Cancel" : button.key
            color: button.round ? lock.ink : lock.muted
            font.pixelSize: (button.round ? 40 : 26) * lock.dp * lock.ts
            font.weight: button.round ? Font.Light : Font.DemiBold
        }

        MouseArea {
            id: area

            anchors.fill: parent
            hoverEnabled: true
            onClicked: lock.pin.tap(button.key)
        }
    }
}
