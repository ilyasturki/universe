import QtQuick
import "../core"
import "../../ui" as Base
import "../../kit" as Kit

Kit.LoginCard {
    id: card

    qrSize: Theme.dp(link ? 200 : 282)
    height: Math.max(qr.active || shot.visible ? qrSize + Theme.dp(48) : 0, lines.height + Theme.dp(60))

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(6)
        color: Theme.card
        border.width: 1
        border.color: Theme.hairline
    }

    Image {
        id: shot
        objectName: "addonPicture"
        x: Theme.dp(24)
        y: Theme.dp(24)
        width: card.pictureWidth(x)
        height: card.qrSize
        visible: card.picture !== ""
        source: card.picture
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        sourceSize.height: 512
    }

    Loader {
        id: qr
        x: shot.visible ? shot.x + shot.width + Theme.dp(24) : Theme.dp(24)
        y: Theme.dp(24)
        width: card.qrSize
        height: width
        active: card.coded
        sourceComponent: Base.QrCode {
            matrix: card.link ? api.screens.links.matrix(card.url) : card.login.matrix
            Accessible.role: Accessible.Graphic
            Accessible.name: card.link ? "QR code of the source link" : "QR code of the sign-in link"
        }
    }

    Column {
        id: lines
        x: qr.active ? qr.x + qr.width + Theme.dp(30) : shot.visible ? shot.x + shot.width + Theme.dp(30) : Theme.dp(30)
        y: Theme.dp(30)
        width: parent.width - x - Theme.dp(30)
        spacing: Theme.dp(14)

        Label {
            width: parent.width
            objectName: "scanLine"
            visible: card.scans
            text: card.scanText
            wrapMode: Text.WordWrap
            lineHeight: 1.15
        }

        Label {
            width: parent.width
            visible: !card.link
            text: card.url
            color: Theme.accent
            wrapMode: Text.WrapAnywhere
            lineHeight: 1.15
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
            lineHeight: 1.15
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }
}
