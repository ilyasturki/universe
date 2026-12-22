import QtQuick

Item {
    id: root

    property real unit: 1
    readonly property bool silent: api.home.muted || api.home.volumePercent === 0
    readonly property var look: api.theme.card
    readonly property color ink: look.ink || "#ffffff"

    Rectangle {
        id: osd
        objectName: "osdCard"

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 120 * root.unit
        width: 380 * root.unit
        height: 72 * root.unit
        radius: height / 2
        color: root.look.fill || "#e0141418"
        border.width: root.look.edge ? 1 : 0
        border.color: root.look.edge || "transparent"
        opacity: api.home.osd && !api.home.open ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: 160
            }
        }

        MenuGlyph {
            id: speaker
            objectName: "osdGlyph"

            anchors.left: parent.left
            anchors.leftMargin: 26 * root.unit
            anchors.verticalCenter: parent.verticalCenter
            width: 30 * root.unit
            height: width
            kind: root.silent ? "mute" : "volume-up"
            tint: root.ink
        }

        Text {
            anchors.left: speaker.right
            anchors.leftMargin: 18 * root.unit
            anchors.right: percent.left
            anchors.rightMargin: 12 * root.unit
            anchors.top: parent.top
            anchors.topMargin: 15 * root.unit
            text: api.home.volumeOutput
            color: root.ink
            font.family: root.look.family || Qt.application.font.family
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: 9 * root.unit
            font.pixelSize: 16 * root.unit
        }

        Text {
            id: percent
            objectName: "osdPercent"

            anchors.right: parent.right
            anchors.rightMargin: 28 * root.unit
            anchors.top: parent.top
            anchors.topMargin: 15 * root.unit
            text: api.home.volumePercent + "%"
            color: Qt.alpha(root.ink, 0.72)
            font.family: root.look.family || Qt.application.font.family
            opacity: api.home.muted ? 0.45 : 1
            font.pixelSize: 16 * root.unit
        }

        Rectangle {
            anchors.left: speaker.right
            anchors.leftMargin: 18 * root.unit
            anchors.right: parent.right
            anchors.rightMargin: 28 * root.unit
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 18 * root.unit
            height: 6 * root.unit
            radius: height / 2
            color: Qt.alpha(root.ink, 0.25)

            Rectangle {
                objectName: "osdFill"

                width: parent.width * Math.min(api.home.volumePercent, 100) / 100
                height: parent.height
                radius: parent.radius
                color: root.ink
                opacity: api.home.muted ? 0.4 : 1

                Behavior on width {
                    NumberAnimation {
                        duration: 120
                    }
                }
            }
        }
    }
}
