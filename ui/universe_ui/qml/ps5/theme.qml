import QtQuick
import QtMultimedia
import "../core" as Base
import "core"
import "sound"
import "ui"
import "pages"
import "pages/Sections.js" as Sections
import "pages/Home.js" as Home
import "pages/Radio.js" as Radio
import "../kit" as Kit

Kit.Shell {
    id: root

    homePage: home
    pages: pages
    dialog: dialog
    sheet: sheet
    folder: folder
    chooser: popup
    splash: splash
    machine: "machine"
    restMode: "rest mode"
    restNotice: "Entering rest mode…"
    playLog: "play log"
    controllersPlace: "Settings › Controllers"
    titled: true

    // One sound for a switch, on or off.
    function play(sound) {
        Sound.play(sound === "deselect" ? "select" : sound);
    }

    function choose(title, items, done) {
        showMenu({
            title: title,
            items: items
        }, done);
    }
    function rechoose(items) {
        popup.refresh(items);
    }
    function choosePower(items, done) {
        showMenu({
            title: "Power",
            items: items,
            width: Theme.dp(650)
        }, done);
    }

    function closeQuestion(title) {
        return {
            message: "Close " + title + "?",
            detail: "Unsaved progress will be lost.",
            close: "Close Game"
        };
    }

    function pairingTitle(request) {
        return request.title + " · " + request.detail;
    }
    function pairingDetail(request) {
        return request.detail + (request.entered > 0 ? "\n\n" + request.entered + " typed" : "");
    }

    function resetHome() {
        home.reset();
    }
    function homeBack() {
        return home.back();
    }

    Component.onCompleted: {
        Sound.preload();
        // The search from home finds the sections before Settings has ever been opened.
        api.screens.search.sections = Sections.forSearch(api.system);
        if (api.boot.running)
            home.blank();
        else
            start();
    }

    // The startup animation done: the home builds itself up from black, as back from a game, or comes in at once after a skip.
    Connections {
        target: api.boot
        function onLanded(skipped) {
            home.rebuild();
            if (skipped)
                home.finishRebuild();
            root.start();
        }
    }

    Binding {
        target: Theme
        property: "vscale"
        value: root.height / 1080
    }

    readonly property var hints: dialog.open ? dialog.hints : sheet.open ? sheet.hints : popup.open ? popup.hints : folder.open ? folder.hints : launching ? [] : !onHome && topPage ? topPage.hints : home.hints
    // The console shows no button hints: the strip comes up only over what it never had, a pick's △ for all games among them.
    readonly property bool stripShown: !launching && !dialog.open && (popup.open ? popup.alt !== "" : sheet.open || folder.open || (!onHome && topPage !== null && topPage.strip === true))

    MediaPlayer {
        id: homeMusic

        readonly property bool musicEnabled: api.theme.homeMusic
        // Qt needs an audio renderer to advance an audio-only stream.
        readonly property bool shouldPlay: musicEnabled && (audioOutput !== null || audioBufferOutput !== null) && root.started && root.onHome && home.visible && home.activeFocus && !root.modal && !api.boot.running && api.focus.active && root.Window.active && root.Window.visibility !== Window.Hidden && root.Window.visibility !== Window.Minimized && api.home.shown === "launcher" && !api.home.open && !api.home.loading && !api.home.pending
        readonly property MediaDevices devices: MediaDevices {}
        readonly property AudioOutput sound: AudioOutput {
            device: homeMusic.devices.defaultAudioOutput
            volume: 0.28
            muted: !homeMusic.shouldPlay || api.home.muted
        }

        objectName: "homeMusic"
        loops: MediaPlayer.Infinite
        audioOutput: devices.audioOutputs.length > 0 ? sound : null

        function syncPlayback() {
            if (!musicEnabled)
                source = "";
            else if (shouldPlay) {
                if (source.toString() === "")
                    source = Qt.resolvedUrl("assets/sounds/home-music.wav");
                else if (mediaStatus !== MediaPlayer.LoadingMedia)
                    play();
            } else if (playbackState === MediaPlayer.PlayingState)
                pause();
        }

        onMusicEnabledChanged: syncPlayback()
        onShouldPlayChanged: syncPlayback()
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.LoadedMedia)
                syncPlayback();
        }
    }

    // A game picked on a page (the library, a search): home, its tile focused, its hero open, as the console's.
    function openGame(id) {
        if (!api.allGames.byId(id)) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        stack.clear();
        home.focusGame(id);
        home.down();
        Qt.callLater(focusTop);
    }

    // The console's Power panel, with Universe's own way out (in the Universe session, logging out) last.
    function powerItems() {
        var session = api.universe.currentSession;
        var can = api.system.actions;
        var playing = session && session.title ? session.title : "";
        return [
            {
                label: "Enter Rest Mode",
                glyph: "power",
                act: "suspend",
                detail: playing !== "" ? "Suspend the machine; " + playing + " waits where it is." : "Suspend the machine; everything waits where it is."
            },
            {
                label: "Turn Off",
                glyph: "ring",
                act: "power_off"
            },
            {
                label: "Restart",
                glyph: "restart",
                act: "reboot"
            }
        ].filter(function (i) {
            return can.indexOf(i.act) >= 0;
        }).concat(api.lock.available ? [
            {
                label: "Lock",
                glyph: "lock",
                act: "lock"
            }
        ] : []).concat([
            {
                label: api.system.session ? "Log Out" : "Quit Universe",
                glyph: "exit",
                act: api.system.session ? "logout" : "quit",
                detail: api.system.steam ? "Back to Steam, whose menu has the power options." : "",
                gap: can.length > 0
            }
        ]);
    }

    // { title, choices, icons, index, at, alt }: `done(i, all)`, -1 when cancelled; the value in force is ticked. `alt` names
    // what △ does instead: the pick for all the games a game's setting reaches, `all` then true.
    function pick(spec, done) {
        var icons = spec.icons || [];
        var current = spec.index !== undefined ? spec.index : -1;
        showMenu({
            title: spec.title,
            items: (spec.choices || []).map(function (c, i) {
                return {
                    label: c,
                    check: i === current,
                    icon: icons[i] || ""
                };
            }),
            index: Math.max(0, current),
            at: spec.at,
            alt: spec.alt || ""
        }, done);
    }
    function showMenu(spec, done) {
        popup.show(spec, after(done));
    }
    function gameOption(act, id) {
        var g = api.allGames.byId(id);
        if (!g)
            return;
        var title = g.title;
        if (act === "play")
            launch(g);
        else if (act === "resume")
            resume();
        else if (act === "close")
            closeSoftware(g);
        else if (act === "search")
            searchOn(g);
        else if (act === "update")
            api.updateGame(id);
        else if (act === "favourite") {
            g.favorite = !g.favorite;
            Sound.play("select");
            showToast(g.favorite ? "Added " + title + " to Favourites" : "Removed " + title + " from Favourites");
        } else if (act === "remove")
            dialogAsk({
                message: "Remove " + title + " from the library?",
                detail: "The install folder, the hours and the journal stay on disk.",
                buttons: ["Cancel", "Remove"],
                danger: 1
            }, function (k) {
                if (k === 1 && api.universe.remove(id, false))
                    root.showToast("Removed " + title + " from the library");
            });
        else if (Home.PAGES[act])
            push(Home.PAGES[act], {
                gameId: id
            });
    }

    Connections {
        target: api.screens.network
        // Under a pairing question these say so in a notice: a dialog would take the question's place.
        function onFailed(ssid, reason, message, action) {
            if (action === "forget")
                Base.Notices.fail("Could not forget " + ssid + (message ? ": " + message : ""));
            else if (reason === "password" && root.pairing)
                Base.Notices.fail("Could not connect to " + ssid + ": the password was not accepted");
            else if (reason === "password")
                root.dialogAsk({
                    message: "Could not connect to " + ssid,
                    detail: "The password was not accepted.",
                    buttons: ["Cancel", "Try Again"]
                }, function (i) {
                    if (i === 1)
                        Radio.askPassword(root, api.screens.network, ssid);
                });
            else
                Base.Notices.fail("Could not connect to " + ssid + (message ? ": " + message : ""));
        }
        function onJoined(ssid, connectivity) {
            Base.Notices.show("Connected to " + ssid + (connectivity === "full" ? "" : connectivity === "portal" ? " · sign in to it from a browser" : " · no internet"));
        }
        function onChecked(connectivity) {
            if (root.pairing) {
                Base.Notices.show(Radio.connectivityText(connectivity));
                return;
            }
            root.dialogAsk({
                message: "Test Internet Connection",
                detail: Radio.connectivityText(connectivity),
                buttons: ["OK"]
            }, null);
        }
    }

    Connections {
        target: api.system
        function onRadiosChanged() {
            api.screens.search.sections = Sections.forSearch(api.system);
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.ground
    }

    Item {
        id: homeLayer

        anchors.fill: parent
        opacity: (root.onHome || root.depth === 1 && root.topOverlay) && !root.launching ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durChrome
                easing.type: Easing.OutCubic
            }
        }

        HomePage {
            id: home
            objectName: "homePage"
            anchors.fill: parent
            shell: root
            focus: root.onHome
        }
    }

    Repeater {
        id: pages
        model: root.stack

        Loader {
            id: pageLoader

            readonly property bool isTop: index === root.depth - 1
            readonly property bool shown: isTop || index === root.depth - 2 && root.topOverlay

            property bool entered: false

            anchors.fill: parent
            source: model.source
            opacity: 0.0
            scale: !entered ? 1.02 : shown ? 1.0 : 0.985
            visible: opacity > 0.01
            focus: isTop

            Behavior on opacity {
                enabled: !api.screens.onboarding.resuming

                NumberAnimation {
                    duration: Theme.durPage
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on scale {
                enabled: !api.screens.onboarding.resuming

                NumberAnimation {
                    duration: Theme.durPage
                    easing.type: Easing.OutCubic
                }
            }

            Rectangle {
                anchors.fill: parent
                z: -1
                color: Theme.ground
                visible: !(pageLoader.item && pageLoader.item.overlay === true)
            }

            // Bound after creation, so a page settles in instead of appearing at full size and opacity.
            Component.onCompleted: {
                entered = true;
                opacity = Qt.binding(function () {
                    return shown && !root.launching ? 1.0 : 0.0;
                });
            }

            onLoaded: {
                item.shell = root;
                if ("args" in item)
                    item.args = JSON.parse(model.argsJson);
                if (isTop && !root.modal)
                    item.forceActiveFocus();
            }

            Connections {
                target: pageLoader.item
                ignoreUnknownSignals: true
                function onCloseRequested() {
                    Sound.play("back");
                    root.pop();
                }
            }
        }
    }

    HintBar {
        id: hintBar
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        z: 11.5
        hints: root.hints
        opacity: root.stripShown && root.hints.length > 0 ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durChrome
            }
        }
    }

    TextSheet {
        id: sheet
        objectName: "textSheet"
        anchors.fill: parent
        z: 10
    }

    Menu {
        id: popup
        objectName: "popup"
        z: 11
    }

    FolderSheet {
        id: folder
        objectName: "folder"
        shell: root
        z: 11
    }

    Dialog {
        id: dialog
        objectName: "dialog"
        z: 11
    }

    LaunchSplash {
        id: splash
        anchors.fill: parent
        z: 12
    }

    Toast {
        z: 13
    }

    Connections {
        target: api.home
        // A press opens the Control Center over the game (held, the host goes home); with no overlay window the host lands home itself.
        function onPressed() {
            if (root.launching || splash.running) {
                // The splash holds while the game loads: HOME raises the reduced Control Center over it.
                if (!splash.waiting)
                    return;
                if (api.home.open)
                    api.home.closeDock();
                else
                    api.home.openDock();
                return;
            }
            if (!root.sessionRunning) {
                if (!root.modal)
                    root.goHome();
                return;
            }
            if (api.home.shown !== "game") {
                if (!root.modal)
                    root.resume();
            } else if (api.home.open)
                api.home.closeDock();
            else
                api.home.openDock();
        }
        function onChanged() {
            var shown = api.home.shown;
            if (shown === "game" && root.lastShown !== "game")
                home.blank();
            else if (shown === "launcher" && root.lastShown === "game")
                root.landHome();
            root.lastShown = shown;
        }
    }

    property string lastShown: api.home.shown

    // Back from a game: no frame bridges the swap, so the home builds itself up from black, as the console's.
    function landHome() {
        var landing = api.home.takeLanding();
        stack.clear();
        home.rebuild();
        Qt.callLater(focusTop);
        openLanding(landing);
    }

    // What the dock asked for over the game: its details, trophies, captures, journal or log, or the Controllers page.
    function openLanding(landing) {
        if (landing === "controller") {
            push("pages/ControllersPage.qml", {});
            return;
        }
        var id = playingId;
        if (landing === "" || id === "")
            return;
        if (landing === "details") {
            home.focusGame(id);
            home.down();
            return;
        }
        var page = {
            achievements: "AchievementsPage",
            journal: "NewsPage",
            recordings: "MediaGalleryPage",
            screenshots: "MediaGalleryPage",
            sessions: "PlayLogPage"
        }[landing];
        if (page)
            push("pages/" + page + ".qml", {
                gameId: id
            });
    }
}
