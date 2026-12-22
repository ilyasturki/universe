import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

FocusScope {
    id: bar

    property var items: []
    property int index: 0

    signal activated(var item)
    signal escapedUp
    signal pointed

    Accessible.role: Accessible.ToolBar
    Accessible.name: "Home shortcuts"

    readonly property var hints: [
        {
            glyph: "A",
            label: "OK"
        }
    ]
    readonly property real iconSize: Theme.dp(58)
    readonly property real discSize: Theme.dp(96)
    // 123: the Switch's icon pitch; fewer icons shorten the pill, never widen the gap.
    readonly property real pitch: Theme.dp(123)
    // 70 from the pill's end to the first icon's centre
    readonly property real endPad: Theme.dp(70) - iconSize / 2

    width: endPad * 2 + Math.max(0, items.length - 1) * pitch + iconSize
    height: Theme.dp(Theme.barHeight)

    function step(d) {
        index = Sound.stepped(index, d, items.length);
    }

    function point(i) {
        index = i;
        if (!activeFocus)
            bar.pointed();
        forceActiveFocus();
    }

    Keys.onLeftPressed: step(-1)
    Keys.onRightPressed: step(1)
    Keys.onUpPressed: {
        Sound.play("tick");
        bar.escapedUp();
    }
    Keys.onDownPressed: Sound.play("edge")

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            if (items.length > 0) {
                var cue = "icon-" + items[index].icon;
                Sound.play(Sound.poolSizes[cue] ? cue : "ok");
                bar.activated(items[index]);
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Theme.bar
    }

    Repeater {
        model: bar.items

        Item {
            id: cell

            readonly property bool focused: bar.activeFocus && index === bar.index

            Accessible.role: Accessible.Button
            Accessible.name: modelData.label
            Accessible.focusable: true
            Accessible.focused: cell.focused
            Accessible.onPressAction: bar.activated(modelData)

            x: bar.endPad + index * bar.pitch + bar.iconSize / 2 - width / 2
            y: (bar.height - height) / 2
            width: bar.discSize
            height: bar.discSize

            Rectangle {
                id: disc
                anchors.fill: parent
                radius: width / 2
                color: Theme.disc
                opacity: cell.focused ? 1.0 : 0.0
            }

            FocusOutline {
                target: disc
                cornerRadius: disc.radius
                shown: cell.focused
            }

            Glyph {
                anchors.centerIn: parent
                width: bar.iconSize
                height: bar.iconSize
                kind: modelData.icon
                tint: modelData.color || Theme.barGrey
                stroke: 2.1
            }

            Label {
                anchors.top: parent.bottom
                anchors.topMargin: (bar.height - parent.height) / 2 + Theme.dp(14)
                anchors.horizontalCenter: parent.horizontalCenter
                visible: cell.focused
                text: modelData.label
                color: Theme.accent
            }

            Kit.Touch {
                direct: true
                onPicked: bar.point(index)
            }
        }
    }
}
