import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

// A runner's, a module's or a source's settings, on the console's two columns: its cards left, their rows right.
Kit.FormPage {
    id: page

    list: list
    rows: rows
    readonly property bool strip: true

    Backdrop {
        anchors.fill: parent
    }

    Label {
        x: Theme.dp(98)
        y: Math.min(Theme.dp(40), Theme.dp(72) - height)
        text: page.kind.toUpperCase()
        color: Theme.textMuted
        font.letterSpacing: Theme.dp(2)
        font.pixelSize: Theme.sp(Theme.fontTiny)
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        title: page.info.name || ""
    }

    SectionList {
        id: list

        x: Theme.dp(172)
        y: header.height + Theme.dp(10)
        width: Theme.dp(430)
        height: parent.height - y - Theme.dp(96)
        sections: page.sections
        focus: page.zone === "list"

        onActivated: function (i) {
            page.section = i;
        }
        onPointed: page.zone = "list"
        onEscapedRight: page.toRows()
    }

    Column {
        id: about

        x: rows.x
        y: header.height + Theme.dp(24)
        width: rows.width
        spacing: Theme.dp(8)

        Label {
            id: metaLine
            width: parent.width
            visible: text !== ""
            text: (page.info.meta || "") + (page.info.warning ? (page.info.meta ? " · " : "") + "<font color=\"" + Theme.danger + "\">" + page.info.warning + "</font>" : "")
            textFormat: Text.StyledText
            color: Theme.textSecondary
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            id: description
            width: parent.width
            visible: text !== ""
            text: page.info.description || ""
            color: Theme.textMuted
            wrapMode: Text.WordWrap
            maximumLineCount: 3
            elide: Text.ElideRight
            lineHeight: 1.2
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    // The rows start under the form's own lines, when it has any.
    readonly property real rowsTop: about.y + (metaLine.visible || description.visible ? about.height + Theme.dp(28) : 0)
    readonly property real floor: parent.height - Theme.dp(96) - (qrCard.visible ? qrCard.height + Theme.dp(24) : 0)

    SettingsRows {
        id: rows

        shell: page.shell
        x: Theme.dp(672)
        y: page.rowsTop
        width: parent.width - x - Theme.dp(Theme.columnRight + 16)
        height: page.floor - y
        model: page.content
        focus: page.zone === "rows"

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedDown: page.shell.play("edge")
        onPointed: page.zone = "rows"
        onEscapedLeft: page.toList()
    }

    SettingsLoginCard {
        id: qrCard

        x: rows.x
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(96)
        width: rows.width
        source: page.source ? page.args.source : ""
        link: page.addon && page.info.name !== undefined ? {
            url: page.info.link || "",
            picture: page.info.picture || ""
        } : null
    }
}
