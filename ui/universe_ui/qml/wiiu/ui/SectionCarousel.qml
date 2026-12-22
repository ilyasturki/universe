import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

// System Settings' way round: one large card per section, arrows either side, the sections' icons below.
FocusScope {
    id: list

    // [{ id, label, detail }]
    property var sections: []
    property int index: 0
    // The first rows of the section in view, listed beside its card.
    property var preview: []
    readonly property bool cursorShown: activeFocus
    readonly property var section: sections[index] || null

    signal activated(int index)
    signal escapedRight
    signal pointed

    function icon(entry) {
        return entry ? Qt.resolvedUrl("../assets/icons/set-" + entry.id + ".svg") : "";
    }

    // The rows below follow a section at once; nothing here scrolls.
    function reveal() {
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

    function enter() {
        Sound.play("ok");
        list.escapedRight();
    }

    Keys.onLeftPressed: step(-1)
    Keys.onRightPressed: step(1)
    Keys.onDownPressed: enter()
    Keys.onUpPressed: Sound.play("edge")
    Keys.onPressed: function (event) {
        if (!event.isAutoRepeat && api.keys.isAccept(event)) {
            event.accepted = true;
            enter();
        }
    }

    Rectangle {
        id: well

        x: Theme.dp(80)
        width: parent.width - 2 * x
        height: parent.height - Theme.dp(150)
        radius: Theme.dp(40)
        color: Qt.rgba(1, 1, 1, 0.55)
    }

    Rectangle {
        id: card

        x: Theme.dp(230)
        anchors.verticalCenter: well.verticalCenter
        width: Theme.dp(510)
        height: Math.min(Theme.dp(520), well.height - Theme.dp(80))
        radius: Theme.dp(44)
        border.width: Theme.dp(3)
        border.color: "white"
        gradient: Gradient {
            GradientStop {
                position: 0
                color: "#fbfcfc"
            }
            GradientStop {
                position: 1
                color: "#e2e8e7"
            }
        }

        Accessible.role: Accessible.Button
        Accessible.name: list.section ? list.section.label : ""
        Accessible.focusable: true
        Accessible.focused: list.activeFocus
        Accessible.onPressAction: list.enter()

        Image {
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height * 0.14
            width: parent.height * 0.46
            height: width
            source: list.icon(list.section)
            sourceSize: Qt.size(256, 256)
        }

        Text {
            x: Theme.dp(24)
            width: parent.width - 2 * x
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(34)
            text: list.section ? list.section.label : ""
            color: Theme.text
            font.family: Theme.sans
            font.weight: Font.Medium
            font.pixelSize: Theme.sp(52)
            fontSizeMode: Text.Fit
            minimumPixelSize: Theme.sp(26)
            height: Theme.sp(52) * 2.3
            verticalAlignment: Text.AlignBottom
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
        }

        Cursor {
            anchors.centerIn: parent
            visible: list.activeFocus
            width: parent.width + Theme.dp(34)
            height: parent.height + Theme.dp(34)
        }

        Kit.Touch {
            current: true
            onPicked: list.pointed()
        }
    }

    Column {
        anchors.left: card.right
        anchors.leftMargin: Theme.dp(120)
        anchors.verticalCenter: well.verticalCenter
        width: well.x + well.width - x - Theme.dp(100)
        spacing: Theme.dp(46)

        Text {
            visible: text !== ""
            width: parent.width
            text: list.section && list.section.detail ? list.section.detail : ""
            color: Theme.accent
            font.family: Theme.sans
            font.pixelSize: Theme.sp(34)
            elide: Text.ElideRight
        }

        Repeater {
            model: list.preview

            Row {
                required property var modelData

                spacing: Theme.dp(30)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "▶"
                    color: "#9aa1a0"
                    font.pixelSize: Theme.dp(30)
                }
                Text {
                    width: Math.min(implicitWidth, card.parent.width - card.x - card.width - Theme.dp(300))
                    text: modelData
                    color: Theme.text
                    elide: Text.ElideRight
                    font.family: Theme.sans
                    font.pixelSize: Theme.sp(44)
                }
            }
        }
    }

    Repeater {
        model: [-1, 1]

        PageArrow {
            required property int modelData
            pointsLeft: modelData < 0
            visible: list.index + modelData >= 0 && list.index + modelData < list.sections.length
            width: Theme.dp(130)
            height: Theme.dp(214)
            x: pointsLeft ? Theme.dp(20) : list.width - width - Theme.dp(20)
            anchors.verticalCenter: well.verticalCenter

            Kit.Touch {
                direct: true
                action: ""
                onPicked: list.point(list.index + modelData)
            }
        }
    }

    Row {
        id: strip

        readonly property real cell: Math.min(Theme.dp(120), (list.width - Theme.dp(120)) / Math.max(1, list.sections.length))

        anchors.horizontalCenter: parent.horizontalCenter
        y: well.height + Theme.dp(30)

        Repeater {
            model: list.sections

            Item {
                required property int index
                required property var modelData

                width: strip.cell
                height: Theme.dp(110)

                Image {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: parent.index === list.index ? 0 : Theme.dp(28)
                    width: Theme.dp(parent.index === list.index ? 82 : 66)
                    height: width
                    source: list.icon(parent.modelData)
                    sourceSize: Qt.size(128, 128)
                    opacity: parent.index === list.index ? 1 : 0.6

                    Behavior on y {
                        NumberAnimation {
                            duration: 120
                        }
                    }
                }

                Kit.Touch {
                    direct: true
                    action: ""
                    onPicked: list.point(parent.index)
                }
            }
        }
    }
}
