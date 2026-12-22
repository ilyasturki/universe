import QtQuick
import "../core"

// A source's sign-in link as a QR code, the URL and the flow's status; shown while `api.screens.login` runs for `source`.
Item {
    id: card
    objectName: "loginCard"

    property string source: ""
    // An add-on's { url, picture }, shown in place of the sign-in.
    property var link: null
    readonly property string url: link ? link.url : login.url
    readonly property string picture: link ? link.picture : ""
    property real qrSize: Theme.dp(link ? 220 : 300)
    readonly property var login: api.screens.login

    height: Math.max(Theme.dp(74), head.height) + body.height + Theme.dp(8) * 2 + 2
    visible: link ? url !== "" || picture !== "" : source !== "" && login.source === source && (login.url !== "" || login.status !== "")

    Accessible.role: Accessible.Pane
    Accessible.name: card.link ? (card.url !== "" ? "Source link" : "Picture") : "Sign-in link"
    Accessible.description: [card.link ? "" : card.login.status, card.url].filter(Boolean).join(". ")

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(24)
        color: Qt.rgba(1, 1, 1, 0.04)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.10)
    }

    Text {
        id: head
        textFormat: Text.PlainText
        x: Theme.dp(8) + 1 + Theme.dp(18)
        y: Theme.dp(8) + 1
        height: Theme.dp(74)
        verticalAlignment: Text.AlignVCenter
        text: !card.link ? "Sign-in link" : card.url !== "" ? "Source" : "Picture"
        color: Theme.text
        font.family: Theme.sans
        font.weight: Font.Bold
        font.pixelSize: Theme.sp(27)
    }

    Row {
        id: body

        x: Theme.dp(8) + 1 + Theme.dp(16)
        y: head.y + head.height
        width: parent.width - x * 2
        height: Math.max(qr.visible ? qr.height : 0, shot.visible ? shot.height : 0, text.height) + Theme.dp(36)
        spacing: Theme.dp(28)

        Image {
            id: shot
            objectName: "addonPicture"
            y: Theme.dp(18)
            height: card.qrSize
            width: visible ? Math.min(Math.round(height * 16 / 9), body.width - (qr.visible ? qr.width + body.spacing : 0)) : 0
            visible: card.picture !== ""
            source: card.picture
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            sourceSize.height: 512
        }

        QrCode {
            id: qr
            y: Theme.dp(18)
            width: card.qrSize
            height: width
            matrix: card.link ? (card.url !== "" ? api.screens.links.matrix(card.url) : []) : card.login.matrix
            Accessible.role: Accessible.Graphic
            Accessible.name: card.link ? "QR code of the source link" : "QR code of the sign-in link"
            visible: card.url !== ""
        }

        Column {
            id: text
            y: Theme.dp(18)
            width: parent.width - (qr.visible ? qr.width + parent.spacing : 0) - (shot.visible ? shot.width + parent.spacing : 0)
            spacing: Theme.dp(14)

            Text {
                textFormat: Text.PlainText
                width: parent.width
                objectName: "scanLine"
                visible: card.url !== "" || !card.link
                text: card.link ? "Scan to read its source on your phone" : "Scan to sign in on your phone"
                lineHeight: 1.2
                wrapMode: Text.WordWrap
                color: Theme.text
                font.family: Theme.sans
                font.weight: Font.Medium
                font.pixelSize: Theme.sp(22)
            }

            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: !card.link
                text: card.url
                color: Theme.textSecondary
                font.family: Theme.sans
                font.pixelSize: Theme.sp(18)
                lineHeight: 1.3
                wrapMode: Text.WrapAnywhere
                maximumLineCount: 5
                elide: Text.ElideRight
            }

            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: !card.link
                text: card.login.status
                color: Theme.textMuted
                font.family: Theme.sans
                font.pixelSize: Theme.sp(20)
                lineHeight: 1.2
                wrapMode: Text.WordWrap
            }
        }
    }
}
