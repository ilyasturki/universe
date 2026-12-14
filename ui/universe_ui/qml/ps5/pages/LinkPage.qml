import QtQuick
import "../core"
import "../ui"
import "../../ui" as Base

FocusScope {
    id: page

    objectName: "linkPage"
    property var shell: null
    property var args: ({})
    readonly property var hints: []
    readonly property bool strip: false
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var site: args && args.site ? args.site : ({})

    signal closeRequested

    focus: true

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
        title: page.game ? page.game.title : ""
        trailing: "Search on " + (page.site.label || "")
    }

    Base.QrCode {
        id: qr

        objectName: "linkQr"
        x: Theme.dp(Theme.edge)
        y: header.height + Theme.dp(30)
        width: Theme.dp(340)
        height: width
        matrix: api.screens.links.matrix(page.site.url || "")
        Accessible.role: Accessible.Graphic
        Accessible.name: "QR code of the search link"
    }

    Column {
        x: qr.x + qr.width + Theme.dp(60)
        y: qr.y
        width: parent.width - x - Theme.dp(Theme.edge)
        spacing: Theme.dp(20)

        Label {
            width: parent.width
            text: "There is no browser here. Scan this with your phone to search on " + (page.site.label || "") + "."
            wrapMode: Text.WordWrap
        }

        Label {
            objectName: "linkUrl"
            width: parent.width
            text: page.site.url || ""
            color: Theme.textSecondary
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 4
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }
}
