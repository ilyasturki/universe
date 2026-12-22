import QtQuick
import "../core"
import "../sound"

FocusScope {
    id: list

    // [{ name, icon, changed, group }]: `changed` marks an entry holding a value set on this page; a `group` heads the run
    // of entries that share it.
    property var sections: []
    property var badges: []
    property int current: 0

    signal requested(int index)
    signal entered
    // Up on the first entry; `cancelled` is B, which a page under the tabs treats the same.
    signal escapedUp
    signal cancelled

    // The height the entries have to fit in: they close up, down to their text's, when the list outgrows it.
    property real room: Infinity
    readonly property int headers: sections.filter(function (s, i) {
        return s.group && (i === 0 || sections[i - 1].group !== s.group);
    }).length
    readonly property real entryHeight: Math.max(Theme.sp(21) * 1.2, Math.min(Theme.dp(46), (room - headers * headerHeight - (sections.length - 1) * entrySpacing) / Math.max(1, sections.length)))
    readonly property real entrySpacing: Theme.dp(3)
    readonly property real headerHeight: Math.max(Theme.dp(30), Theme.sp(16) * 1.25 + Theme.dp(8))

    implicitHeight: column.height

    function step(d) {
        var n = sections.length;
        list.requested((current + d + n) % n);
        Sound.tick();
    }

    Keys.onUpPressed: function (event) {
        if (list.current === 0)
            list.escapedUp();
        else
            list.step(-1);
    }
    Keys.onDownPressed: function (event) {
        if (list.current === list.sections.length - 1)
            Sound.edge();
        else
            list.step(1);
    }
    Keys.onLeftPressed: Sound.edge()
    Keys.onRightPressed: function (event) {
        Sound.panel();
        list.entered();
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            Sound.panel();
            list.entered();
        } else if (api.keys.isFirst(event) || api.keys.isLast(event)) {
            event.accepted = true;
            var to = api.keys.isFirst(event) ? 0 : list.sections.length - 1;
            if (to === list.current) {
                Sound.edge();
            } else {
                list.requested(to);
                Sound.tick();
            }
        } else if (api.keys.isCancel(event)) {
            event.accepted = true;
            Sound.cancel();
            list.cancelled();
        }
    }

    Column {
        id: column

        width: parent.width
        spacing: list.entrySpacing

        Repeater {
            model: list.sections

            Column {
                readonly property string header: modelData.group && (index === 0 || list.sections[index - 1].group !== modelData.group) ? modelData.group : ""
                readonly property bool active: index === list.current
                readonly property bool focused: active && list.activeFocus
                readonly property string badge: index < list.badges.length ? String(list.badges[index] || "") : ""
                readonly property color ink: focused ? Theme.onLight : Theme.text

                width: parent.width

                CapsLabel {
                    visible: parent.header !== ""
                    x: Theme.dp(18)
                    height: visible ? list.headerHeight : 0
                    verticalAlignment: Text.AlignBottom
                    bottomPadding: Theme.dp(6)
                    text: parent.header.toUpperCase()
                    size: Theme.sp(16)
                }

                Item {
                    width: parent.width
                    height: list.entryHeight

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.dp(14)
                        color: focused ? Theme.text : active ? Qt.rgba(1, 1, 1, 0.09) : "transparent"

                        Behavior on color {
                            ColorEase {}
                        }

                        Pointer {
                            current: focused
                            radius: Theme.dp(14)
                            onPicked: {
                                list.forceActiveFocus();
                                if (!active)
                                    list.requested(index);
                            }
                        }
                    }

                    MenuGlyph {
                        id: icon
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.dp(18)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.sp(22)
                        height: width
                        kind: modelData.icon
                        tint: focused ? Theme.onLight : active ? Theme.text : Theme.textSecondary
                    }

                    Text {
                        textFormat: Text.PlainText
                        anchors.left: icon.right
                        anchors.leftMargin: Theme.dp(16)
                        anchors.right: badgePill.visible ? badgePill.left : changedDot.visible ? changedDot.left : parent.right
                        anchors.rightMargin: Theme.dp(16)
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.name
                        color: ink
                        font.family: Theme.sans
                        font.weight: active ? Font.DemiBold : Font.Medium
                        font.pixelSize: Theme.sp(21)
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        id: changedDot
                        visible: modelData.changed === true && badge === ""
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.dp(20)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(10)
                        height: width
                        radius: width / 2
                        color: focused ? Theme.accentOnLight : Theme.accent
                    }

                    Rectangle {
                        id: badgePill
                        visible: badge !== ""
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.dp(14)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(height, badgeText.width + Theme.dp(16))
                        height: Theme.dp(26)
                        radius: height / 2
                        color: focused ? Theme.onLight : Qt.rgba(1, 1, 1, 0.14)

                        Text {
                            id: badgeText
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            text: badge
                            color: Theme.text
                            font.family: Theme.sans
                            font.weight: Font.DemiBold
                            font.pixelSize: Theme.sp(17)
                        }
                    }
                }
            }
        }
    }
}
