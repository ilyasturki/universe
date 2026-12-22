import QtQuick
import "../core"
import "../../ui" as Base

// A source's sign-in link as a QR code, the URL and the flow's status, right of the column.
Column {
    id: card

    property string source: ""
    readonly property var login: api.screens.login

    spacing: Theme.dp(16)
    visible: source !== "" && login.source === source && (login.url !== "" || login.status !== "")

    Label {
        width: parent.width
        text: "Scan to sign in on your phone"
        wrapMode: Text.WordWrap
    }

    Rectangle {
        width: Theme.dp(300)
        height: width
        color: "#ffffff"
        visible: card.login.url !== ""

        Loader {
            anchors.fill: parent
            anchors.margins: Theme.dp(16)
            active: card.login.url !== ""
            sourceComponent: Base.QrCode {
                matrix: card.login.matrix
            }
        }
    }

    Label {
        width: parent.width
        text: card.login.url
        color: Theme.textSecondary
        wrapMode: Text.WrapAnywhere
        maximumLineCount: 4
        font.pixelSize: Theme.sp(Theme.fontTiny)
    }

    Label {
        width: parent.width
        text: card.login.status
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }
}
