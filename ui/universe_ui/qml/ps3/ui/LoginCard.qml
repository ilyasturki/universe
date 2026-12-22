import QtQuick
import "../core"
import "../../ui" as Base

// A source's sign-in link as a QR code, the URL and the flow's status, right of the column.
Column {
    id: card

    property string source: ""
    // An add-on's { url, picture }, shown in place of the sign-in.
    property var link: null
    readonly property var login: api.screens.login
    readonly property string url: link ? link.url : login.url

    spacing: Theme.dp(16)
    visible: link ? url !== "" || link.picture !== "" : source !== "" && login.source === source && (url !== "" || login.status !== "")

    Image {
        objectName: "addonPicture"
        width: parent.width
        height: Math.round(width * 9 / 16)
        visible: card.link !== null && card.link.picture !== ""
        source: card.link ? card.link.picture : ""
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        sourceSize.width: 800
    }

    Label {
        width: parent.width
        visible: card.url !== ""
        text: card.link ? "Scan to read its source on your phone" : "Scan to sign in on your phone"
        wrapMode: Text.WordWrap
    }

    Rectangle {
        width: Theme.dp(card.link ? 220 : 300)
        height: width
        color: "#ffffff"
        visible: card.url !== ""

        Loader {
            anchors.fill: parent
            anchors.margins: Theme.dp(16)
            active: card.url !== ""
            sourceComponent: Base.QrCode {
                matrix: card.link ? api.screens.links.matrix(card.url) : card.login.matrix
            }
        }
    }

    Label {
        width: parent.width
        visible: !card.link
        text: card.url
        color: Theme.textSecondary
        wrapMode: Text.WrapAnywhere
        maximumLineCount: 4
        font.pixelSize: Theme.sp(Theme.fontTiny)
    }

    Label {
        width: parent.width
        visible: !card.link
        text: card.login.status
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }
}
