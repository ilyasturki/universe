import QtQuick
import Universe
import "../core"
import "../ui"
import "../../kit" as Kit

// Home's magnifier: the games and the settings a query hits, one tab each, the keyboard under them while typing.
Kit.SettingsSearchPage {
    id: page

    objectName: "searchPage"
    readonly property bool searchField: true
    property int tab: 0

    panel: panel
    rows: tab === 0 ? gameGrid : settingRows
    hits: tab === 0 ? found.count : search.count

    SearchGames {
        id: matches
        sourceModel: api.allGames
        query: page.search.query
    }

    LibraryGames {
        id: found
        sourceModel: matches
    }

    Component.onCompleted: search.query = ""

    function showTab() {
        if (typing)
            return;
        if (hits > 0)
            rows.forceActiveFocus();
        else
            toKeys();
    }

    Connections {
        target: page.search
        function onQueryChanged() {
            gameGrid.index = 0;
            settingRows.index = 0;
        }
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isPrevPage(event) || api.keys.isNextPage(event)) {
            event.accepted = true;
            tabs.step(api.keys.isPrevPage(event) ? -1 : 1);
        } else if (event.key === Qt.Key_Tab) {
            event.accepted = true;
            tabs.step(page.tab === 0 ? 1 : -1);
        } else if (!typing)
            rowsKey(event);
    }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Theme.libraryTop
            }
            GradientStop {
                position: 1
                color: Theme.libraryBottom
            }
        }
    }

    Rectangle {
        id: field

        width: parent.width
        height: Theme.dp(57)
        color: Theme.footer

        Icon {
            x: Theme.dp(22)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(26)
            height: width
            kind: "search"
            tint: Theme.text
        }

        Label {
            id: queryText
            x: Theme.dp(62)
            anchors.verticalCenter: parent.verticalCenter
            // The header's network, clock and account sit at the right end.
            width: parent.width - x - Theme.dp(400)
            text: page.search.query !== "" ? page.search.query : "Search games and settings…"
            color: page.search.query !== "" ? Theme.text : Theme.textMuted
            elide: page.search.query !== "" ? Text.ElideLeft : Text.ElideRight
            font.italic: page.search.query === ""
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Rectangle {
            x: queryText.x + (page.search.query !== "" ? Math.min(queryText.implicitWidth, queryText.width) + Theme.dp(2) : -Theme.dp(8))
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(2)
            height: Theme.dp(30)
            color: Theme.accent
            visible: page.typing && caret.on
        }

        Kit.Touch {
            action: ""
            direct: true
            onPicked: page.toKeys()
        }
    }

    Timer {
        id: caret
        property bool on: true
        interval: 560
        running: page.typing && page.activeFocus
        repeat: true
        onTriggered: on = !on
    }

    Tabs {
        id: tabs
        y: field.height
        anchors.left: parent.left
        anchors.right: parent.right
        tabKey: page.typing && api.keys.mode === "keyboard"
        names: ["Games " + found.count, page.blank ? "Settings" : "Settings " + page.search.count]
        onChanged: function (i) {
            page.tab = i;
            page.showTab();
        }
    }

    TabSlide {
        id: tabSlide
        tab: page.tab
    }

    Item {
        id: results

        y: tabs.y + tabs.height + Theme.dp(16)
        width: parent.width
        height: (page.typing ? panel.y : parent.height - Theme.dp(Theme.hintBarHeight)) - y - Theme.dp(8)
        clip: true
        opacity: page.typing ? 0.7 : 1.0

        Behavior on opacity {
            Ease {}
        }

        SoftwareGrid {
            id: gameGrid
            objectName: "searchGames"
            x: (parent.width - width) / 2
            width: implicitWidth
            room: parent.width - Theme.dp(128)
            height: parent.height
            visible: page.tab === 0 || tabSlide.shown === 0
            opacity: tabSlide.shown === 0 ? tabSlide.fade : 0
            transform: Translate {
                x: tabSlide.shift * page.width
            }
            games: found
            escapesLeft: false
            onPointed: {
                page.typing = false;
                forceActiveFocus();
            }
            onActivated: page.shell.push("pages/GamePage.qml", {
                gameId: current.id
            })
            onOptionsRequested: page.shell.gameMenu(current)
        }

        Item {
            x: Theme.dp(120)
            width: parent.width - x * 2
            height: parent.height
            visible: page.tab === 1 || tabSlide.shown === 1
            opacity: tabSlide.shown === 1 ? tabSlide.fade : 0
            transform: Translate {
                x: tabSlide.shift * page.width
            }

            Label {
                width: parent.width
                visible: page.search.count === 0
                text: page.about
                color: Theme.textSecondary
                wrapMode: Text.WordWrap
                lineHeight: 1.3
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            SettingsRows {
                id: settingRows

                shell: page.shell
                anchors.fill: parent
                model: page.content
                visible: page.search.count > 0

                onActivated: function (index, row) {
                    page.activate(index, row);
                }
                onEscapedLeft: page.shell.play("edge")
                onEscapedDown: page.shell.play("edge")
                onPointed: {
                    page.typing = false;
                    forceActiveFocus();
                }

                Keys.onPressed: function (event) {
                    page.rowsKey(event);
                }
            }
        }
    }

    KeyPanel {
        id: panel

        anchors.left: parent.left
        anchors.right: parent.right
        scale: 0.8
        cursorShown: page.typing && panel.activeFocus
        y: page.typing ? parent.height - Theme.dp(Theme.hintBarHeight) - height : parent.height
        focus: true

        Behavior on y {
            Ease {}
        }

        onTyped: function (value) {
            page.search.query += value;
        }
        onBackspaced: page.search.query = page.search.query.slice(0, -1)
        onAccepted: page.toRows()
        onEscapedUp: page.toRows()

        Keys.onLeftPressed: panel.move(0, -1)
        Keys.onRightPressed: panel.move(0, 1)
        Keys.onUpPressed: panel.move(-1, 0)
        Keys.onDownPressed: panel.move(1, 0)

        Keys.onPressed: function (event) {
            page.panelKey(event);
        }
    }
}
