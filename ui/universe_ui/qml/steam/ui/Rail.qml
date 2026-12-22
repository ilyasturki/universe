import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

FocusScope {
    id: rail

    property var items: []
    property int index: 0

    signal activated(string id)
    signal escapedRight
    signal pointed

    width: Theme.dp(190)
    z: 2

    function step(d) {
        index = Sound.stepped(index, d, items.length);
    }

    function point(i) {
        index = i;
        if (!activeFocus)
            rail.pointed();
        forceActiveFocus();
    }

    Keys.onUpPressed: step(-1)
    Keys.onDownPressed: step(1)
    Keys.onLeftPressed: Sound.play("edge")
    Keys.onRightPressed: {
        Sound.play("tick");
        rail.escapedRight();
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            if (items.length > 0) {
                Sound.play("ok");
                rail.activated(items[index].id);
            }
        }
    }

    Column {
        spacing: Theme.dp(12)

        Repeater {
            model: rail.items

            Rectangle {
                id: chip

                readonly property bool focused: rail.activeFocus && index === rail.index
                readonly property color ink: focused ? Theme.lightInk : Theme.text

                width: rail.width
                height: Math.max(Theme.dp(52), name.height + Theme.dp(20))
                radius: Theme.dp(Theme.radiusRow)
                color: focused ? Theme.text : Theme.card

                Glyph {
                    id: mark
                    x: Theme.dp(16)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(26)
                    height: width
                    kind: modelData.icon
                    tint: chip.ink
                }

                Label {
                    id: name
                    anchors.left: mark.right
                    anchors.leftMargin: Theme.dp(12)
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.dp(10)
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.label || ""
                    color: chip.ink
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                    font.weight: Font.DemiBold
                }

                Kit.Touch {
                    direct: true
                    onPicked: rail.point(index)
                }
            }
        }
    }
}
