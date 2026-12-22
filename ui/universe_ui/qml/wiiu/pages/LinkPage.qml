import QtQuick
import "../core"
import "../ui"
import "../../ui" as Base

FocusScope {
    id: page

    objectName: "linkPage"
    property var shell: null
    property var args: ({})
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var site: args && args.site ? args.site : ({})

    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        }
    ]

    signal closeRequested

    focus: true

    PageHeader {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        title: "Search on " + (page.site.label || "")
        subtitle: page.game ? page.game.title : ""
    }

    Base.QrCode {
        id: qr

        objectName: "linkQr"
        x: Theme.dp(160)
        y: Theme.dp(300)
        width: Theme.dp(340)
        height: width
        matrix: api.screens.links.matrix(page.site.url || "")
        Accessible.role: Accessible.Graphic
        Accessible.name: "QR code of the search link"
    }

    Column {
        x: qr.x + qr.width + Theme.dp(60)
        y: qr.y
        width: parent.width - x - Theme.dp(160)
        spacing: Theme.dp(20)

        Label {
            width: parent.width
            text: "There is no browser here. Scan this with your phone to search on " + (page.site.label || "") + "."
            wrapMode: Text.WordWrap
            lineHeight: 1.25
        }

        Label {
            objectName: "linkUrl"
            width: parent.width
            text: page.site.url || ""
            color: Theme.textSecondary
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 4
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }
    }
}
