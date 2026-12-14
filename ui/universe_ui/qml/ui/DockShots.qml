import QtQuick
import "../core"
import "../sound"

// ▼ from the dock's row: the playing game's screenshots over the whole frame, this session's first; LB RB its achievements.
FocusScope {
    id: panel

    property var session: null
    property bool open: false
    property bool lightbox: false
    // "shots" or "achievements"; the second only while `achievements` holds.
    property string tab: "shots"
    property bool achievements: false

    readonly property bool showsAchievements: achievements && tab === "achievements"
    readonly property var store: api.screens.shots
    readonly property var trophies: api.screens.dockAchievements
    readonly property var current: grid.current
    readonly property int count: grid.ordered.length
    readonly property int mine: grid.mine
    readonly property bool busy: confirm.open
    readonly property var tabHint: achievements ? [
        {
            glyph: "LB RB",
            label: showsAchievements ? "Screenshots" : "Achievements"
        }
    ] : []
    readonly property var hints: showsAchievements ? tabHint.concat([
        {
            glyph: "B",
            label: "Dock"
        }
    ]) : lightbox ? [
        {
            glyph: "dpad",
            label: "Previous / next"
        },
        {
            glyph: "B",
            label: "Close"
        }
    ] : [
        {
            glyph: "A",
            label: "View",
            dim: current === null
        },
        {
            glyph: "Y",
            label: "Remove",
            dim: current === null
        },
        {
            glyph: "B",
            label: "Dock"
        }
    ].concat(tabHint)

    signal closeRequested

    function load() {
        if (!session || !session.id)
            return;
        if (showsAchievements)
            trophies.load(session.id);
        else
            store.load(session.id);
    }

    function switchTab() {
        if (!achievements) {
            Sound.edge();
            return;
        }
        Sound.space();
        tab = showsAchievements ? "shots" : "achievements";
        list.index = 0;
        load();
    }

    function view() {
        if (!current) {
            Sound.edge();
            return;
        }
        Sound.enter();
        lightbox = true;
    }

    function remove() {
        if (!current) {
            Sound.edge();
            return;
        }
        var row = current;
        confirm.ask({
            message: "Remove this screenshot?",
            detail: row.dateText + ". The picture goes to the trash" + (row.hasJournal ? "; its journal entry keeps the rest." : "."),
            yes: "Trash the screenshot",
            no: "Keep it",
            index: 0
        }, function (yes) {
            if (yes)
                store.remove(row.gameId, row.name);
        });
    }

    function close() {
        Sound.cancel();
        lightbox = false;
        panel.closeRequested();
    }

    onOpenChanged: {
        if (open) {
            grid.index = 0;
            list.index = 0;
            lightbox = false;
            load();
            forceActiveFocus();
        } else
            trophies.unload();
    }

    onAchievementsChanged: if (!achievements && tab === "achievements")
        tab = "shots"

    onSessionChanged: if (open)
        load()

    Connections {
        target: panel.store
        function onRowsChanged() {
            if (grid.index >= grid.ordered.length)
                grid.index = Math.max(0, grid.ordered.length - 1);
        }
    }

    y: open ? 0 : height
    visible: y < height

    Behavior on y {
        Ease {
            duration: Theme.durScene
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.ground

        // Keeps the mouse off the dock beneath.
        HoverHandler {}
        TapHandler {}
    }

    Item {
        id: header

        anchors.top: parent.top
        anchors.topMargin: Theme.dp(44)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: grid.sideMargin
        anchors.rightMargin: grid.sideMargin
        height: title.height

        Text {
            id: title
            anchors.left: parent.left
            anchors.right: tabs.left
            anchors.rightMargin: Theme.dp(40)
            text: panel.session ? panel.session.title : ""
            color: Theme.text
            font.family: Theme.sans
            font.weight: Font.Bold
            font.pixelSize: Theme.sp(46)
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
        }

        Row {
            id: tabs

            anchors.right: parent.right
            anchors.verticalCenter: title.verticalCenter
            spacing: Theme.dp(40)
            visible: panel.achievements

            Repeater {
                model: [
                    {
                        id: "shots",
                        label: "Screenshots"
                    },
                    {
                        id: "achievements",
                        label: "Achievements"
                    }
                ]

                delegate: Text {
                    readonly property bool active: (modelData.id === "achievements") === panel.showsAchievements

                    text: modelData.label
                    color: active ? Theme.text : Theme.textTab
                    font.family: Theme.sans
                    font.weight: active ? Font.DemiBold : Font.Medium
                    font.pixelSize: Theme.sp(25)

                    Rectangle {
                        anchors.top: parent.bottom
                        anchors.topMargin: Theme.dp(8)
                        width: parent.width
                        height: Math.max(2, Theme.dp(3))
                        color: Theme.text
                        visible: parent.active
                    }

                    Pointer {
                        anchors.margins: -Theme.dp(12)
                        direct: true
                        radius: height / 2
                        onPicked: if (!parent.active)
                            panel.switchTab()
                    }
                }
            }
        }
    }

    AchievementList {
        id: list

        objectName: "dockAchievements"
        anchors.top: header.bottom
        anchors.topMargin: Theme.dp(34)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight)
        anchors.left: parent.left
        anchors.right: parent.right
        sideMargin: grid.sideMargin
        store: panel.trophies
        visible: panel.showsAchievements
    }

    ShotGrid {
        id: grid

        anchors.top: header.bottom
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight)
        anchors.left: parent.left
        anchors.right: parent.right
        topPadding: Theme.dp(34)
        rows: panel.store.rows
        since: panel.session && panel.session.started_at ? panel.session.started_at : ""
        active: panel.open && !panel.lightbox && !panel.showsAchievements
        visible: !panel.showsAchievements
    }

    Lightbox {
        anchors.fill: parent
        z: 4
        images: grid.ordered.map(function (r) {
            return r.url;
        })
        index: grid.index
        open: panel.lightbox
    }

    HintBar {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        sideMargin: grid.sideMargin
        hints: panel.busy ? confirm.hints : panel.hints
        z: 4
    }

    ConfirmDialog {
        id: confirm
        anchors.fill: parent
        z: 6
        onClosed: panel.forceActiveFocus()
    }

    Keys.onPressed: function (event) {
        if (!panel.open || confirm.open) {
            event.accepted = panel.open;
            return;
        }
        var arrow = event.key === Qt.Key_Left || event.key === Qt.Key_Right;
        var vertical = event.key === Qt.Key_Up || event.key === Qt.Key_Down;
        event.accepted = true;
        if (event.isAutoRepeat && !arrow && !vertical)
            return;
        if (api.keys.isPrevPage(event) || api.keys.isNextPage(event)) {
            if (!lightbox)
                switchTab();
            return;
        }
        if (showsAchievements) {
            var screen = api.keys.isScreenUp(event) ? -1 : api.keys.isScreenDown(event) ? 1 : 0;
            if (api.keys.isCancel(event))
                close();
            else if (event.key === Qt.Key_Up && list.index === 0 && !event.isAutoRepeat)
                close();
            else if (event.key === Qt.Key_Up)
                list.step(-1);
            else if (event.key === Qt.Key_Down)
                list.step(1);
            else if (screen)
                list.step(screen * list.perScreen);
            else
                Sound.edge();
            return;
        }
        if (lightbox) {
            if (api.keys.isCancel(event) || api.keys.isAccept(event)) {
                Sound.cancel();
                lightbox = false;
            } else if (arrow)
                grid.step(event.key === Qt.Key_Left ? -1 : 1);
            return;
        }
        if (api.keys.isAccept(event))
            view();
        else if (api.keys.isCancel(event))
            close();
        else if (api.keys.isFilters(event))
            remove();
        else if (arrow)
            grid.step(event.key === Qt.Key_Left ? -1 : 1);
        else if (vertical) {
            var up = event.key === Qt.Key_Up;
            if (!grid.stepLine(up ? -1 : 1)) {
                if (up)
                    close();
                else
                    Sound.edge();
            }
        }
    }
}
