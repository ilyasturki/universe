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

    width: Theme.dp(110)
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
        spacing: Theme.dp(30)

        Repeater {
            model: rail.items

            Item {
                readonly property bool focused: rail.activeFocus && index === rail.index

                width: Theme.dp(80)
                height: Theme.dp(80)

                FocusPill {
                    anchors.fill: parent
                    radius: width / 2
                    focused: parent.focused
                }

                Glyph {
                    anchors.centerIn: parent
                    width: Theme.dp(44)
                    height: width
                    kind: modelData.icon
                    tint: Theme.text
                }

                Rectangle {
                    anchors.left: parent.right
                    anchors.leftMargin: Theme.dp(12)
                    anchors.verticalCenter: parent.verticalCenter
                    width: name.width + Theme.dp(32)
                    height: name.height + Theme.dp(16)
                    radius: height / 2
                    color: Theme.bubble
                    visible: parent.focused && modelData.label !== undefined

                    Label {
                        id: name

                        anchors.centerIn: parent
                        text: modelData.label || ""
                        color: Theme.accent
                    }
                }

                Kit.Touch {
                    direct: true
                    onPicked: rail.point(index)
                }
            }
        }
    }
}
