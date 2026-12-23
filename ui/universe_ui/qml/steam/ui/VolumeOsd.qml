import QtQuick
import "../core"

Item {
    id: root

    property real unit: 1
    readonly property real rest: 96 * unit
    readonly property bool silent: api.home.muted || api.home.volumePercent === 0

    Rectangle {
        id: osd
        objectName: "osdCard"

        x: 48 * root.unit
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.rest
        width: 420 * root.unit
        height: 92 * root.unit
        radius: 4 * root.unit
        color: Theme.bar
        opacity: api.home.osd && !api.home.open ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durDrawer / 2
            }
        }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: 24 * root.unit
            y: 16 * root.unit
            anchors.right: percent.left
            anchors.rightMargin: 12 * root.unit
            text: api.home.volumeOutput
            color: Theme.text
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: 9 * root.unit
            font.family: Theme.sans
            font.weight: Font.DemiBold
            font.pixelSize: 18 * root.unit
        }

        Text {
            id: percent
            objectName: "osdPercent"

            anchors.right: parent.right
            anchors.rightMargin: 24 * root.unit
            y: 16 * root.unit
            text: api.home.volumePercent + "%"
            color: api.home.muted ? Theme.textSecondary : Theme.text
            opacity: api.home.muted ? 0.6 : 1
            font.family: Theme.sans
            font.pixelSize: 18 * root.unit
        }

        Icon {
            id: speaker
            objectName: "osdGlyph"

            x: 24 * root.unit
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 16 * root.unit
            width: 26 * root.unit
            kind: root.silent ? "mute" : "volume"
        }

        Rectangle {
            anchors.left: speaker.right
            anchors.leftMargin: 18 * root.unit
            anchors.right: parent.right
            anchors.rightMargin: 24 * root.unit
            anchors.verticalCenter: speaker.verticalCenter
            height: 6 * root.unit
            radius: height / 2
            color: Theme.hairline

            Rectangle {
                objectName: "osdFill"

                width: parent.width * Math.min(api.home.volumePercent, 100) / 100
                height: parent.height
                radius: parent.radius
                color: Theme.accent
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
