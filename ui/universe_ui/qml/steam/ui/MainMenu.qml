import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

// The menu from the left: the places of the system, and the running game's own entries above them.
Drawer {
    id: mainMenu
    objectName: "mainMenu"

    // {id, label, icon, section}: a section's name starts a new block of rows.
    property var entries: []
    property int index: 0
    property string title: ""
    // The entry of the page under the menu.
    property string current: ""

    signal picked(string act)
    signal sideways
    signal closeRequested

    readonly property var hints: [
        {
            glyph: "B",
            label: "Close"
        },
        {
            glyph: "A",
            label: "Select"
        }
    ]

    width: Theme.dp(Theme.sideWidth) * Math.max(1, Theme.textScale)

    onEntriesChanged: index = Math.max(0, Math.min(index, entries.length - 1))

    function move(d) {
        index = Sound.stepped(index, d, entries.length, "tick");
    }

    function choose(i) {
        Sound.play("ok");
        index = i;
        picked(entries[i].id);
    }

    Keys.onPressed: function (event) {
        event.accepted = true;
        if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            move(event.key === Qt.Key_Up ? -1 : 1);
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (event.key === Qt.Key_Right)
            sideways();
        else if (event.key === Qt.Key_Left)
            Sound.play("edge");
        else if (api.keys.isAccept(event))
            choose(index);
        else if (api.keys.isCancel(event) || api.keys.isMenu(event))
            closeRequested();
    }

    Flickable {
        id: scroller

        y: Math.max(Theme.dp(24), (parent.height - Theme.dp(Theme.hintBarHeight) - list.height) / 2)
        width: parent.width
        height: parent.height - y - Theme.dp(Theme.hintBarHeight)
        contentHeight: list.height
        interactive: false
        clip: true

        readonly property Item current: rows.count > mainMenu.index ? rows.itemAt(mainMenu.index) : null
        function follow() {
            contentY = current ? Math.max(0, Math.min(list.height - height, current.y + current.height / 2 - height / 2)) : 0;
        }
        onCurrentChanged: follow()
        onHeightChanged: follow()

        Behavior on contentY {
            id: scrollEase
            Ease {}
        }

        Column {
            id: list
            width: parent.width

            Repeater {
                id: rows
                model: mainMenu.entries

                Item {
                    id: line

                    required property var modelData
                    required property int index
                    readonly property bool focused: mainMenu.activeFocus && mainMenu.index === index
                    readonly property bool starts: modelData.section !== undefined

                    objectName: "menuEntry-" + modelData.id
                    width: list.width
                    height: body.height + (starts ? heading.height : 0)

                    Item {
                        id: heading

                        width: parent.width
                        height: line.starts ? (line.modelData.section === "" ? Theme.dp(25) : Theme.sp(Theme.fontTiny) + Theme.dp(34)) : 0

                        Hairline {
                            x: Theme.dp(28)
                            y: Theme.dp(12)
                            width: parent.width - x * 2
                            visible: line.starts && line.index > 0
                        }

                        Label {
                            x: Theme.dp(28)
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: Theme.dp(8)
                            width: parent.width - x * 2
                            visible: line.starts && text !== ""
                            text: line.modelData.section || ""
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.pixelSize: Theme.sp(Theme.fontTiny)
                            font.weight: Font.ExtraBold
                            font.capitalization: Font.AllUppercase
                        }
                    }

                    Item {
                        id: body

                        y: heading.height
                        width: parent.width
                        height: Math.max(Theme.dp(68), name.height + Theme.dp(24))

                        readonly property bool here: line.modelData.id === mainMenu.current

                        Rectangle {
                            anchors.fill: parent
                            color: Theme.rowFocus
                            visible: line.focused

                            // The row flashes as the highlight reaches it, then settles.
                            Rectangle {
                                id: flash
                                anchors.fill: parent
                                color: "#1cffffff"
                                opacity: 0

                                NumberAnimation on opacity {
                                    id: flashFade
                                    running: false
                                    from: 1
                                    to: 0
                                    duration: 500
                                }
                            }
                            onVisibleChanged: if (visible)
                                flashFade.restart()
                        }

                        Rectangle {
                            objectName: "menuHere"
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.dp(7)
                            height: Theme.dp(37)
                            radius: Theme.dp(3)
                            color: Theme.accent
                            visible: body.here
                        }

                        Item {
                            id: content

                            property real grown: line.focused ? 1.1 : 1

                            anchors.fill: parent
                            transform: Scale {
                                origin.x: content.width * 0.12
                                origin.y: content.height / 2
                                xScale: content.grown
                                yScale: content.grown
                            }

                            Behavior on grown {
                                Ease {}
                            }

                            Icon {
                                x: Theme.dp(34)
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(28)
                                height: width
                                kind: line.modelData.icon
                                tint: line.focused ? Theme.text : Theme.textSecondary
                            }

                            Label {
                                id: name
                                x: Theme.dp(85)
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - x - Theme.dp(48)
                                text: line.modelData.label
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                color: line.focused ? Theme.text : Theme.textSecondary
                                font.pixelSize: Theme.sp(Theme.fontBody)
                                font.weight: body.here ? Font.Bold : Font.Medium
                            }
                        }

                        Kit.Touch {
                            direct: true
                            action: ""
                            onPicked: mainMenu.choose(line.index)
                        }
                    }
                }
            }
        }
    }

    Kit.Swipe {
        flickable: scroller
        ease: scrollEase
    }
}
