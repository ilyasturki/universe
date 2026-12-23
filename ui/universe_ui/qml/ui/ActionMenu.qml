import QtQuick
import "../core"
import "../sound"

// Items: MenuRow's plus `action` and `gap`; the row stays lit above the scrim as a live copy. `detail` sits at the row's right (under the label when it would cut it),
// `more` draws a chevron there and lets Right open it, `gap` parts the row from the one above. With no anchor the list sits
// in the middle of the screen, a question: `title` is asked, `note` says more under it.
FocusScope {
    id: menu

    property bool open: false
    property string title: ""
    property string note: ""
    property bool centered: false
    property var items: []
    property int index: 0
    property var done: null
    // A value picked on a game's page: A keeps it to the game, Y (`alt` its label) gives it to all the games it reaches.
    property string alt: ""

    signal dismissed

    readonly property var hints: (alt !== "" ? [
            {
                glyph: "A",
                label: "This game"
            },
            {
                glyph: "Y",
                label: alt
            }
        ] : [
            {
                glyph: "A",
                label: "Select"
            }
        ]).concat([
        {
            glyph: "B",
            label: stack.length > 0 ? "Back" : "Close"
        }
    ])

    // The row's rect in the menu's coordinates, taken once at show().
    property rect row: Qt.rect(0, 0, 0, 0)
    // The row's own scale (a focused button grows): the copy, drawn unscaled, is stretched to match.
    property real zoom: 1
    property real copyMargin: Theme.dp(6)
    property real gap: Theme.dp(28)
    readonly property real gapHeight: Theme.dp(17)
    readonly property bool onRight: row.x + row.width + gap + panel.width <= width - Theme.dp(40)
    property real slide: open ? 0.0 : 1.0

    focus: open
    visible: scrim.opacity > 0.01

    Behavior on slide {
        Ease {}
    }

    // `after(action, all)`: `all` when Y picked it, `alternative` naming what Y does.
    function show(list, anchor, rect, heading, after, start, alternative) {
        if (list.length === 0) {
            Sound.edge();
            return;
        }
        centered = !anchor;
        if (anchor) {
            var p = anchor.mapToItem(menu, rect.x, rect.y);
            var q = anchor.mapToItem(menu, rect.x + rect.width, rect.y + rect.height);
            row = Qt.rect(p.x, p.y, q.x - p.x, q.y - p.y);
            zoom = rect.width > 0 ? row.width / rect.width : 1;
            copy.sourceRect = Qt.rect(rect.x - copyMargin, rect.y - copyMargin, rect.width + copyMargin * 2, rect.height + copyMargin * 2);
        }
        copy.sourceItem = anchor || null;
        // A follow-up shown in place comes in as a list pushed would.
        setList(list, heading, after, start, open ? 1 : 0, 0);
        alt = alternative || "";
        asking = false;
        open = true;
        forceActiveFocus();
    }

    // Keep or do: `done` runs on the second item; the focus goes back to `anchor` either way.
    function confirm(keep, icon, label, title, anchor, rect, done) {
        show([
            {
                icon: "",
                label: keep,
                action: ""
            },
            {
                icon: icon,
                label: label,
                action: "yes",
                danger: true
            }
        ], anchor, rect, title, function (action) {
            if (action === "yes")
                done();
            anchor.forceActiveFocus();
        });
        asking = true;
    }

    // A list over the one showing: B comes back to it, A on a row runs `after` in its place.
    property var stack: []

    function push(list, heading, after) {
        stack = stack.concat([
            {
                items: items,
                title: title,
                done: done,
                index: index,
                scroll: rowsScroll.heading()
            }
        ]);
        setList(list, heading, after, 0, 1, 0);
    }

    function pop() {
        var top = stack[stack.length - 1];
        stack = stack.slice(0, -1);
        setList(top.items, top.title, top.done, top.index, -1, top.scroll);
    }

    // The list showing, read again (an add-on listing that changed): in place, the cursor kept on its index.
    function refresh(list) {
        var kept = {
            alt: alt,
            note: note
        };
        setList(list, title, done, index, 0, rowsScroll.heading());
        alt = kept.alt;
        note = kept.note;
    }

    // The index goes first: the rows are built lit where the cursor is, none lighting up on the way. `from` is the side the
    // rows come in from (1 deeper, -1 back, 0 at once), `scroll` where the list stood.
    function setList(list, heading, after, start, from, scroll) {
        enter(from);
        index = Math.max(0, Math.min(list.length - 1, start || 0));
        items = list;
        title = heading || "";
        note = "";
        done = after || null;
        alt = "";
        shown++;
        rows.forceLayout();
        rowsScroll.place(scroll);
        reveal(true);
    }

    // The rows' way in from one side; the panel eases to its new size meanwhile.
    property real shift: 0

    function enter(from) {
        entrance.stop();
        shift = from;
        if (from !== 0)
            entrance.start();
    }

    NumberAnimation {
        id: entrance
        target: menu
        property: "shift"
        to: 0
        duration: Theme.durQuick
        easing.type: Easing.OutCubic
    }

    function hide() {
        open = false;
        focus = false;
        done = null;
        alt = "";
        stack = [];
    }

    // A question B just closed: holding on does not ask to quit over it.
    property bool asking: false

    function cancel() {
        Sound.cancel();
        if (stack.length > 0) {
            pop();
            return;
        }
        if (asking)
            api.keys.dropHold();
        hide();
        dismissed();
    }

    // A handler may show() a follow-up (a confirmation) in place; the menu closes otherwise.
    property int shown: 0

    function activate(all) {
        var was = shown, after = done;
        if (after)
            after(items[index].action, all === true);
        if (shown === was)
            hide();
    }

    onVisibleChanged: {
        if (!visible)
            copy.sourceItem = null;
    }

    // A list taller than the screen scrolls under the cursor.
    onIndexChanged: Qt.callLater(reveal)

    function reveal(now) {
        var slot = slots.itemAt(index);
        if (slot)
            rowsScroll.reveal(slot.y, slot.y + slot.height, now === true);
    }

    Rectangle {
        id: scrim
        anchors.fill: parent
        color: Qt.rgba(0.02, 0.02, 0.03, 1)
        opacity: menu.open ? 0.62 : 0.0

        Behavior on opacity {
            Ease {}
        }

        // Keeps the mouse off the page beneath; a click outside the panel is B.
        HoverHandler {}
        TapHandler {
            onTapped: if (menu.open)
                api.keys.press("Cancel")
        }
    }

    ShaderEffectSource {
        id: copy
        live: true
        hideSource: false
        x: menu.row.x - menu.copyMargin * menu.zoom
        y: menu.row.y - menu.copyMargin * menu.zoom
        width: menu.row.width + menu.copyMargin * menu.zoom * 2
        height: menu.row.height + menu.copyMargin * menu.zoom * 2
        opacity: menu.open ? 1.0 : 0.0

        Behavior on opacity {
            Ease {}
        }
    }

    Rectangle {
        id: panel

        readonly property real room: menu.height - Theme.dp(80)
        readonly property real fit: Math.min(room, (head.visible ? head.y + head.height : 0) + scroller.anchors.topMargin + scroller.contentHeight + scroller.bottomMargin)

        width: Theme.dp(menu.centered ? 640 : 540)
        height: fit
        // The rows take their new size at once, under the panel's edge while it grows.
        clip: entrance.running
        radius: Theme.dp(24)
        color: "#1b1d24"
        border.width: 1
        border.color: Theme.surfaceBorder
        readonly property real leftX: menu.row.x - menu.gap - width
        // A row too wide for either side (a settings row on a 16:10 screen) has it over its right end, where its value is.
        readonly property real sideX: menu.onRight ? menu.row.x + menu.row.width + menu.gap : leftX >= Theme.dp(40) ? leftX : menu.width - width - Theme.dp(40)

        x: menu.centered ? (menu.width - width) / 2 : sideX + (menu.onRight ? -1 : 1) * menu.slide * Theme.dp(16)
        y: menu.centered ? (menu.height - height) / 2 : Math.max(Theme.dp(40), Math.min(menu.row.y + menu.row.height / 2 - height / 2, menu.height - height - Theme.dp(40)))
        opacity: 1.0 - menu.slide
        scale: 1.0 - menu.slide * 0.04
        transformOrigin: menu.centered ? Item.Center : menu.onRight ? Item.Left : Item.Right

        Behavior on height {
            enabled: entrance.running
            Ease {
                duration: Theme.durQuick
            }
        }

        // The panel's own padding is neither a row nor the scrim.
        HoverHandler {}
        TapHandler {}

        Column {
            id: head

            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: Theme.dp(menu.centered ? 30 : 12)
            anchors.leftMargin: Theme.dp(34)
            anchors.rightMargin: Theme.dp(34)
            spacing: Theme.dp(10)
            visible: menu.title !== ""
            opacity: 1 - Math.abs(menu.shift)
            transform: Translate {
                x: menu.shift * Theme.dp(24)
            }

            Text {
                id: heading
                textFormat: Text.PlainText

                width: parent.width
                topPadding: menu.centered ? 0 : Theme.dp(9)
                bottomPadding: Theme.dp(menu.centered ? 12 : 9)
                text: menu.title
                color: menu.centered ? Theme.text : Theme.textSecondary
                font.family: Theme.sans
                font.weight: menu.centered ? Font.DemiBold : Font.Medium
                font.pixelSize: Theme.sp(menu.centered ? 28 : 21)
                lineHeight: 1.2
                wrapMode: Text.Wrap
                maximumLineCount: menu.centered ? 3 : 2
                elide: Text.ElideRight
            }

            Text {
                id: noteText
                textFormat: Text.PlainText

                readonly property real room: panel.room - Math.min(scroller.contentHeight, panel.room / 2) - scroller.anchors.topMargin - scroller.bottomMargin - head.anchors.topMargin - heading.height - head.spacing - bottomPadding

                width: parent.width
                visible: menu.note !== ""
                bottomPadding: Theme.dp(10)
                text: menu.note
                color: Theme.textSecondary
                font.family: Theme.sans
                font.pixelSize: Theme.sp(21)
                wrapMode: Text.Wrap
                lineHeight: 1.2
                maximumLineCount: Math.max(1, Math.floor(room / noteLine.height))
                elide: Text.ElideRight

                Text {
                    id: noteLine
                    textFormat: Text.PlainText
                    visible: false
                    text: "X"
                    font: noteText.font
                    lineHeight: noteText.lineHeight
                }
            }
        }

        Flickable {
            id: scroller
            objectName: "scroll"

            readonly property real bottomMargin: Theme.dp(12)

            anchors.top: head.visible ? head.bottom : parent.top
            anchors.topMargin: head.visible ? Theme.dp(8) : Theme.dp(12)
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Theme.dp(12)
            anchors.rightMargin: Theme.dp(12)
            height: Math.max(0, Math.min(contentHeight, panel.room - y - bottomMargin))
            contentHeight: rows.height
            interactive: false
            clip: contentHeight > height

            // The panel settles its height after the rows: the cursor's row is placed again once it has.
            onHeightChanged: menu.reveal()
            onContentHeightChanged: menu.reveal()

            Scroller {
                id: rowsScroll
            }

            Column {
                id: rows

                width: parent.width
                spacing: Theme.dp(4)
                opacity: 1 - Math.abs(menu.shift)
                transform: Translate {
                    x: menu.shift * Theme.dp(24)
                }

                Repeater {
                    id: slots

                    model: menu.items

                    Item {
                        id: slot

                        readonly property bool parted: modelData.gap === true

                        width: rows.width
                        height: line.height + (parted ? menu.gapHeight : 0)

                        Rectangle {
                            anchors.top: parent.top
                            anchors.topMargin: (menu.gapHeight - height) / 2
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: Theme.dp(10)
                            anchors.rightMargin: Theme.dp(10)
                            height: 1
                            visible: slot.parted
                            color: Theme.surfaceBorder
                        }

                        MenuRow {
                            id: line
                            objectName: "menuRow"

                            anchors.bottom: parent.bottom
                            width: parent.width
                            item: modelData
                            focused: index === menu.index
                            onPicked: menu.index = index
                        }
                    }
                }
            }
        }
    }

    Keys.onPressed: function (event) {
        event.accepted = true;
        var vertical = event.key === Qt.Key_Up || event.key === Qt.Key_Down;
        if (event.isAutoRepeat && !vertical)
            return;
        if (vertical)
            index = Sound.stepped(index, event.key === Qt.Key_Up ? -1 : 1, items.length);
        else if (api.keys.isFirst(event) || api.keys.isLast(event))
            index = Sound.stepped(index, api.keys.isFirst(event) ? -items.length : items.length, items.length);
        else if (event.key === Qt.Key_Right)
            items[index].more === true ? activate() : Sound.edge();
        else if (event.key === Qt.Key_Left)
            stack.length > 0 ? cancel() : Sound.edge();
        else if (api.keys.isAccept(event))
            activate();
        else if (api.keys.isFilters(event) && alt !== "")
            activate(true);
        else if (api.keys.isCancel(event))
            cancel();
        else if (api.keys.isMenu(event)) {
            stack = [];
            cancel();
        }
    }
}
