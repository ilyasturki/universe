import QtQuick
import "../core"
import "../../ui" as Base

// A source's sign-in link as a QR code, the URL and the flow's status; shown while `api.screens.login` runs for `source`.
Item {
    id: card
    objectName: "loginCard"

    property string source: ""
    // An add-on's { url, picture }, shown in place of the sign-in.
    property var link: null
    readonly property string url: link ? link.url : login.url
    readonly property string picture: link ? link.picture : ""
    property real qrSize: Theme.dp(link ? 220 : 256)
    readonly property var login: api.screens.login

    height: Math.max(tile.visible ? tile.y + tile.height : 0, shot.visible ? shot.y + shot.height : 0, info.y + info.height) + Theme.dp(22)
    visible: link ? url !== "" || picture !== "" : source !== "" && login.source === source && (login.url !== "" || login.status !== "")

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(Theme.radiusCard)
        color: Theme.glass
        border.width: 1
        border.color: Theme.glassEdge
    }

    Image {
        id: shot
        objectName: "addonPicture"
        x: Theme.dp(22)
        y: Theme.dp(22)
        height: card.qrSize
        width: visible ? Math.min(Math.round(height * 16 / 9), card.width - x * 2 - (tile.visible ? card.qrSize + Theme.dp(22) : 0)) : 0
        visible: card.picture !== ""
        source: card.picture
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        sourceSize.height: 512
    }

    Rectangle {
        id: tile
        x: shot.visible ? shot.x + shot.width + Theme.dp(22) : Theme.dp(22)
        y: Theme.dp(22)
        width: card.qrSize
        height: width
        radius: Theme.dp(8)
        color: "#ffffff"
        visible: card.url !== ""

        Loader {
            anchors.fill: parent
            anchors.margins: Theme.dp(14)
            active: card.url !== ""
            sourceComponent: Base.QrCode {
                matrix: card.link ? api.screens.links.matrix(card.url) : card.login.matrix
            }
        }
    }

    Column {
        id: info
        x: tile.visible ? tile.x + tile.width + Theme.dp(30) : shot.visible ? shot.x + shot.width + Theme.dp(30) : Theme.dp(30)
        y: Theme.dp(30)
        width: parent.width - x - Theme.dp(30)
        spacing: Theme.dp(14)

        Label {
            width: parent.width
            objectName: "scanLine"
            visible: card.url !== "" || !card.link
            text: card.link ? "Scan to read its source on your phone" : "Scan to sign in on your phone"
            bold: true
            wrapMode: Text.WordWrap
        }

        Label {
            width: parent.width
            visible: !card.link
            text: card.url
            color: Theme.accent
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 4
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }

        Label {
            width: parent.width
            visible: !card.link
            text: card.login.status
            color: Theme.textSecondary
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }
}
