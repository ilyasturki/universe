import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

// The menu from the left: the places of the system. Over a game its own entries take a column, the places a rail of icons
// beside it, which widens while the cursor is on it.
Drawer {
    id: mainMenu
    objectName: "mainMenu"

    // {id, label, icon, section, rail}: a section's name starts a new block of rows; `rail` entries are the places while a game runs.
    property var entries: []
    property int index: 0
    property string title: ""
    // The running game, over its column.
    property var game: null

    readonly property bool split: entries.some(function (e) {
        return e.rail === true;
    })
    readonly property var places: indexes(true)
    readonly property var actions: indexes(false)
    readonly property bool onRail: split && places.indexOf(index) >= 0
    readonly property real sideWidth: Theme.dp(Theme.sideWidth) * Math.max(1, Theme.textScale)
    readonly property real railWidth: Theme.dp(96)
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

    width: split ? railWidth + sideWidth : sideWidth

    onEntriesChanged: index = Math.max(0, Math.min(index, entries.length - 1))

    function indexes(rail) {
        var out = [];
        for (var i = 0; i < entries.length; i++)
            if ((entries[i].rail === true) === rail)
                out.push(i);
        return out;
    }

    function move(d) {
        var column = onRail ? places : actions;
        index = column[Sound.stepped(column.indexOf(index), d, column.length, "tick")];
    }

    function cross(to) {
        Sound.play("tick-side");
        index = to;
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
        if (event.key === Qt.Key_Right) {
            if (onRail)
                cross(actions[0]);
            else
                sideways();
        } else if (event.key === Qt.Key_Left) {
            if (split && !onRail) {
                var here = places.find(function (i) {
                    return entries[i].id === current;
                });
                cross(here === undefined ? places[0] : here);
            } else
                Sound.play("edge");
        } else if (api.keys.isAccept(event))
            choose(index);
        else if (api.keys.isCancel(event) || api.keys.isMenu(event))
            closeRequested();
    }

    component Entries: Item {
        id: column

        property var rows: []
        property bool iconed: true
        property bool headed: true
        property real floor: 0

        height: parent.height

        Flickable {
            id: scroller

            y: Math.max(column.floor, Theme.dp(24), (column.height - Theme.dp(Theme.hintBarHeight) - list.height) / 2)
            width: column.width
            height: column.height - y - Theme.dp(Theme.hintBarHeight)
            contentHeight: list.height
            interactive: false
            clip: true

            readonly property int at: column.rows.indexOf(mainMenu.index)
            readonly property Item current: at >= 0 && repeater.count > at ? repeater.itemAt(at) : null
            function follow() {
                if (current)
                    contentY = Math.max(0, Math.min(list.height - height, current.y + current.height / 2 - height / 2));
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
                    id: repeater
                    model: column.rows

                    Item {
                        id: line

                        required property int modelData
                        readonly property var entry: mainMenu.entries[modelData] || ({})
                        readonly property int index: modelData
                        readonly property bool focused: mainMenu.activeFocus && mainMenu.index === index
                        readonly property bool starts: column.headed && entry.section !== undefined

                        objectName: "menuEntry-" + entry.id
                        width: list.width
                        height: body.height + (starts ? heading.height : 0)

                        Item {
                            id: heading

                            width: parent.width
                            height: line.starts ? (line.entry.section === "" ? Theme.dp(25) : Theme.sp(Theme.fontTiny) + Theme.dp(34)) : 0

                            Hairline {
                                x: Theme.dp(28)
                                y: Theme.dp(12)
                                width: parent.width - x * 2
                                visible: line.starts && line.modelData > column.rows[0]
                            }

                            Label {
                                x: Theme.dp(28)
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: Theme.dp(8)
                                width: parent.width - x * 2
                                visible: line.starts && text !== ""
                                text: line.entry.section || ""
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

                            readonly property bool here: line.entry.id === mainMenu.current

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
                                    visible: column.iconed
                                    x: Theme.dp(34)
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Theme.dp(28)
                                    height: width
                                    kind: line.entry.icon || ""
                                    tint: line.focused ? Theme.text : Theme.textSecondary
                                }

                                Label {
                                    id: name
                                    x: column.iconed ? Theme.dp(85) : Theme.dp(34)
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: (column.iconed ? mainMenu.sideWidth : column.width) - x - Theme.dp(48)
                                    opacity: column.iconed ? (column.width - mainMenu.railWidth) / (mainMenu.sideWidth - mainMenu.railWidth) : 1
                                    text: line.entry.label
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

    Item {
        id: gameColumn

        x: mainMenu.railWidth
        width: mainMenu.sideWidth
        height: parent.height
        visible: mainMenu.split

        Item {
            id: emblem

            y: Theme.dp(40)
            width: parent.width
            height: Theme.dp(150)

            Image {
                id: logo

                x: Theme.dp(34)
                width: parent.width - x * 2
                height: parent.height
                source: mainMenu.game ? mainMenu.game.assets.logo : ""
                sourceSize.width: width
                fillMode: Image.PreserveAspectFit
                asynchronous: true
            }

            Label {
                x: Theme.dp(34)
                width: parent.width - x * 2
                anchors.verticalCenter: parent.verticalCenter
                visible: logo.status !== Image.Ready
                text: mainMenu.game ? mainMenu.game.title : mainMenu.title
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
                font.pixelSize: Theme.sp(Theme.fontTitle)
                font.weight: Font.Bold
            }
        }

        Entries {
            width: parent.width
            floor: emblem.y + emblem.height + Theme.dp(12)
            rows: mainMenu.split ? mainMenu.actions : []
            iconed: false
            headed: false
        }
    }

    Rectangle {
        id: rail

        width: !mainMenu.split || mainMenu.onRail ? mainMenu.sideWidth : mainMenu.railWidth
        height: parent.height
        color: mainMenu.split ? Theme.footer : "transparent"
        clip: true

        Behavior on width {
            enabled: mainMenu.split
            Ease {}
        }

        Entries {
            width: parent.width
            rows: mainMenu.split ? mainMenu.places : mainMenu.actions
        }
    }
}
