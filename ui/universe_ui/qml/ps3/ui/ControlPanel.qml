import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

FocusScope {
    id: panel

    // [{ act, label, icon, shape, dim }]; `shape` is previous, rewind, forward or next.
    property var items: []
    property int index: 0
    property bool open: false
    readonly property var current: items[index] || null

    signal picked(string act)
    signal dismissed

    anchors.fill: parent
    visible: box.opacity > 0.01

    function show(at) {
        index = Math.max(0, items.findIndex(function (i) {
            return i.act === at;
        }));
        open = true;
        forceActiveFocus();
    }

    function close() {
        open = false;
        panel.dismissed();
    }

    function press() {
        if (!current || current.dim) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        panel.picked(current.act);
    }

    onOpenChanged: if (!open)
        focus = false
    onItemsChanged: if (index >= items.length)
        index = Math.max(0, items.length - 1)

    Keys.onPressed: function (event) {
        if (!open)
            return;
        event.accepted = true;
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            index = Sound.stepped(index, event.key === Qt.Key_Left ? -1 : 1, items.length);
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            press();
        } else if (api.keys.isCancel(event) || api.keys.isFilters(event) || api.keys.isMenu(event)) {
            Sound.play("back");
            api.keys.dropHold();
            close();
        }
    }

    Kit.Block {
        onTapped: if (panel.open)
            api.keys.press("Cancel")
    }

    Rectangle {
        id: box

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(230)
        width: Math.max(row.width + Theme.dp(64), Theme.dp(420))
        height: Theme.dp(166)
        radius: Theme.dp(8)
        color: Theme.panel
        border.width: Math.max(1, Theme.dp(1.5))
        border.color: Theme.hairline
        opacity: panel.open ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durFade
            }
        }

        Kit.Block {}

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: Theme.dp(20)
            width: Math.min(implicitWidth, parent.width - Theme.dp(30))
            text: panel.current ? panel.current.label : ""
            color: panel.current && panel.current.dim ? Theme.textDisabled : Theme.text
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Row {
            id: row

            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(22)
            spacing: Theme.dp(12)

            Repeater {
                model: panel.items

                Item {
                    id: control

                    objectName: "panel-" + modelData.act

                    required property var modelData
                    required property int index
                    readonly property bool picked: index === panel.index
                    readonly property string shape: modelData.shape || ""
                    readonly property bool back: shape === "previous" || shape === "rewind"
                    readonly property bool skip: shape === "previous" || shape === "next"

                    width: Theme.dp(80)
                    height: width

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.dp(8)
                        color: Theme.well
                        border.width: Math.max(1, Theme.dp(2))
                        border.color: Theme.text
                        visible: control.picked
                    }

                    Item {
                        id: glyph

                        anchors.centerIn: parent
                        width: Theme.dp(control.picked ? 46 : 40)
                        height: width
                        opacity: control.modelData.dim ? 0.3 : control.picked ? 1 : 0.7

                        XIcon {
                            anchors.fill: parent
                            visible: control.shape === ""
                            kind: control.modelData.icon || ""
                        }

                        Item {
                            anchors.fill: parent
                            visible: control.shape !== ""
                            transform: Scale {
                                origin.x: glyph.width / 2
                                xScale: control.back ? -1 : 1
                            }

                            XIcon {
                                x: 0
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width * 0.6
                                height: width
                                kind: "play"
                            }

                            XIcon {
                                x: parent.width * 0.4
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width * 0.6
                                height: width
                                visible: !control.skip
                                kind: "play"
                            }

                            Rectangle {
                                x: parent.width * 0.66
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width * 0.12
                                height: parent.height * 0.46
                                visible: control.skip
                                color: Theme.text
                            }
                        }
                    }

                    Kit.Touch {
                        direct: true
                        onPicked: panel.index = control.index
                    }
                }
            }
        }
    }
}
