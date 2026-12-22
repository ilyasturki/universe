import QtQuick
import "../core"
import "Medals.js" as Medals

Rectangle {
    id: banner

    property real unit: 1
    property string name
    property string description
    property string icon
    property string rarityText
    property string grade
    property real shown: 1

    radius: 8 * unit
    color: "#d9100f16"
    border.width: 1
    border.color: Qt.rgba(1, 1, 1, 0.22)

    Image {
        id: coin

        anchors.left: parent.left
        anchors.leftMargin: 22 * banner.unit
        anchors.verticalCenter: parent.verticalCenter
        width: 64 * banner.unit
        height: width
        sourceSize: Qt.size(128, 128)
        source: Medals.coin(banner.grade || "bronze")
    }

    Column {
        anchors.left: coin.right
        anchors.leftMargin: 20 * banner.unit
        anchors.right: parent.right
        anchors.rightMargin: 22 * banner.unit
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6 * banner.unit

        Text {
            width: parent.width
            text: "You have earned a trophy."
            color: Qt.rgba(1, 1, 1, 0.78)
            font.family: Theme.family
            font.pixelSize: 19 * banner.unit
            elide: Text.ElideRight
        }

        Text {
            objectName: "unlockName"

            width: parent.width
            text: banner.name
            color: "#ffffff"
            font.family: Theme.family
            font.pixelSize: 26 * banner.unit
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: 19 * banner.unit
            elide: Text.ElideRight
        }
    }
}
