import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Item {
    id: tabs

    property var names: []
    property int index: 0
    // A keyboard is typing: its letters are taken, Tab goes round.
    property bool tabKey: false

    signal changed(int index)

    implicitHeight: Theme.dp(72)

    readonly property real gap: Theme.dp(8)
    // A pill is as wide as its words, narrower once the strip would not fit.
    readonly property real room: Math.max(0, (width - Theme.dp(Theme.edgeMargin) * 2 - leading.width - trailing.width - gap * (names.length + 3)) / Math.max(1, names.length))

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
        anchors.verticalCenter: parent.verticalCenter
        unit: Theme.dp(32)
        fill: Theme.text
        ink: Theme.lightInk
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        height: parent.height
        spacing: tabs.gap

        Bumper {
            id: leading
            glyph: tabs.tabKey ? "Tab" : "LB"

            Kit.Touch {
                anchors.margins: -Theme.dp(20)
                direct: true
                action: tabs.tabKey ? "" : "PrevPage"
                onPicked: if (tabs.tabKey)
                    tabs.step(tabs.index === 0 ? 1 : -1)
            }
        }

        Repeater {
            model: tabs.names

            Rectangle {
                id: pill

                readonly property bool open: index === tabs.index

                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(tabs.room, label.implicitWidth + Theme.dp(62))
                height: Math.max(Theme.dp(48), label.height + Theme.dp(14))
                radius: height / 2
                color: open ? Theme.text : "#00ffffff"

                Behavior on color {
                    ColorAnimation {
                        duration: Theme.durQuick
                    }
                }

                Label {
                    id: label
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, pill.width - Theme.dp(20))
                    text: modelData
                    color: pill.open ? Theme.lightInk : Theme.textSecondary
                    elide: Text.ElideRight
                    font.pixelSize: Theme.sp(Theme.fontTab)
                    font.weight: Font.Bold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: Theme.dp(1)
                }

                Kit.Touch {
                    current: pill.open
                    action: ""
                    onPicked: tabs.step(index - tabs.index)
                }
            }
        }

        Bumper {
            id: trailing
            glyph: "RB"
            opacity: tabs.tabKey ? 0 : 1
            enabled: !tabs.tabKey

            Kit.Touch {
                anchors.margins: -Theme.dp(20)
                direct: true
                action: "NextPage"
            }
        }
    }
}
