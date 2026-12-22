import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

// Settings › Search: the query line, the ranked hits, the keyboard under them while typing; a hit opens its page.
Kit.SettingsSearchPage {
    id: page

    panel: panel
    rows: rows

    PageHeader {
        id: header
        tone: Theme.barGrey
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        icon: "search"
        title: "Search"
        subtitle: "System Settings"
    }

    Item {
        id: field

        x: Theme.dp(120)
        y: header.height + Theme.dp(24)
        width: parent.width - x * 2
        height: Theme.dp(96)

        Label {
            id: queryText
            x: Theme.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - Theme.dp(240)
            text: page.search.query
            elide: Text.ElideLeft
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            font.pixelSize: Theme.sp(40)
        }

        Label {
            x: Theme.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            visible: page.search.query === ""
            text: page.placeholder
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(40)
        }

        Rectangle {
            x: queryText.x + Math.min(queryText.implicitWidth, queryText.width)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(3)
            height: Theme.dp(48)
            color: Theme.accent
            visible: page.typing && caret.on
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: Theme.dp(3)
            color: page.typing ? Theme.text : Theme.hairline
        }

        Label {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: !page.blank
            text: page.counted
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Timer {
        id: caret
        property bool on: true
        interval: 560
        running: page.typing && page.activeFocus
        repeat: true
        onTriggered: on = !on
    }

    Label {
        x: Theme.dp(120)
        y: field.y + field.height + Theme.dp(40)
        width: parent.width - x * 2
        visible: text !== ""
        text: page.about
        color: Theme.textSecondary
        wrapMode: Text.WordWrap
        lineHeight: 1.3
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    SettingsRows {
        id: rows

        shell: page.shell
        x: Theme.dp(120)
        y: field.y + field.height + Theme.dp(30)
        width: parent.width - x * 2
        height: (page.typing ? panel.y : parent.height - Theme.dp(Theme.hintBarHeight)) - y - Theme.dp(20)
        model: page.content
        visible: page.search.count > 0
        opacity: page.typing ? 0.6 : 1.0

        Behavior on opacity {
            Ease {}
        }

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedLeft: page.shell.play("edge")
        onEscapedDown: page.shell.play("edge")
        onPointed: page.typing = false

        Keys.onPressed: function (event) {
            page.rowsKey(event);
        }
    }

    KeyPanel {
        id: panel

        anchors.left: parent.left
        anchors.right: parent.right
        scale: 0.8
        cursorShown: page.typing && panel.activeFocus
        y: page.typing ? parent.height - Theme.dp(Theme.hintBarHeight) - height : parent.height
        focus: true

        Behavior on y {
            Ease {}
        }

        onTyped: function (value) {
            page.search.query += value;
        }
        onBackspaced: page.search.query = page.search.query.slice(0, -1)
        onAccepted: page.toRows()
        onEscapedUp: page.toRows()

        Keys.onLeftPressed: panel.move(0, -1)
        Keys.onRightPressed: panel.move(0, 1)
        Keys.onUpPressed: panel.move(-1, 0)
        Keys.onDownPressed: panel.move(1, 0)

        Keys.onPressed: function (event) {
            page.panelKey(event);
        }
    }
}
