import QtQuick
import "../core"
import "../../ui" as Base

// A source's sign-in link as a QR code, the URL and the flow's status; shown while `api.screens.login` runs for `source`.
Item {
    id: card

    property string source: ""
    property real qrSize: Theme.dp(282)
    readonly property var login: api.screens.login

    height: Math.max(qrSize + Theme.dp(48), lines.height + Theme.dp(60))
    visible: source !== "" && login.source === source && (login.url !== "" || login.status !== "")

    Accessible.role: Accessible.Pane
    Accessible.name: "Sign-in link"
    Accessible.description: [card.login.status, card.login.url].filter(Boolean).join(". ")

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(6)
        color: Theme.card
        border.width: 1
        border.color: Theme.hairline
    }

    Loader {
        id: qr
        x: Theme.dp(24)
        y: Theme.dp(24)
        width: card.qrSize
        height: width
        active: card.login.url !== ""
        sourceComponent: Base.QrCode {
            matrix: card.login.matrix
            Accessible.role: Accessible.Graphic
            Accessible.name: "QR code of the sign-in link"
        }
    }

    Column {
        id: lines
        x: qr.active ? qr.x + qr.width + Theme.dp(30) : Theme.dp(30)
        y: Theme.dp(30)
        width: parent.width - x - Theme.dp(30)
        spacing: Theme.dp(14)

        Label {
            width: parent.width
            text: "Scan to sign in on your phone"
            wrapMode: Text.WordWrap
            lineHeight: 1.15
        }

        Label {
            width: parent.width
            text: card.login.url
            color: Theme.accent
            wrapMode: Text.WrapAnywhere
            lineHeight: 1.15
            maximumLineCount: 4
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }

        Label {
            width: parent.width
            text: card.login.status
            color: Theme.textSecondary
            wrapMode: Text.WordWrap
            lineHeight: 1.15
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }
}
