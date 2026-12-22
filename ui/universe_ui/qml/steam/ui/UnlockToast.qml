import QtQuick
import "../core"
import "../../ui" as Base

Item {
    id: toast

    property string name: ""
    property string description: ""
    property string icon: ""
    property string rarityText: ""
    property real unit: 1
    // The overlay's fade of the card; the toast slides in from the edge with it.
    property real shown: 0

    Rectangle {
        x: (1 - toast.shown) * width * 0.6
        width: parent.width
        height: parent.height
        radius: 4 * toast.unit
        color: Theme.bar
        border.width: 1
        border.color: Theme.hairline

        Base.AchievementBadge {
            id: badge
            anchors.left: parent.left
            anchors.leftMargin: 16 * toast.unit
            anchors.verticalCenter: parent.verticalCenter
            width: 72 * toast.unit
            height: width
            icon: toast.icon
        }

        Column {
            anchors.left: badge.right
            anchors.leftMargin: 16 * toast.unit
            anchors.right: parent.right
            anchors.rightMargin: 18 * toast.unit
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2 * toast.unit

            Text {
                width: parent.width
                text: api.theme.unlocked + (toast.rarityText !== "" ? "  ·  " + toast.rarityText : "")
                color: Theme.accent
                elide: Text.ElideRight
                font.family: Theme.sans
                font.weight: Font.Bold
                font.pixelSize: 15 * toast.unit
            }

            Text {
                width: parent.width
                text: toast.name
                color: Theme.text
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: 14 * toast.unit
                font.family: Theme.sans
                font.weight: Font.Bold
                font.pixelSize: 24 * toast.unit
            }

            Text {
                width: parent.width
                visible: text !== ""
                text: toast.description
                color: Theme.textSecondary
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: 14 * toast.unit
                font.family: Theme.sans
                font.pixelSize: 17 * toast.unit
            }
        }
    }
}
