import QtQuick
import "../core"
import "../ui"

FocusScope {
    id: page

    objectName: "linkPage"
    focus: true

    property var args: ({})
    readonly property var game: args.game || null
    readonly property var site: args.site || ({})

    signal closeRequested

    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        }
    ]

    readonly property real sideMargin: Theme.dp(90)

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        event.accepted = true;
        if (api.keys.isCancel(event))
            page.closeRequested();
    }

    GameBackdrop {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
    }

    GameHeader {
        id: header

        anchors.top: parent.top
        anchors.topMargin: Theme.dp(36)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: page.sideMargin
        anchors.rightMargin: page.sideMargin
        game: page.game
        label: "SEARCH ON " + String(page.site.label || "").toUpperCase()
    }

    QrCode {
        id: qr

        objectName: "linkQr"
        anchors.left: parent.left
        anchors.leftMargin: page.sideMargin
        anchors.top: header.bottom
        anchors.topMargin: Theme.dp(40)
        width: Theme.dp(340)
        height: width
        matrix: api.screens.links.matrix(page.site.url || "")
        Accessible.role: Accessible.Graphic
        Accessible.name: "QR code of the search link"
    }

    Column {
        anchors.left: qr.right
        anchors.leftMargin: Theme.dp(48)
        anchors.right: parent.right
        anchors.rightMargin: page.sideMargin
        anchors.verticalCenter: qr.verticalCenter
        spacing: Theme.dp(16)

        Text {
            width: parent.width
            text: "No browser here. Scan this with your phone to search on " + (page.site.label || "") + "."
            color: Theme.text
            lineHeight: 1.2
            wrapMode: Text.WordWrap
            font.family: Theme.sans
            font.pixelSize: Theme.sp(26)
        }

        Text {
            objectName: "linkUrl"
            width: parent.width
            text: page.site.url || ""
            color: Theme.textSecondary
            lineHeight: 1.2
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 4
            elide: Text.ElideRight
            font.family: Theme.sans
            font.pixelSize: Theme.sp(18)
        }
    }

    HintBar {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        sideMargin: page.sideMargin
        hints: page.hints
    }
}
