import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Item {
    id: tabs

    property var names: []
    property int index: 0

    signal changed(int index)

    implicitHeight: Theme.dp(112)

    readonly property real gap: Theme.dp(100)
    readonly property real tabWidth: Math.max(0, Math.min(Theme.dp(330), (width - Theme.dp(Theme.edgeMargin) * 2 - gap * (names.length + 1) - leading.width - trailing.width) / Math.max(1, names.length)))

    function step(d) {
        var next = index + d;
        if (next < 0 || next >= names.length) {
            Sound.play("edge");
            return;
        }
        Sound.play("tab");
        index = next;
        tabs.changed(index);
    }

    component Bumper: HintGlyph {
        objectName: "tabBumper"
        y: Theme.dp(63) - height / 2
        unit: Theme.dp(46)
        fill: Theme.text
        ink: Theme.text
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: tabs.gap

        Bumper {
            id: leading
            glyph: "LB"

            Kit.Touch {
                anchors.margins: -Theme.dp(24)
                direct: true
                action: "PrevPage"
            }
        }

        Repeater {
            model: tabs.names

            Item {
                readonly property bool open: index === tabs.index

                width: tabs.tabWidth
                height: Theme.dp(96)

                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.baseline: parent.top
                    anchors.baselineOffset: Theme.dp(78 - 10 * (Theme.textScale - 1))
                    text: modelData
                    color: parent.open ? Theme.accent : Theme.text
                    font.pixelSize: Theme.sp(27)
                }

                Rectangle {
                    y: parent.height - height
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width
                    height: Theme.dp(4)
                    color: Theme.accent
                    visible: parent.open
                }

                Kit.Touch {
                    current: parent.open
                    action: ""
                    onPicked: tabs.step(index - tabs.index)
                }
            }
        }

        Bumper {
            id: trailing
            glyph: "RB"

            Kit.Touch {
                anchors.margins: -Theme.dp(24)
                direct: true
                action: "NextPage"
            }
        }
    }

    Hairline {
        anchors.leftMargin: Theme.dp(Theme.edgeMargin)
        anchors.rightMargin: Theme.dp(Theme.edgeMargin)
        color: Theme.hairline
    }
}
