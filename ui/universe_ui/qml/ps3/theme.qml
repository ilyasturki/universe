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

    pagesAhead: [
        Qt.resolvedUrl("pages/SoftwareInfoPage.qml"),
        Qt.resolvedUrl("pages/LibraryPage.qml"),
        Qt.resolvedUrl("pages/InstallPage.qml"),
        Qt.resolvedUrl("pages/MediaGalleryPage.qml"),
        Qt.resolvedUrl("pages/StatsPage.qml"),
        Qt.resolvedUrl("pages/SettingsPage.qml"),
        Qt.resolvedUrl("pages/AddGamePage.qml"),
        Qt.resolvedUrl("pages/GameSettingsPage.qml"),
        Qt.resolvedUrl("pages/FormPage.qml")
    ]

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
    readonly property string infoPage: "pages/SoftwareInfoPage.qml"
    readonly property string topSource: depth > 0 ? stack.get(depth - 1).source : ""
    // The cross goes aside for a page that keeps its icon, and fades in place under any other.
    readonly property bool drilled: ["Achievements", "AddGame", "Artwork", "ArtworkSlot", "Controllers", "Data", "Install", "Library", "MediaGallery", "News", "PlayLog", "Settings", "SettingsSearch", "Stats", "Storage"].indexOf(topSource.slice(6, -8)) >= 0
    // The game's icon is on the information page, or on its way back.
    readonly property bool iconAway: topSource === infoPage || parting !== null && parting.page === infoPage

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

    readonly property var returnLaunches: modal || !onHome || sessionRunning ? null : home.currentGame ? String(home.currentGame.id) : ""

    // `acts`: false on a page whose row does nothing, which then offers no A.
    readonly property var hints: dialog.open ? dialog.hints : sheet.open ? sheet.hints : popup.open ? popup.hints : folder.open ? folder.hints : launching ? [] : !onHome && topPage ? topPage.acts === false ? topPage.hints.filter(h => h.glyph !== "A") : topPage.hints : home.hints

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
        push(infoPage, {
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

        opacity: root.onHome && !root.launching ? 1 : 0

        Behavior on opacity {
            enabled: !api.screens.onboarding.resuming

            NumberAnimation {
                duration: root.launching ? Theme.durSlide : Theme.durFade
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

    Item {
        id: pageLayer

        anchors.fill: parent
    }

    Repeater {
        id: pages
        model: root.stack
        onItemRemoved: (index, slot) => root.part(slot.stage)

        Item {
            required property int index
            required property string source
            required property string argsJson
            property Item stage: null
            readonly property Item item: stage ? stage.item : null

            Component.onCompleted: stage = root.stageOf(source, argsJson, index)
        }
    }

    // The page that slides out after it left the stack.
    property Item parting: null

    function stageOf(page, argsJson, index) {
        var old = parting;
        parting = null;
        if (old && old.page === page && old.argsJson === argsJson && old.item.resumable === true) {
            old.index = index;
            old.leaving = false;
            return old;
        }
        var again = old !== null && old.page === page;
        var made = stageMaker.createObject(pageLayer, {
            page: page,
            argsJson: argsJson,
            index: index,
            late: again
        });
        if (old)
            old.destroy();
        return made;
    }

    function part(stage) {
        if (parting)
            parting.destroy();
        parting = null;
        if (!stage.item || !stage.isTop && stage.opacity < 0.01 || api.screens.onboarding.resuming) {
            stage.destroy();
            return;
        }
        parting = stage;
        stage.leaving = true;
        stage.rest();
    }

    Component {
        id: stageMaker

        Loader {
            id: stage

            required property string page
            required property string argsJson
            required property int index
            // The one it replaces unloads the store they share when it is destroyed, after this turn.
            required property bool late
            readonly property bool isTop: !leaving && index === root.depth - 1
            readonly property bool flies: page === root.infoPage
            property bool arrived: false
            property bool leaving: false
            property real slid: arrived && !leaving ? 1 : 0

            function load() {
                setSource(Qt.resolvedUrl(page));
                arrived = true;
            }

            function rest() {
                if (!leaving || slid > 0 && opacity > 0.01)
                    return;
                if (root.parting === stage)
                    root.parting = null;
                destroy();
            }

            width: root.width
            height: root.height
            z: index
            x: flies || arrived && (isTop || root.topSource === root.infoPage) ? 0 : -Theme.dp(60)
            opacity: root.launching ? 0 : flies && (isTop || leaving) || arrived && isTop ? 1 : 0
            visible: opacity > 0.01
            enabled: !leaving
            focus: isTop

            Behavior on slid {
                enabled: !api.screens.onboarding.resuming

                NumberAnimation {
                    duration: Theme.durSlide
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.slide
                }
            }

            Behavior on x {
                id: drift
                enabled: !api.screens.onboarding.resuming

                SequentialAnimation {
                    PauseAnimation {
                        duration: drift.targetValue === 0 ? Theme.durLag : 0
                    }
                    NumberAnimation {
                        duration: Theme.durSlide
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.slide
                    }
                }
            }

            Behavior on opacity {
                id: fade
                enabled: !api.screens.onboarding.resuming && !stage.flies

                SequentialAnimation {
                    PauseAnimation {
                        duration: fade.targetValue === 1 ? Theme.durLag : 0
                    }
                    NumberAnimation {
                        duration: Theme.durWords
                    }
                }
            }

            onSlidChanged: rest()
            onOpacityChanged: rest()
            Component.onCompleted: late ? Qt.callLater(load) : load()

            onLoaded: {
                item.shell = root;
                if ("args" in item)
                    item.args = JSON.parse(argsJson);
                if (isTop && !root.modal)
                    item.forceActiveFocus();
            }

            Connections {
                target: stage.leaving ? null : stage.item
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
