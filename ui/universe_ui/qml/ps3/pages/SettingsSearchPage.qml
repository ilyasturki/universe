import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit

Kit.SettingsSearchPage {
    id: page

    panel: panel
    rows: hits

    // 0 typing, 1 in the hits.
    property real drilled: typing ? 0 : 1
    Behavior on drilled {
        NumberAnimation {
            duration: Theme.durSlide
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.slide
        }
    }

    readonly property real typingX: Theme.dp(96) + panel.width + Theme.dp(90)

    function entryOf(r) {
        var picture = r.icon && String(r.icon).indexOf("/") >= 0 ? r.icon : "";
        return {
            title: r.label || "",
            desc: page.typing ? "" : r.detail || "",
            value: page.typing ? "" : r.type === "bool" ? (r.value ? "On" : "Off") : String(r.display !== undefined && r.display !== null ? r.display : ""),
            icon: picture !== "" ? "" : r.icon || (r.kind === "game" || r.kind === "gamerow" || r.kind === "gamekey" ? "pad" : "wrench"),
            picture: picture,
            logo: picture !== ""
        };
    }

    Keys.onPressed: function (event) {
        if (!typing)
            rowsKey(event);
    }

    Item {
        opacity: page.drilled
        anchors.fill: parent

        Trail {
            icon: "search"
        }
    }

    Column {
        x: Theme.dp(96)
        y: Theme.dp(72)
        width: Theme.dp(420)
        spacing: Theme.dp(8)

        Label {
            width: parent.width
            text: "Search Settings"
            font.pixelSize: Theme.sp(Theme.fontRow)
        }

        Label {
            width: parent.width
            visible: !page.blank
            text: page.typing || page.blank ? page.counted : page.counted + "\n“" + page.search.query + "”"
            wrapMode: Text.WordWrap
            maximumLineCount: 4
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Item {
        id: keys

        x: Theme.dp(96) - Theme.dp(120) * page.drilled
        width: panel.width
        height: parent.height
        opacity: 1 - page.drilled
        visible: opacity > 0.01
        enabled: page.typing

        Rectangle {
            id: field

            y: Theme.dp(Theme.itemY) - height / 2
            width: parent.width
            height: Theme.dp(64)
            color: Theme.well
            border.width: Theme.dp(2)
            border.color: Theme.text

            Label {
                id: typed

                x: Theme.dp(20)
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, parent.width - Theme.dp(60))
                text: page.search.query
                elide: Text.ElideLeft
                font.pixelSize: Theme.sp(Theme.fontTitle)
            }

            Label {
                x: Theme.dp(34)
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x - Theme.dp(20)
                visible: page.search.query === ""
                text: page.placeholder
                color: Theme.textMuted
                font.pixelSize: Theme.sp(Theme.fontRow)
            }

            Rectangle {
                x: typed.x + typed.width + Theme.dp(2)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(2)
                height: Theme.dp(36)
                color: Theme.text
                visible: caret.on && page.typing
            }
        }

        KeyPanel {
            id: panel

            y: field.y + field.height + Theme.dp(24)
            focus: true
            cursorShown: page.typing

            onTyped: value => page.search.query += value
            onBackspaced: page.search.query = page.search.query.slice(0, -1)
            onAccepted: page.toRows()
            onEscapedUp: Sound.play("edge")

            Keys.onLeftPressed: panel.move(0, -1)
            Keys.onRightPressed: {
                if (panel.colIndex >= panel.rows[panel.rowIndex].length - 1)
                    page.toRows();
                else
                    panel.move(0, 1);
            }
            Keys.onUpPressed: panel.move(-1, 0)
            Keys.onDownPressed: panel.move(1, 0)
            Keys.onPressed: event => page.panelKey(event)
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
        x: page.typingX
        y: Theme.dp(Theme.itemY) - height / 2
        width: parent.width - x - Theme.dp(96)
        visible: text !== ""
        text: page.about
        color: Theme.textSecondary
        wrapMode: Text.WordWrap
        lineHeight: 1.25
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    XColumn {
        id: hits

        readonly property var currentRow: index >= 0 && index < page.content.length ? page.content[index] : null

        objectName: "settingsRows"
        anchors.fill: parent
        anchorX: page.typingX + Theme.dp(30) + (Theme.dp(565) - page.typingX - Theme.dp(30)) * page.drilled
        aboveY: Theme.dp(330)
        restIcon: 22
        onIcon: 44
        titleGap: 60
        valueRight: width - Theme.dp(120)
        menuKeys: false
        lit: !page.typing
        opacity: page.typing ? 0.75 : 1
        entries: page.content.map(page.entryOf)

        onActivated: i => page.activate(i, page.content[i])
        onEscapedLeft: page.toKeys()
        onEscapedRight: Sound.play("edge")
        onPointed: page.typing = false
    }
}
