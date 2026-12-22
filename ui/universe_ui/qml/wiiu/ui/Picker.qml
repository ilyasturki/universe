import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Modal {
    id: picker

    property string title: ""
    property var choices: []
    property var acts: []
    // One file per choice (a runner's logo), drawn before its label; empty entries draw nothing.
    property var icons: []
    property int index: 0
    property int current: -1
    // The row (a rect in the picker's space) the values open beside, as a popover; null: a centred card
    property var anchor: null
    readonly property bool anchored: anchor !== null
    // No value to show chosen: the choices are actions, each a raised button as in the console's dialogs.
    readonly property bool actions: !anchored && current < 0
    readonly property bool hasIcons: icons.some(function (i) {
        return i !== undefined && i !== "";
    })

    // Y picks for all the games a game's setting reaches (`alt` says so); A keeps the pick to the game.
    property string alt: ""

    readonly property var hints: (alt !== "" ? [
            {
                glyph: "Y",
                label: alt
            }
        ] : []).concat([
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: alt !== "" ? "This game" : "OK"
        }
    ])
    readonly property real rowHeight: anchored ? Theme.dp(94) : actions ? Theme.dp(132) : Theme.dp(100)
    readonly property real inset: anchored ? Theme.dp(18) : Theme.dp(40)
    readonly property real pad: Theme.dp(22)
    readonly property real room: Theme.dp(Theme.ringRoom)
    readonly property int shownRows: Math.min(actions ? 5 : 7, Math.max(1, choices.length))

    function show(spec, done) {
        if (!spec.choices || spec.choices.length === 0) {
            Sound.play("edge");
            return;
        }
        scrollEase.enabled = false;
        anchor = spec.anchor || null;
        title = anchored ? "" : spec.title || "";
        // The index before the rows: they are built lit where the cursor is.
        current = spec.index !== undefined ? spec.index : -1;
        index = Math.max(0, Math.min(spec.choices.length - 1, current));
        choices = spec.choices;
        acts = spec.acts || [];
        icons = spec.icons || [];
        alt = spec.alt || "";
        present(done);
        list.contentY = list.originY + Math.max(0, index - shownRows + 1) * rowHeight;
        scrollEase.enabled = true;
    }

    // The index before the rows here too: a shorter list keeps its cursor on its last row.
    function refresh(list) {
        index = Math.max(0, Math.min(list.length - 1, index));
        choices = list;
    }

    pillow: !anchored
    scrimColor: anchored ? "transparent" : Qt.rgba(0, 0, 0, 0.66)
    card.anchors.centerIn: anchored ? undefined : picker
    card.x: anchored ? anchor.x + anchor.width + Theme.dp(14) - card.width : 0
    card.y: anchored ? Math.max(Theme.dp(Theme.headerHeight), Math.min(anchor.y - Theme.dp(12), picker.height - Theme.dp(Theme.hintBarHeight) - card.height - Theme.dp(12))) : 0
    // Over the row's right half, or wider for a choice that would not fit there.
    card.width: anchored ? Math.min(anchor.width + Theme.dp(14), Math.max(anchor.width / 2 + Theme.dp(14), longest.implicitWidth + inset * 2 + Theme.dp(130) + (hasIcons ? Theme.dp(70) : 0))) : Theme.dp(1200)
    card.height: list.height - picker.room * 2 + (anchored ? picker.pad * 2 : heading.height + Theme.dp(120))
    card.radius: anchored ? Theme.dp(22) : Theme.dp(72)
    card.color: anchored ? Theme.cardAnchored : "transparent"

    Keys.onPressed: function (event) {
        event.accepted = true;
        var vertical = event.key === Qt.Key_Up || event.key === Qt.Key_Down;
        if (event.isAutoRepeat && !vertical)
            return;
        if (api.keys.isAccept(event)) {
            Sound.play("select");
            finish(index);
        } else if (api.keys.isFilters(event) && alt !== "") {
            Sound.play("select");
            finish(index, true);
        } else if (api.keys.isCancel(event)) {
            Sound.play("back");
            finish(-1);
        } else if (vertical) {
            index = Sound.stepped(index, event.key === Qt.Key_Up ? -1 : 1, choices.length);
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            Sound.play("edge");
        }
    }

    Repeater {
        model: picker.anchored ? 4 : 0

        Rectangle {
            z: -1
            anchors.fill: parent
            anchors.margins: -Theme.dp(3 + index * 4)
            anchors.topMargin: -Theme.dp(index * 3)
            radius: picker.card.radius + Theme.dp(3 + index * 4)
            color: Theme.layer
        }
    }

    Label {
        id: longest
        visible: false
        text: picker.choices.reduce(function (a, c) {
            return String(c).length > a.length ? String(c) : a;
        }, "")
    }

    Label {
        id: heading
        x: Theme.dp(60)
        y: Theme.dp(40)
        width: parent.width - x * 2
        height: picker.title !== "" ? Theme.dp(80) : 0
        verticalAlignment: Text.AlignVCenter
        visible: picker.title !== ""
        text: picker.title
        color: Theme.textSecondary
        horizontalAlignment: Text.AlignHCenter
        font.pixelSize: Theme.sp(Theme.fontSmall)
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
    }

    ListView {
        id: list
        objectName: "choices"

        x: picker.inset - picker.room
        y: picker.anchored ? picker.pad - picker.room : heading.y + heading.height + Theme.dp(10) - picker.room
        width: parent.width - picker.inset * 2 + picker.room * 2
        height: picker.rowHeight * picker.shownRows + picker.room * 2
        model: picker.choices
        currentIndex: picker.index
        interactive: false
        clip: true
        highlightFollowsCurrentItem: false
        // show() places the list itself, once its rows are in.
        onCurrentIndexChanged: if (scrollEase.enabled)
            Theme.reveal(list, currentIndex * picker.rowHeight - picker.room, (currentIndex + 1) * picker.rowHeight + picker.room, height)
        header: Item {
            height: picker.room
        }
        footer: Item {
            height: picker.room
        }

        Behavior on contentY {
            id: scrollEase
            Ease {}
        }

        delegate: Item {
            width: list.width
            height: picker.rowHeight

            Item {
                readonly property bool focused: index === picker.index
                readonly property bool chosen: index === picker.current

                x: picker.room
                width: parent.width - picker.room * 2
                height: picker.rowHeight

                Raised {
                    visible: picker.actions
                    x: Theme.dp(60)
                    y: Theme.dp(10)
                    width: parent.width - 2 * x
                    height: parent.height - 2 * y
                }

                FocusPill {
                    objectName: "menuRow"
                    anchors.fill: parent
                    anchors.leftMargin: picker.actions ? Theme.dp(60) : 0
                    anchors.rightMargin: anchors.leftMargin
                    anchors.topMargin: picker.actions ? Theme.dp(10) : 0
                    anchors.bottomMargin: anchors.topMargin
                    radius: picker.actions ? Theme.dp(34) : Theme.dp(12)
                    color: picker.actions ? "white" : Theme.focusFill
                    focused: parent.focused
                    visible: picker.actions || parent.focused
                }

                Hairline {
                    visible: !picker.anchored && !picker.actions && !parent.focused && index < picker.choices.length - 1
                }

                Image {
                    id: mark
                    x: Theme.dp(30)
                    anchors.verticalCenter: parent.verticalCenter
                    width: picker.hasIcons ? Theme.dp(48) : 0
                    height: Theme.dp(48)
                    source: picker.icons[index] || ""
                    asynchronous: true
                    fillMode: Image.PreserveAspectFit
                    sourceSize.height: 128
                    smooth: true
                    mipmap: true
                    visible: picker.hasIcons
                }

                Label {
                    x: (picker.actions ? Theme.dp(100) : picker.anchored ? Theme.dp(36) : Theme.dp(30)) + (picker.hasIcons ? mark.width + Theme.dp(22) : 0)
                    anchors.verticalCenter: parent.verticalCenter
                    width: picker.actions ? parent.width - x - Theme.dp(100) : parent.width - Theme.dp(120) - (x - Theme.dp(30))
                    horizontalAlignment: picker.actions && !picker.hasIcons ? Text.AlignHCenter : Text.AlignLeft
                    text: modelData
                    color: (picker.anchored ? parent.focused : parent.chosen) ? Theme.accent : Theme.text
                    elide: Text.ElideRight
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: Theme.dp(14)
                }

                Kit.Touch {
                    direct: true
                    onPicked: picker.index = index
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: picker.anchored ? Theme.dp(37) : Theme.dp(30)
                    anchors.verticalCenter: parent.verticalCenter
                    width: picker.anchored ? Theme.dp(46) : Theme.dp(40)
                    height: width
                    radius: width / 2
                    visible: !picker.actions
                    color: parent.chosen ? Theme.chosen : "transparent"
                    border.width: Theme.dp(2)
                    border.color: parent.chosen ? Theme.chosen : Theme.hairline

                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width * 0.33
                        height: width
                        radius: width / 2
                        color: Theme.onArt
                        visible: parent.parent.chosen
                    }
                }
            }
        }
    }

    Kit.Swipe {
        flickable: list
        ease: scrollEase
    }
}
