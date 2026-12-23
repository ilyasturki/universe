import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

// The console's pop-up list: the tile menu beside a tile, the Power panel, a setting's drop-down.
// Items: { label, detail, glyph, check, toggle, danger, gap }; `check` marks the value in force, `toggle` draws a switch.
Modal {
    id: popup

    property string title: ""
    property var items: []
    property int index: 0
    // Where the panel's top left goes, in this item's coordinates; unset, the panel stands right of centre.
    property var at: null
    property real panelWidth: Theme.dp(560)
    // △ picks for all the games a game's setting reaches; the strip then says which button does what.
    property string alt: ""

    readonly property var hints: alt === "" ? [] : [
        {
            glyph: "Y",
            label: alt
        },
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "This Game"
        }
    ]
    readonly property real rowHeight: Theme.dp(72)
    // Index → a detail row's height, reported by the row once its text is laid out.
    property var detailHeights: ({})
    readonly property bool marks: items.some(function (i) {
        return i.check !== undefined;
    })
    readonly property bool glyphs: items.some(function (i) {
        return (i.glyph !== undefined && i.glyph !== "") || (i.icon !== undefined && i.icon !== "");
    })

    carded: false
    scrimOpacity: 0.55

    function show(spec, done) {
        if (!spec.items || spec.items.length === 0) {
            Sound.play("edge");
            return;
        }
        scrollEase.enabled = false;
        title = spec.title || "";
        detailHeights = {};
        // The index before the rows: they are built lit where the cursor is.
        index = Math.max(0, Math.min(spec.items.length - 1, spec.index !== undefined ? spec.index : 0));
        items = spec.items;
        at = spec.at || null;
        panelWidth = spec.width || Theme.dp(560);
        alt = spec.alt || "";
        present(done);
        list.positionViewAtIndex(index, ListView.Contain);
        scrollEase.enabled = true;
    }

    // The index before the rows here too: a shorter list keeps its cursor on its last row.
    function refresh(list) {
        detailHeights = {};
        index = Math.max(0, Math.min(list.length - 1, index));
        items = list;
    }

    function heightOf(i) {
        var item = items[i];
        if (!item || !item.detail)
            return rowHeight;
        return detailHeights[i] !== undefined ? detailHeights[i] : rowHeight + Theme.dp(40);
    }

    function measured(i, h) {
        if (detailHeights[i] === h)
            return;
        var next = Object.assign({}, detailHeights);
        next[i] = h;
        detailHeights = next;
    }

    Keys.onPressed: function (event) {
        event.accepted = true;
        if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            index = Sound.stepped(index, event.key === Qt.Key_Up ? -1 : 1, items.length);
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            Sound.play(items[index] && items[index].toggle !== undefined ? "select" : "ok");
            finish(index);
        } else if (api.keys.isFilters(event) && alt !== "") {
            Sound.play("ok");
            finish(index, true);
        } else if (api.keys.isCancel(event) || api.keys.isMenu(event)) {
            Sound.play("back");
            api.keys.dropHold();
            finish(-1);
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            Sound.play("edge");
        }
    }

    Kit.Block {
        onTapped: if (popup.open)
            api.keys.press("Cancel")
    }

    Rectangle {
        id: panel

        readonly property real listHeight: {
            var h = 0;
            for (var i = 0; i < popup.items.length; i++)
                h += popup.heightOf(i) + (popup.items[i].gap ? Theme.dp(18) : 0);
            return Math.min(h, popup.height - Theme.dp(240));
        }

        width: popup.panelWidth
        height: heading.height + panel.listHeight + Theme.dp(20)
        x: popup.at ? Math.max(Theme.dp(40), Math.min(popup.at.x, popup.width - width - Theme.dp(40))) : popup.width - width - Theme.dp(88)
        y: popup.at ? Math.max(Theme.dp(40), Math.min(popup.at.y, popup.height - height - Theme.dp(40))) : (popup.height - height) / 2 + Theme.dp(40)
        radius: Theme.dp(Theme.radiusCard)
        color: Qt.rgba(0.1, 0.11, 0.14, 1.0)
        border.width: 1
        border.color: Theme.glassEdge
        opacity: popup.open ? 1.0 : 0.0
        scale: popup.open ? 1.0 : 0.98
        transformOrigin: Item.TopLeft
        enabled: popup.open

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durChrome
                easing.type: Easing.OutCubic
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.durChrome
                easing.type: Easing.OutCubic
            }
        }

        Kit.Block {}

        Item {
            id: heading
            width: parent.width
            height: popup.title !== "" ? Math.max(Theme.dp(78), titleText.height + Theme.dp(28)) : Theme.dp(10)

            Label {
                id: titleText
                x: Theme.dp(26)
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x * 2
                visible: popup.title !== ""
                text: popup.title
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }
        }

        ListView {
            id: list

            y: heading.height
            width: parent.width
            height: panel.listHeight
            model: popup.items
            currentIndex: popup.index
            interactive: false
            clip: true
            highlightFollowsCurrentItem: false

            // show() places the list itself, once its rows are in.
            onCurrentIndexChanged: {
                if (!scrollEase.enabled)
                    return;
                var row = itemAtIndex(currentIndex);
                if (row)
                    Theme.reveal(list, row.y, row.y + row.height, height);
                else
                    positionViewAtIndex(currentIndex, ListView.Contain);
            }

            Behavior on contentY {
                id: scrollEase
                NumberAnimation {
                    duration: Theme.durScroll
                    easing.type: Easing.OutCubic
                }
            }

            delegate: Item {
                id: row

                readonly property bool focused: popup.open && index === popup.index
                readonly property var item: modelData

                width: list.width
                height: popup.heightOf(index) + (item.gap ? Theme.dp(18) : 0)

                Rectangle {
                    visible: row.item.gap === true
                    x: Theme.dp(26)
                    y: Theme.dp(8)
                    width: parent.width - Theme.dp(52)
                    height: 1
                    color: Theme.hairline
                }

                Item {
                    id: body
                    y: row.item.gap ? Theme.dp(18) : 0
                    width: parent.width
                    height: popup.heightOf(index)

                    Rectangle {
                        objectName: "menuRow"
                        anchors.fill: parent
                        anchors.leftMargin: Theme.dp(4)
                        anchors.rightMargin: Theme.dp(4)
                        radius: Theme.dp(Theme.radiusRow)
                        color: row.focused ? Theme.focusFill : "transparent"
                        border.width: row.focused ? Theme.dp(Theme.ringLine) : 0
                        border.color: Theme.ringSoft

                        Behavior on color {
                            ColorAnimation {
                                duration: Theme.durFocus
                            }
                        }
                    }

                    Item {
                        id: mark
                        x: Theme.dp(28)
                        y: row.item.detail ? Theme.dp(22) : (parent.height - height) / 2
                        width: Theme.dp(popup.glyphs ? 38 : 26)
                        height: width
                        visible: popup.glyphs || popup.marks

                        Glyph {
                            anchors.fill: parent
                            visible: !logo.visible
                            kind: row.item.check === true ? "check" : row.item.glyph || ""
                            tint: row.item.danger ? Theme.danger : Theme.text
                        }

                        // A runner's logo, a file URL.
                        Image {
                            id: logo
                            anchors.fill: parent
                            visible: row.item.icon !== undefined && row.item.icon !== "" && row.item.check !== true
                            source: visible ? row.item.icon : ""
                            asynchronous: true
                            fillMode: Image.PreserveAspectFit
                            sourceSize.height: 128
                            mipmap: true
                        }
                    }

                    Column {
                        x: mark.visible ? mark.x + mark.width + Theme.dp(22) : Theme.dp(30)
                        y: row.item.detail ? Theme.dp(20) : (parent.height - height) / 2
                        width: parent.width - x - (toggle.visible ? toggle.width + Theme.dp(52) : Theme.dp(30))
                        spacing: Theme.dp(8)

                        function report() {
                            if (row.item.detail)
                                popup.measured(index, height + Theme.dp(40));
                        }

                        onHeightChanged: report()
                        Component.onCompleted: report()

                        Label {
                            width: parent.width
                            text: row.item.label || ""
                            color: row.item.danger ? Theme.danger : Theme.text
                            elide: Text.ElideRight
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: Theme.dp(14)
                        }

                        Label {
                            width: parent.width
                            visible: row.item.detail !== undefined && row.item.detail !== ""
                            text: row.item.detail || ""
                            color: Theme.textSecondary
                            wrapMode: Text.WordWrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                            lineHeight: 1.2
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }
                    }

                    Toggle {
                        id: toggle
                        visible: row.item.toggle !== undefined
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.dp(26)
                        anchors.verticalCenter: parent.verticalCenter
                        on: row.item.toggle === true
                    }

                    Kit.Touch {
                        direct: true
                        onPicked: popup.index = index
                    }
                }
            }
        }

        Kit.Swipe {
            flickable: list
        }
    }
}
