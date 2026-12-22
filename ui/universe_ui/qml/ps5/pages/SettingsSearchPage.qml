import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

// Settings › Search, as the console's search screen: the field across the top, the keyboard under it at the left,
// the hits beside it; leaving the keyboard gives the hits the whole width. A hit opens its page.
Kit.SettingsSearchPage {
    id: page

    panel: panel
    rows: rows
    readonly property bool strip: true

    Backdrop {
        anchors.fill: parent
    }

    Label {
        x: Theme.dp(Theme.edge)
        y: Theme.dp(65) - height / 2
        text: "Settings"
        bold: true
        font.pixelSize: Theme.sp(Theme.fontTitle)
    }

    Rectangle {
        id: field

        x: Theme.dp(Theme.edge)
        y: Theme.dp(118)
        width: parent.width - x - Theme.dp(Theme.columnRight)
        height: Theme.dp(70)
        color: Qt.rgba(0, 0, 0, page.typing ? 0.42 : 0.28)

        Glyph {
            id: lens
            x: Theme.dp(22)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(30)
            height: width
            kind: "search"
        }

        Label {
            id: queryText
            x: lens.x + lens.width + Theme.dp(16)
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x - count.width - Theme.dp(60)
            text: page.search.query
            elide: Text.ElideLeft
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            bold: true
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }

        Label {
            x: queryText.x
            anchors.verticalCenter: parent.verticalCenter
            visible: page.search.query === ""
            text: page.placeholder
            color: Theme.textMuted
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }

        Rectangle {
            x: queryText.x + Math.min(queryText.implicitWidth, queryText.width) + Theme.dp(2)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(2)
            height: Theme.dp(38)
            color: Theme.text
            visible: page.typing && caret.on
        }

        Label {
            id: count
            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(22)
            anchors.verticalCenter: parent.verticalCenter
            visible: !page.blank
            text: page.counted
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Theme.dp(2)
            color: page.typing ? Theme.text : Theme.hairline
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

    KeyPanel {
        id: panel

        x: page.typing ? field.x : field.x - Theme.dp(60)
        y: field.y + field.height + Theme.dp(24)
        opacity: page.typing ? 1.0 : 0.0
        visible: opacity > 0.01
        enabled: page.typing
        cursorShown: page.typing && panel.activeFocus
        focus: true

        Behavior on x {
            NumberAnimation {
                duration: Theme.durPage
                easing.type: Easing.OutCubic
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durChrome
            }
        }

        onTyped: function (value) {
            page.search.query += value;
        }
        onBackspaced: page.search.query = page.search.query.slice(0, -1)
        onAccepted: page.toRows()
        onEscapedUp: page.shell.play("edge")

        Keys.onLeftPressed: panel.move(0, -1)
        // Right past the last key reaches the hits beside the keyboard.
        Keys.onRightPressed: {
            if (panel.colIndex >= panel.rows[panel.rowIndex].length - 1)
                page.toRows();
            else
                panel.move(0, 1);
        }
        Keys.onUpPressed: panel.move(-1, 0)
        Keys.onDownPressed: panel.move(1, 0)

        Keys.onPressed: function (event) {
            page.panelKey(event);
        }
    }

    readonly property real besideKeys: panel.width + Theme.dp(56)

    Label {
        x: rows.x
        y: rows.y + Theme.dp(12)
        width: rows.width
        visible: text !== ""
        text: page.about
        color: Theme.textSecondary
        wrapMode: Text.WordWrap
        lineHeight: 1.25
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    SettingsRows {
        id: rows

        shell: page.shell
        x: field.x + (page.typing ? page.besideKeys : 0)
        y: field.y + field.height + Theme.dp(34)
        width: field.width - (page.typing ? page.besideKeys : 0) - Theme.dp(16)
        height: parent.height - y - Theme.dp(96)
        model: page.content
        visible: page.search.count > 0
        opacity: page.typing ? 0.72 : 1.0

        Behavior on x {
            NumberAnimation {
                duration: Theme.durPage
                easing.type: Easing.OutCubic
            }
        }
        Behavior on width {
            NumberAnimation {
                duration: Theme.durPage
                easing.type: Easing.OutCubic
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durChrome
            }
        }

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedLeft: {
            page.typing = true;
            panel.forceActiveFocus();
        }
        onEscapedDown: page.shell.play("edge")
        onPointed: page.typing = false

        Keys.onPressed: function (event) {
            page.rowsKey(event);
        }
    }
}
