import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

FocusScope {
    id: list

    // [{ id, label, detail, group, groupLabel, changed }]: a hairline rules between groups, a `groupLabel` names the group over its first
    // entry; `changed` marks an entry holding a value set on this page.
    property var sections: []
    property int index: 0
    property var iconKinds: ({})
    readonly property bool cursorShown: activeFocus

    signal activated(int index)
    signal escapedRight
    signal pointed

    // A row holds a label of two lines and a detail line at the largest text, so rows and group labels grow with the text size.
    readonly property real grown: Math.max(1, Theme.textScale)
    readonly property real rowHeight: grown > 1 ? Theme.dp(78) * grown + Theme.sp(Theme.fontBody) : Theme.dp(60)
    readonly property real labelHeight: Theme.dp(34) * grown
    readonly property real room: Theme.dp(Theme.ringRoom)

    function labelled(i) {
        var s = sections[i];
        return s !== undefined && s.groupLabel !== undefined && s.groupLabel !== "" && (i === 0 || sections[i - 1].group !== s.group);
    }

    function yOf(i) {
        var y = 0;
        for (var k = 0; k < i; k++)
            y += rowHeight + (labelled(k) ? labelHeight : 0);
        return y;
    }

    function step(d) {
        var next = Sound.stepped(index, d, sections.length, "tick-side");
        if (next === index)
            return;
        index = next;
        list.activated(index);
    }

    function point(i) {
        Sound.play("tick-side");
        if (i !== index) {
            index = i;
            list.activated(index);
        }
        if (!activeFocus)
            list.pointed();
        forceActiveFocus();
    }

    function stepScreen(d) {
        var next = Sound.paged(index, d, 1, Math.floor(height / rowHeight), sections.length);
        if (next === index)
            return;
        index = next;
        list.activated(index);
    }

    Keys.onUpPressed: step(-1)
    Keys.onDownPressed: step(1)
    Keys.onRightPressed: {
        Sound.play("tick-side");
        list.escapedRight();
    }
    Keys.onLeftPressed: Sound.play("edge")

    Keys.onPressed: function (event) {
        var screen = api.keys.isScreenUp(event) ? -1 : api.keys.isScreenDown(event) ? 1 : 0;
        if (screen) {
            event.accepted = true;
            stepScreen(screen);
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            Sound.play("ok");
            list.activated(index);
            list.escapedRight();
        }
    }

    onIndexChanged: view.scrollToCurrent()

    ListView {
        id: view

        anchors.fill: parent
        anchors.leftMargin: -list.room
        anchors.rightMargin: -list.room
        model: list.sections
        interactive: false
        clip: true
        currentIndex: list.index
        highlightFollowsCurrentItem: false
        header: Item {
            height: list.room
        }
        footer: Item {
            height: list.room
        }

        function scrollToCurrent() {
            var top = list.yOf(list.index), bottom = top + list.rowHeight + (list.labelled(list.index) ? list.labelHeight : 0) + list.room * 2;
            Theme.reveal(view, top, bottom, height);
        }

        Behavior on contentY {
            id: scrollEase
            Ease {}
        }

        delegate: Item {
            readonly property bool labelled: list.labelled(index)

            width: view.width
            height: list.rowHeight + (labelled ? list.labelHeight : 0)

            Label {
                // A group's name is shown whole or not at all, never cut by the list's edge.
                x: list.room + Theme.dp(34)
                y: Theme.dp(14) * list.grown
                visible: labelled && parent.y + y >= view.contentY && parent.y + y + height <= view.contentY + view.height
                text: (modelData.groupLabel || "").toUpperCase()
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontTiny)
                font.letterSpacing: Theme.dp(2)
            }

            Item {
                id: line

                readonly property bool focused: list.cursorShown && index === list.index
                readonly property bool open: index === list.index
                readonly property bool ruled: index > 0 && modelData.group !== undefined && list.sections[index - 1].group !== modelData.group

                x: list.room
                y: labelled ? list.labelHeight : 0
                width: parent.width - list.room * 2
                height: list.rowHeight

                Hairline {
                    anchors.bottom: undefined
                    anchors.top: parent.top
                    anchors.topMargin: labelled ? Theme.dp(6) - list.labelHeight : 0
                    anchors.leftMargin: Theme.dp(34)
                    anchors.rightMargin: Theme.dp(34)
                    visible: line.ruled
                }

                // The section open keeps a grey band once the cursor is in its rows.
                Rectangle {
                    anchors.fill: parent
                    color: Theme.focusFill
                    visible: line.open && !line.focused
                }

                FocusPill {
                    anchors.fill: parent
                    focused: line.focused
                }

                Rectangle {
                    id: changedDot
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.dp(30)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(14)
                    height: width
                    radius: width / 2
                    visible: modelData.changed === true
                    color: Theme.accent
                }

                Icon {
                    id: mark
                    x: Theme.dp(44)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(26)
                    height: width
                    visible: kind !== ""
                    kind: list.iconKinds[modelData.id] || ""
                    tint: line.open ? Theme.text : Theme.textSecondary
                }

                Column {
                    // The console nudges the focused name to the right.
                    property real nudge: line.focused ? Theme.dp(3) : 0

                    Behavior on nudge {
                        Ease {}
                    }

                    x: (mark.visible ? mark.x + mark.width + Theme.dp(24) : Theme.dp(44)) + nudge
                    anchors.verticalCenter: parent.verticalCenter
                    width: (changedDot.visible ? changedDot.x - Theme.dp(12) : parent.width - Theme.dp(24)) - x
                    spacing: Theme.dp(2)

                    Label {
                        objectName: "sectionLabel"
                        width: parent.width
                        text: modelData.label
                        color: line.open ? Theme.text : Theme.textSecondary
                        font.pixelSize: Theme.sp(22)
                        wrapMode: Text.WordWrap
                        maximumLineCount: list.grown === 1 && detail.visible ? 1 : 2
                        lineHeight: 1.15
                        elide: Text.ElideRight
                    }

                    Label {
                        id: detail
                        objectName: "sectionDetail"
                        width: parent.width
                        visible: modelData.detail !== undefined && modelData.detail !== ""
                        text: modelData.detail || ""
                        color: Theme.textSecondary
                        wrapMode: Text.WordWrap
                        maximumLineCount: list.grown > 1 ? 2 : 1
                        lineHeight: 1.15
                        elide: Text.ElideRight
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                    }
                }

                Kit.Touch {
                    current: line.focused
                    onPicked: list.point(index)
                }
            }
        }
    }

    Kit.Swipe {
        flickable: view
        ease: scrollEase
    }
}
