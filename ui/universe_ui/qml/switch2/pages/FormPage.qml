import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

Kit.FormPage {
    id: page

    paged: false
    list: list
    rows: rows

    PageHeader {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        icon: page.runner ? "play" : "settings"
        title: page.info.name || ""
        subtitle: page.kind
    }

    Label {
        id: metaLine
        x: Theme.dp(130)
        y: header.height + Theme.dp(24)
        width: parent.width - x - Theme.dp(120)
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
        x: Theme.dp(130)
        y: metaLine.y + (metaLine.visible ? metaLine.height + Theme.dp(8) : 0)
        width: parent.width - x - Theme.dp(120)
        visible: text !== ""
        text: page.info.description || ""
        color: Theme.textSecondary
        wrapMode: Text.WordWrap
        maximumLineCount: 3
        lineHeight: 1.15
        elide: Text.ElideRight
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    // The columns start under the head's text lines, when it has any.
    readonly property real textBottom: description.visible ? description.y + description.height : metaLine.visible ? metaLine.y + metaLine.height : header.height
    readonly property real columnsTop: textBottom + Theme.dp(64)
    readonly property real floor: parent.height - Theme.dp(Theme.hintBarHeight) - Theme.dp(20) - (qrCard.visible ? qrCard.height + Theme.dp(20) : 0)

    SectionList {
        id: list

        x: Theme.dp(130)
        y: page.columnsTop - Theme.dp(44)
        width: Theme.dp(470)
        height: page.floor - y
        sections: page.sections
        focus: page.zone === "list"

        onActivated: function (i) {
            page.section = i;
        }
        onPointed: page.zone = "list"
        onEscapedRight: page.toRows()
    }

    Rectangle {
        x: Theme.dp(639)
        y: page.columnsTop - Theme.dp(44)
        width: 1
        height: page.floor - y
        color: Theme.hairline
    }

    SettingsRows {
        id: rows

        shell: page.shell
        x: Theme.dp(705)
        y: page.columnsTop
        width: parent.width - x - Theme.dp(Theme.columnRight)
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

    LoginCard {
        id: qrCard

        x: rows.x
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight) + Theme.dp(20)
        width: rows.width
        source: page.source ? page.args.source : ""
        link: page.addon && page.info.name !== undefined ? {
            url: page.info.link || "",
            picture: page.info.picture || ""
        } : null
    }
}
