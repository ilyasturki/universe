import QtQuick
import Universe
import "../core"
import "../ui"
import "../sound"
import "../../kit" as Kit

FocusScope {
    id: page

    objectName: "allSoftwarePage"
    readonly property bool searchField: true
    property var shell: null

    signal closeRequested

    property int tab: 0
    property int sortMode: 0
    property string query: ""

    readonly property var sortNames: ["By Recently Played", "By Title", "By Play Time", "By Release"]

    readonly property var hints: tab === 1 || softwareGrid.atAddTile ? [
        {
            glyph: "A",
            label: "Select"
        },
        {
            glyph: "B",
            label: "Back"
        }
    ] : [
        {
            glyph: "X",
            label: "Search"
        },
        {
            glyph: "Y",
            label: "Sort by"
        },
        {
            glyph: "Start",
            label: "Options"
        },
        {
            glyph: "A",
            label: "Select"
        },
        {
            glyph: "B",
            label: "Back"
        }
    ]

    readonly property real margin: Theme.dp(64)
    readonly property real gridY: tabs.y + tabs.height + Theme.dp(24)

    focus: true

    SearchGames {
        id: matches
        sourceModel: api.allGames
        query: page.query
    }

    LibraryGames {
        id: sorted
        sourceModel: matches
        sortMode: page.sortMode
    }

    readonly property var groupList: api.gameGroups.slice()
    property bool groupsSeen: false
    onTabChanged: groupsSeen = true

    function focusZone() {
        if (tab === 1)
            groupGrid.forceActiveFocus();
        else
            softwareGrid.forceActiveFocus();
    }

    function act(id) {
        if (id === "search") {
            Sound.play("ok");
            shell.prompt({
                title: "Search",
                value: query,
                max: 32
            }, function (value) {
                if (value !== null) {
                    query = value;
                    softwareGrid.index = 0;
                }
            });
        } else if (id === "sort") {
            Sound.play("ok");
            shell.pick({
                title: "Sort",
                choices: sortNames,
                index: sortMode
            }, function (i) {
                if (i >= 0) {
                    sortMode = i;
                    softwareGrid.index = 0;
                }
            });
        }
    }

    onActiveFocusChanged: if (activeFocus)
        focusZone()

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isPrevPage(event)) {
            event.accepted = true;
            tabs.step(-1);
        } else if (api.keys.isNextPage(event)) {
            event.accepted = true;
            tabs.step(1);
        } else if (tab === 0 && (api.keys.isDetails(event) || api.keys.isFilters(event))) {
            event.accepted = true;
            act(api.keys.isDetails(event) ? "search" : "sort");
        }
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
        id: searchBar
        objectName: "searchBar"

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
            x: Theme.dp(62)
            anchors.verticalCenter: parent.verticalCenter
            // The header's network, clock and account sit at the right end.
            width: parent.width - x - Theme.dp(400)
            text: page.query !== "" ? page.query : "Search your library…"
            color: page.query !== "" ? Theme.text : Theme.textMuted
            elide: Text.ElideRight
            font.italic: page.query === ""
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Kit.Touch {
            action: ""
            direct: true
            onPicked: page.act("search")
        }
    }

    Tabs {
        id: tabs
        y: searchBar.height
        anchors.left: parent.left
        anchors.right: parent.right
        names: ["All Games " + sorted.count, "Collections " + page.groupList.length]
        onChanged: function (i) {
            page.tab = i;
            page.focusZone();
        }
    }

    TabSlide {
        id: tabSlide
        tab: page.tab
    }

    Label {
        anchors.right: parent.right
        anchors.rightMargin: page.margin
        y: tabs.y + tabs.height - height
        visible: tabSlide.shown === 0 && page.sortMode !== 0
        opacity: tabSlide.fade
        transform: Translate {
            x: tabSlide.shift * page.width
        }
        text: page.sortNames[page.sortMode]
        color: Theme.textSecondary
        font.pixelSize: Theme.sp(Theme.fontTiny)
    }

    SoftwareGrid {
        id: softwareGrid
        objectName: "grid"
        x: (parent.width - width) / 2
        y: page.gridY
        width: implicitWidth
        room: parent.width - page.margin * 2
        height: parent.height - y - Theme.dp(Theme.hintBarHeight)
        visible: page.tab === 0 || tabSlide.shown === 0
        opacity: tabSlide.shown === 0 ? tabSlide.fade : 0
        transform: Translate {
            x: tabSlide.shift * page.width
        }
        games: sorted
        addTile: page.query === ""
        escapesLeft: false
        focus: page.tab === 0
        onActivated: page.shell.push("pages/GamePage.qml", {
            gameId: current.id
        })
        onOptionsRequested: page.shell.gameMenu(current)
        onAddRequested: page.shell.push("pages/AddGamePage.qml", {})
    }

    SoftwareGrid {
        id: groupGrid
        objectName: "groupGrid"
        x: (parent.width - width) / 2
        y: page.gridY
        width: implicitWidth
        room: parent.width - page.margin * 2
        height: parent.height - y - Theme.dp(Theme.hintBarHeight)
        visible: page.tab === 1 || tabSlide.shown === 1
        opacity: tabSlide.shown === 1 ? tabSlide.fade : 0
        transform: Translate {
            x: tabSlide.shift * page.width
        }
        games: page.groupsSeen ? page.groupList : []
        groups: true
        escapesLeft: false
        focus: page.tab === 1
        onActivated: page.shell.push("pages/GroupPage.qml", {
            group: current.key,
            name: current.name
        })
    }
}
