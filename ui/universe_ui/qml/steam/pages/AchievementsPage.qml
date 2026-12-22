import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit

FocusScope {
    id: page

    objectName: "achievementsPage"
    property var shell: null
    property var args: ({})
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var store: api.screens.achievements
    readonly property var rows: store.rows

    readonly property var hints: [
        {
            glyph: "X",
            label: "Ask the store again" + (store.fetchedText !== "" ? " · updated " + store.fetchedText : "")
        },
        {
            glyph: "B",
            label: "Back"
        }
    ]

    signal closeRequested

    focus: true

    Component.onDestruction: store.unload()

    onArgsChanged: {
        if (args && args.gameId)
            store.load(args.gameId);
    }

    Keys.onPressed: function (event) {
        if (!api.keys.isDetails(event))
            return;
        event.accepted = true;
        if (store.loading) {
            Sound.play("edge");
        } else {
            Sound.play("ok");
            store.refresh();
        }
    }

    Column {
        id: header

        x: Theme.dp(Theme.listX)
        y: Theme.dp(Theme.topBarHeight + 24)
        width: parent.width - x * 2
        spacing: Theme.dp(10)

        Label {
            width: parent.width
            text: page.game ? page.game.title : ""
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontTitle)
            font.weight: Font.Bold
        }

        Label {
            width: parent.width
            text: page.store.total > 0 ? page.store.unlocked + " of " + page.store.total + " achievements unlocked" : "Achievements"
            color: Theme.textSecondary
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Rectangle {
            width: parent.width
            height: Theme.dp(6)
            visible: page.store.total > 0
            color: Theme.card

            Rectangle {
                width: page.store.total > 0 ? Math.round(parent.width * page.store.unlocked / page.store.total) : 0
                height: parent.height
                color: Theme.accent
            }
        }
    }

    FocusScope {
        id: list

        objectName: "achievements"
        property int index: 0
        readonly property real rowHeight: Theme.dp(92) * Math.max(1, Theme.textScale)

        x: header.x
        y: header.y + header.height + Theme.dp(24)
        width: header.width
        height: parent.height - y - Theme.dp(Theme.hintBarHeight)
        focus: true

        function moveTo(next) {
            if (next !== index)
                index = next;
        }

        Keys.onUpPressed: moveTo(Sound.stepped(index, -1, page.rows.length, "tick"))
        Keys.onDownPressed: moveTo(Sound.stepped(index, 1, page.rows.length, "tick"))
        Keys.onLeftPressed: Sound.play("edge")
        Keys.onRightPressed: Sound.play("edge")
        Keys.onPressed: function (event) {
            var screen = api.keys.isScreenUp(event) ? -1 : api.keys.isScreenDown(event) ? 1 : 0;
            if (screen) {
                event.accepted = true;
                moveTo(Sound.paged(index, screen, 1, Math.floor(height / (rowHeight + view.spacing)), page.rows.length));
            } else if (api.keys.isFirst(event) || api.keys.isLast(event)) {
                event.accepted = true;
                moveTo(Math.max(0, api.keys.isFirst(event) ? 0 : page.rows.length - 1));
                Sound.play("tick");
            } else if (!event.isAutoRepeat && api.keys.isAccept(event)) {
                event.accepted = true;
                Sound.play("edge");
            }
        }

        ListView {
            id: view

            anchors.fill: parent
            model: page.rows
            currentIndex: list.index
            interactive: false
            clip: true
            spacing: Theme.dp(6)
            highlightFollowsCurrentItem: false
            footer: Item {
                height: Theme.dp(12)
            }

            onCurrentIndexChanged: Theme.reveal(view, list.index * (list.rowHeight + spacing), list.index * (list.rowHeight + spacing) + list.rowHeight, height)

            Behavior on contentY {
                id: scrollEase
                Ease {}
            }

            delegate: Rectangle {
                id: row

                readonly property bool focused: list.activeFocus && index === list.index
                readonly property color ink: modelData.unlocked ? Theme.text : Theme.textSecondary

                width: view.width
                height: list.rowHeight
                color: focused ? Theme.focusFill : Theme.bar

                // How many players hold it, filled behind the row.
                Rectangle {
                    width: modelData.rarity > 0 ? Math.round(parent.width * modelData.rarity / 100) : 0
                    height: parent.height
                    color: Theme.textSecondary
                    opacity: 0.12
                }

                Label {
                    x: Theme.dp(18)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: modelData.unlocked
                    text: "✓"
                    color: Theme.accent
                    font.weight: Font.Bold
                }

                Rectangle {
                    id: art

                    x: Theme.dp(62)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(68)
                    height: width
                    color: Theme.card

                    Label {
                        anchors.centerIn: parent
                        visible: picture.status !== Image.Ready
                        text: "?"
                        color: Theme.textMuted
                        font.weight: Font.Bold
                    }

                    Image {
                        id: picture
                        anchors.fill: parent
                        source: modelData.icon
                        sourceSize.width: Theme.dp(68)
                        sourceSize.height: Theme.dp(68)
                        asynchronous: true
                        opacity: modelData.unlocked ? 1 : 0.5
                    }
                }

                Column {
                    anchors.left: art.right
                    anchors.leftMargin: Theme.dp(20)
                    anchors.right: facts.left
                    anchors.rightMargin: Theme.dp(20)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.dp(4)

                    Label {
                        width: parent.width
                        text: modelData.name
                        color: row.ink
                        elide: Text.ElideRight
                        font.weight: Font.Bold
                    }

                    Label {
                        width: parent.width
                        visible: text !== ""
                        text: modelData.description
                        color: Theme.textSecondary
                        elide: Text.ElideRight
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                    }
                }

                Column {
                    id: facts

                    anchors.right: parent.right
                    anchors.rightMargin: Theme.dp(24)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.dp(4)

                    Label {
                        anchors.right: parent.right
                        visible: text !== ""
                        text: modelData.rarityText
                        color: row.ink
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                    }

                    Label {
                        anchors.right: parent.right
                        visible: text !== ""
                        text: [modelData.grade ? modelData.grade.charAt(0).toUpperCase() + modelData.grade.slice(1) : "", modelData.hardcore ? "Hardcore" : "", modelData.unlocked ? modelData.dateText : ""].filter(Boolean).join(" · ")
                        color: Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontTiny)
                    }
                }

                Kit.Touch {
                    current: row.focused
                    onPicked: {
                        list.forceActiveFocus();
                        list.moveTo(index);
                    }
                }
            }
        }

        Kit.Swipe {
            flickable: view
            ease: scrollEase
        }
    }

    Label {
        anchors.centerIn: parent
        width: parent.width - Theme.dp(Theme.listX) * 2
        visible: page.rows.length === 0
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        color: Theme.textSecondary
        text: page.store.loading ? "Checking with the store…" : page.store.error !== "" ? page.store.error : "This software lists no achievements."
    }
}
