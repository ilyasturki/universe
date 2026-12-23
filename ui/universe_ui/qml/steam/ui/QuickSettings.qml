import QtQuick
import "../core"
import "../sound"

// Over the running game: the main menu from the left, the quick access menu from the right.
FocusScope {
    id: qs
    objectName: "quickSettings"

    // A launch the core has not made a session of yet stands in: its id and title alone.
    readonly property var session: api.universe.currentSession || api.home.pending
    readonly property bool open: api.home.open
    readonly property bool shown: open && !quick.hidden
    readonly property bool loading: api.home.loading
    // "menu" or "quick"
    property string side: "menu"
    property alias group: quick.group
    property alias zone: quick.zone
    property alias index: quick.index
    readonly property alias rows: quick.rows
    readonly property alias vals: quick.vals

    readonly property var entries: {
        var own = [
            {
                id: "resume",
                label: "Resume game"
            }
        ];
        var game = session ? api.allGames.byId(session.id) : null;
        if (!loading)
            own.push({
                id: "controller",
                label: "Controller settings"
            }, {
                id: "details",
                label: "View game details"
            });
        if (!loading && game && (game.achievementsTotal > 0 || game.achievementsNoted))
            own.push({
                id: "achievements",
                label: "Achievements"
            });
        if (!loading)
            own.push({
                id: "screenshots",
                label: "Screenshots"
            }, {
                id: "ask",
                label: "Ask"
            });
        own.push({
            id: "exit",
            label: "Exit game"
        });
        return own.concat([
            {
                id: "home",
                label: "Home",
                icon: "home",
                section: ""
            },
            {
                id: "library",
                label: "Library",
                icon: "grid"
            },
            {
                id: "settings",
                label: "Settings",
                icon: "gear"
            },
            {
                id: "quick",
                label: "Quick access",
                icon: "bolt"
            }
        ].map(function (place) {
            place.rail = true;
            return place;
        }));
    }

    focus: true

    function act(id) {
        if (id === "resume") {
            api.home.closeDock();
        } else if (id === "ask") {
            api.ask.openPanel();
        } else if (id === "quick") {
            showQuick();
        } else if (id === "home") {
            api.home.toLauncher();
        } else if (id === "exit") {
            dialog.show({
                message: "Exit game?",
                detail: "Unsaved progress in " + (session ? session.title : "the game") + " will be lost.",
                buttons: ["Cancel", "Exit game"],
                danger: 1,
                index: 0
            }, function (i) {
                if (i === 1)
                    api.home.stop();
                else
                    menu.forceActiveFocus();
            });
        } else {
            api.home.toLauncher(id);
        }
    }

    function showQuick() {
        side = "quick";
        quick.zone = "panel";
        quick.forceActiveFocus();
    }

    function showMenu() {
        Sound.play("tick");
        side = "menu";
        menu.forceActiveFocus();
    }

    function back() {
        Sound.play("back");
        api.home.closeDock();
    }

    onOpenChanged: {
        if (!open) {
            dialog.open = false;
            return;
        }
        quick.reset();
        menu.index = 0;
        side = loading ? "quick" : "menu";
        Sound.play("open");
        (loading ? quick : menu).forceActiveFocus();
    }
    onSideChanged: if (open)
        (side === "quick" ? quick : menu).forceActiveFocus()

    Connections {
        target: api.home
        function onScreenshotGrabbed() {
            quick.hidden = false;
        }
        function onScreenshotTaken(path) {
            quick.hidden = false;
        }
    }

    Timer {
        id: shotTimer
        interval: Theme.durDrawer + 60
        onTriggered: api.home.screenshot()
    }

    Binding {
        target: Theme
        property: "vscale"
        value: qs.height / 1080
        when: qs.height > 0
        restoreMode: Binding.RestoreNone
    }

    Item {
        id: band
        objectName: "quickSettingsBand"

        anchors.fill: parent
        opacity: qs.shown ? 1.0 : 0.0
        visible: opacity > 0.001

        // A click on the game behind, or a right click anywhere, closes it.
        TapHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onTapped: qs.back()
        }

        Behavior on opacity {
            SequentialAnimation {
                NumberAnimation {
                    duration: Theme.durDrawer
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.curveOut
                }
                ScriptAction {
                    script: if (!qs.open)
                        api.home.dockClosed()
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.scrim
        }

        MainMenu {
            id: menu

            y: header.height
            height: parent.height - y
            open: qs.shown && qs.side === "menu"
            entries: qs.entries
            game: qs.session ? api.allGames.byId(qs.session.id) : null
            title: qs.session && qs.session.title ? qs.session.title : ""
            onPicked: function (act) {
                qs.act(act);
            }
            onSideways: qs.showQuick()
            onCloseRequested: qs.back()
        }

        QuickAccess {
            id: quick

            anchors.right: parent.right
            y: header.height
            height: parent.height - y
            open: qs.shown && qs.side === "quick"
            gameRows: !qs.loading
            overGame: true
            alone: api.home.overlayOnly
            onSideways: qs.showMenu()
            onCloseRequested: qs.back()
            onPicked: function (act) {
                if (act === "shot") {
                    quick.hidden = true;
                    shotTimer.restart();
                } else if (act === "controller") {
                    api.home.toLauncher("controller");
                } else if (act === "sleep") {
                    api.home.closeDock();
                    api.system.run("suspend");
                }
            }
        }

        Rectangle {
            anchors.fill: header
            color: Theme.footer
        }

        TopBar {
            id: header
            objectName: "topBar"
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            passive: true
        }
    }

    Dialog {
        id: dialog
        anchors.fill: parent
    }

    HintBar {
        objectName: "hintBar"
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        z: 1
        opacity: band.opacity
        visible: band.visible
        menuLabel: ""
        hints: dialog.open ? dialog.hints : qs.side === "quick" ? quick.hints : menu.hints
    }
}
