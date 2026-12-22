import QtQuick
import "../core" as Base
import "core"
import "sound"
import "ui"
import "pages"
import "pages/Sections.js" as Sections
import "pages/GameActions.js" as GameActions
import "../kit" as Kit
import "../kit/Radio.js" as Radio

Kit.Shell {
    id: root

    homePage: home
    pages: pages
    dialog: dialog
    sheet: sheet
    folder: folder
    chooser: popup
    splash: splash
    machine: "system"
    restMode: "standby"
    restNotice: "Turning the system to standby…"
    playLog: "play log"
    controllersPlace: "Settings › Accessory Settings"
    settingsName: "Settings"
    titled: true
    readonly property bool menuUp: popup.open

    function play(sound) {
        Sound.play(sound === "deselect" ? "select" : sound);
    }

    function choose(title, items, done) {
        showMenu({
            title: title,
            items: items
        }, done);
    }

    function closeQuestion(title) {
        return {
            message: "Do you want to quit " + title + "?",
            detail: "Unsaved progress will be lost.",
            close: "Quit Game"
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
        // Compiled ahead: a first open would stall the slide into it.
        ["SoftwareInfoPage", "LibraryPage", "SettingsPage"].forEach(function (name) {
            Qt.createComponent("pages/" + name + ".qml", Component.Asynchronous);
        });
        api.screens.search.sections = Sections.forSearch(api.system);
        if (api.boot.running)
            home.blank();
        else
            start();
    }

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
    Binding {
        target: Theme
        property: "hscale"
        value: root.width / 1920
    }

    readonly property var hints: dialog.open ? dialog.hints : sheet.open ? sheet.hints : popup.open ? popup.hints : folder.open ? folder.hints : launching ? [] : !onHome && topPage ? topPage.hints : home.hints

    function powerItems() {
        var session = api.universe.currentSession;
        var can = api.system.actions;
        var playing = session && session.title ? session.title : "";
        return [
            {
                label: "Turn Off System",
                glyph: "power",
                act: "power_off"
            },
            {
                label: "Restart System",
                glyph: "refresh",
                act: "reboot"
            },
            {
                label: "Standby",
                glyph: "power",
                act: "suspend",
                detail: playing !== "" ? playing + " waits where it is." : ""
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
                glyph: "back",
                act: api.system.session ? "logout" : "quit",
                detail: api.system.steam ? "Back to Steam, whose menu has the power options." : "",
                gap: can.length > 0
            }
        ]);
    }

    // { title, choices, icons, index, alt }: `done(i, all)`, -1 when cancelled; the value in force is ticked. `alt` names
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
            alt: spec.alt || ""
        }, done);
    }
    function showMenu(spec, done) {
        popup.show(spec, after(done));
    }

    function openGame(id) {
        if (!api.allGames.byId(id)) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        stack.clear();
        home.focusGame(id);
        Qt.callLater(focusTop);
    }

    function openInfo(id) {
        push("pages/SoftwareInfoPage.qml", {
            gameId: id
        });
    }

    function gameMenu(id, more, picked) {
        var g = api.allGames.byId(id);
        if (!g || g.installing) {
            Sound.play("edge");
            return;
        }
        var items = GameActions.options(g, id === playingId).concat(more || []);
        showMenu({
            title: g.title,
            items: items
        }, function (i) {
            if (i < 0)
                return;
            var act = items[i].act;
            if (i >= items.length - (more || []).length)
                picked(act);
            else
                gameOption(act, id);
        });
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
            showToast(g.favorite ? "Added " + title + " to Favorites" : "Removed " + title + " from Favorites");
        } else if (act === "remove")
            dialogAsk({
                message: "Do you want to remove " + title + " from the library?",
                detail: "The install folder, the hours and the journal stay on disk.",
                buttons: ["Cancel", "Remove"],
                danger: 1
            }, function (k) {
                if (k === 1 && api.universe.remove(id, false))
                    root.showToast("Removed " + title + " from the library");
            });
        else if (GameActions.PAGES[act])
            push(GameActions.PAGES[act], {
                gameId: id
            });
    }

    function run(act, entry) {
        if (act === "power")
            askPower();
        else if (act === "lock")
            api.lock.lock();
        else if (act === "stats")
            push("pages/StatsPage.qml", {});
        else if (act === "section")
            push(entry.page !== undefined && entry.page !== "" ? entry.page : "pages/SettingsPage.qml", {
                section: entry.section
            });
        else if (act === "trophies")
            push("pages/AchievementsPage.qml", {});
        else if (act === "library")
            push("pages/LibraryPage.qml", {});
        else if (act === "add")
            push("pages/AddGamePage.qml", {});
        else if (act === "gallery")
            push("pages/MediaGalleryPage.qml", {
                tab: entry.tab
            });
        else if (act === "store" || act === "downloads")
            push("pages/InstallPage.qml", {
                tab: act
            });
        else if (act === "media")
            push("pages/MediaGalleryPage.qml", {
                tab: entry.media.kind,
                path: entry.media.path,
                session: entry.media.session
            });
        else if (act === "journal")
            push("pages/NewsPage.qml", {});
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

    Wave {
        objectName: "wave"
        running: !root.sessionRunning && !Theme.covered
        anchors.fill: parent
    }

    Item {
        id: homeLayer

        anchors.fill: parent
        visible: opacity > 0.01

        states: State {
            name: "away"
            when: !root.onHome || root.launching

            PropertyChanges {
                homeLayer.opacity: 0
            }
        }

        transitions: [
            Transition {
                to: "away"
                enabled: !api.screens.onboarding.resuming

                NumberAnimation {
                    property: "opacity"
                    duration: Theme.durSlide
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.slide
                }
            },
            Transition {
                from: "away"
                enabled: !api.screens.onboarding.resuming

                NumberAnimation {
                    property: "opacity"
                    // The page left behind is gone at once: from nothing would show a bare wave.
                    from: 0.35
                    duration: Theme.durSlide
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.slide
                }
            }
        ]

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

            required property int index
            required property string source
            required property string argsJson
            readonly property bool isTop: index === root.depth - 1

            property bool entered: false

            width: root.width
            height: root.height
            x: entered && isTop ? 0 : -Theme.dp(60)
            opacity: entered && isTop && !root.launching ? 1.0 : 0.0
            visible: opacity > 0.01
            focus: isTop

            Behavior on x {
                enabled: !api.screens.onboarding.resuming

                NumberAnimation {
                    duration: Theme.durSlide
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.slide
                }
            }

            Behavior on opacity {
                enabled: !api.screens.onboarding.resuming

                NumberAnimation {
                    duration: Theme.durSlide
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.slide
                }
            }

            Component.onCompleted: {
                setSource(Qt.resolvedUrl(source));
                entered = true;
            }

            onLoaded: {
                item.shell = root;
                if ("args" in item)
                    item.args = JSON.parse(argsJson);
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
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        z: 11.5
        hints: root.hints
        visible: root.hints.length > 0
    }

    TextSheet {
        id: sheet
        objectName: "textSheet"
        anchors.fill: parent
        z: 10
    }

    OptionsPanel {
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
        function onPressed() {
            if (root.launching || splash.running) {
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

    function landHome() {
        var landing = api.home.takeLanding();
        stack.clear();
        home.rebuild();
        Qt.callLater(focusTop);
        openLanding(landing);
    }

    function openLanding(landing) {
        if (landing === "controller") {
            push("pages/ControllersPage.qml", {});
            return;
        }
        if (landing === "assistant") {
            push("pages/FormPage.qml", {
                module: "assistant"
            });
            return;
        }
        var id = playingId;
        if (landing === "" || id === "")
            return;
        if (landing === "details") {
            openInfo(id);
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
