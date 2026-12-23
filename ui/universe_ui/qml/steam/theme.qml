import QtQuick
import "../core" as Base
import "core"
import "sound"
import "ui"
import "pages"
import "../kit" as Kit

Kit.Shell {
    id: root

    pagesAhead: [
        Qt.resolvedUrl("pages/AllSoftwarePage.qml"),
        Qt.resolvedUrl("pages/GamePage.qml"),
        Qt.resolvedUrl("pages/InstallPage.qml"),
        Qt.resolvedUrl("pages/AlbumPage.qml"),
        Qt.resolvedUrl("pages/UserPage.qml"),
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
    chooser: picker
    splash: launchScreen
    settingsName: "Settings"
    focusTarget: drawer === "menu" ? mainMenu : drawer === "quick" ? quick : !onHome ? topPage : homeFocus === "user" ? topBar : home

    function play(sound) {
        Sound.play(sound);
    }

    function choose(title, items, done) {
        pick({
            title: title,
            choices: choices(items),
            acts: items.map(function (i) {
                return i.act;
            })
        }, done);
    }
    function choices(items) {
        return items.map(function (i) {
            return i.detail ? i.label + " · " + i.detail : i.label;
        });
    }

    function powerItems() {
        var can = api.system.actions;
        return [
            {
                label: api.system.session ? "Log Out" : "Quit Universe",
                act: api.system.session ? "logout" : "quit"
            },
            {
                label: "Lock",
                act: "lock"
            },
            {
                label: "Sleep",
                act: "suspend"
            },
            {
                label: "Restart",
                act: "reboot"
            },
            {
                label: "Turn Off",
                act: "power_off"
            }
        ].filter(function (i) {
            return i.act === "quit" || i.act === "logout" || (i.act === "lock" ? api.lock.available : can.indexOf(i.act) >= 0);
        });
    }
    function choosePower(items, done) {
        choose("Power Options", items, done);
    }

    function closeQuestion(title) {
        return {
            message: "Exit the game?",
            detail: "Unsaved progress in " + title + " will be lost.",
            close: "Exit"
        };
    }

    function resetHome() {
        homeFocus = "home";
        home.reset();
    }
    function homeBack() {
        if (homeFocus === "user") {
            Sound.play("back");
            homeFocus = "home";
            home.forceActiveFocus();
        } else {
            openDrawer("menu");
        }
        return true;
    }
    // "menu" from the left or "quick" from the right, over whatever page is up.
    property string drawer: ""
    onDrawerChanged: Qt.callLater(focusTop)

    // The first run has no menu behind it.
    readonly property bool setupUp: topPage !== null && topPage.objectName === "onboardingPage"

    function openDrawer(side) {
        if (setupUp)
            return;
        if (side === "quick" && drawer === "")
            quick.reset();
        else if (side === "menu" && drawer === "")
            mainMenu.index = 0;
        Sound.play("open");
        drawer = side;
    }
    function closeDrawer() {
        if (drawer === "")
            return;
        Sound.play("back");
        drawer = "";
    }

    readonly property var menuEntries: {
        var places = [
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
                id: "install",
                label: "Install",
                icon: "tag"
            },
            {
                id: "journal",
                label: "Journal",
                icon: "journal"
            },
            {
                id: "media",
                label: "Media",
                icon: "media"
            },
            {
                id: "downloads",
                label: "Downloads",
                icon: "download"
            },
            {
                id: "stats",
                label: "Stats",
                icon: "chart"
            },
            {
                id: "controllers",
                label: "Controllers",
                icon: "pad"
            },
            {
                id: "settings",
                label: "Settings",
                icon: "gear"
            },
            {
                id: "power",
                label: "Power",
                icon: "power"
            },
            {
                id: "quick",
                label: "Quick access",
                icon: "bolt"
            }
        ];
        if (!sessionRunning)
            return places;
        var game = api.allGames.byId(playingId);
        var own = [
            {
                id: "resume",
                label: "Resume game"
            },
            {
                id: "padSettings",
                label: "Controller settings"
            }
        ];
        if (game)
            own.push({
                id: "details",
                label: "View game details"
            });
        if (game && (game.achievementsTotal > 0 || game.achievementsNoted))
            own.push({
                id: "achievements",
                label: "Achievements"
            });
        own.push({
            id: "close",
            label: "Exit game"
        });
        return own.concat(places.map(function (p) {
            return Object.assign({}, p, {
                rail: true
            });
        }));
    }

    readonly property var menuPages: ({
            library: "pages/AllSoftwarePage.qml",
            install: "pages/AddGamePage.qml",
            journal: "pages/NewsPage.qml",
            media: "pages/AlbumPage.qml",
            downloads: "pages/InstallPage.qml",
            stats: "pages/UserPage.qml",
            controllers: "pages/ControllersPage.qml",
            settings: "pages/SettingsPage.qml",
            padSettings: "pages/ControllersPage.qml"
        })

    function menuPick(act) {
        if (act === "quick") {
            openDrawer("quick");
            return;
        }
        drawer = "";
        if (act === "resume") {
            resume();
        } else if (act === "close") {
            var game = api.allGames.byId(playingId);
            if (game)
                closeSoftware(game);
        } else if (act === "details" || act === "achievements") {
            gameAct(api.allGames.byId(playingId), act === "details" ? "info" : act);
        } else if (act === "power") {
            askPower();
        } else {
            if (depth > 0)
                goHome();
            else
                resetHome();
            if (act !== "home")
                push(menuPages[act], act === "downloads" ? {
                    tab: 1
                } : {});
        }
        Qt.callLater(focusTop);
    }

    // The game's context menu, from the home row and the game's page.
    function gameEntries(game) {
        var playing = sessionRunning && playingId === game.id;
        var out = playing ? [
            {
                label: "Resume",
                act: "resume"
            },
            {
                label: "Exit game",
                act: "close"
            }
        ] : [
            {
                label: game.playTime > 0 ? "Continue" : "Play",
                act: "start"
            }
        ];
        out.push({
            label: "View game details",
            act: "info"
        }, {
            label: game.favorite ? "Remove from Favourites" : "Add to Favourites",
            act: "favourite"
        });
        if (game.updateAction)
            out.push({
                label: "Update",
                act: "update"
            });
        if (game.achievementsTotal > 0 || game.achievementsNoted)
            out.push({
                label: "Achievements",
                act: "achievements",
                detail: game.achievementsNoted ? "" : game.achievementsUnlocked + " / " + game.achievementsTotal
            });
        return out.concat([
            {
                label: "Properties",
                act: "settings"
            },
            {
                label: "Recordings",
                act: "recordings"
            },
            {
                label: "Journal",
                act: "journal"
            },
            {
                label: "Play log",
                act: "log"
            },
            {
                label: "Manage files",
                act: "data"
            },
            {
                label: "Set artwork",
                act: "artwork"
            },
            {
                label: "Search on…",
                act: "search"
            },
            {
                label: "Remove from library…",
                act: "remove"
            }
        ]);
    }

    function gameMenu(game) {
        Sound.play("open");
        api.screens.achievements.prime(game.id, game.source, game.achievementsTotal);
        api.universe.checkVersions(game.id);
        menu(game.title, gameEntries(game), function (act) {
            gameAct(game, act);
        });
    }

    readonly property var gamePages: ({
            info: "pages/GamePage.qml",
            achievements: "pages/AchievementsPage.qml",
            settings: "pages/GameSettingsPage.qml",
            recordings: "pages/AlbumPage.qml",
            journal: "pages/NewsPage.qml",
            log: "pages/PlayLogPage.qml",
            data: "pages/DataPage.qml",
            artwork: "pages/ArtworkPage.qml"
        })

    function gameAct(game, act) {
        if (act === "start") {
            launch(game);
        } else if (act === "resume") {
            resume();
        } else if (act === "close") {
            Sound.play("ok");
            closeSoftware(game);
        } else if (gamePages[act]) {
            Sound.play("ok");
            push(gamePages[act], {
                gameId: game.id,
                tab: act
            });
        } else if (act === "update") {
            Sound.play("ok");
            api.updateGame(game.id);
        } else if (act === "favourite") {
            game.favorite = !game.favorite;
            Sound.play("select");
        } else if (act === "search") {
            Sound.play("ok");
            searchOn(game);
        } else if (act === "remove") {
            Sound.play("ok");
            var id = game.id, title = game.title, fromPage = !onHome;
            dialogAsk({
                message: "Remove " + title + " from the library?",
                detail: "The install folder, the hours and the journal stay on disk.",
                buttons: ["Cancel", "Remove"],
                danger: 1
            }, function (i) {
                if (i === 1) {
                    api.universe.remove(id, false);
                    if (fromPage)
                        pop();
                }
            });
        }
    }

    function playPop() {
        Sound.play(depth === 1 ? "home" : "back");
    }

    Component.onCompleted: {
        Sound.preload();
        if (api.boot.running)
            blank();
        else
            start();
    }

    // Under the startup animation: the ground alone, then the row slides in and the bars settle as it opens, all at once after a skip.
    property real rowReveal: 1.0
    property real chromeReveal: 1.0

    function blank() {
        rowReveal = 0;
        chromeReveal = 0;
    }

    Connections {
        target: api.boot
        function onLanded(skipped) {
            if (skipped) {
                revealAnim.stop();
                root.rowReveal = 1;
                root.chromeReveal = 1;
            } else {
                revealAnim.restart();
            }
            root.start();
        }
    }

    ParallelAnimation {
        id: revealAnim

        NumberAnimation {
            target: root
            property: "rowReveal"
            to: 1
            duration: 480
            easing.type: Easing.OutCubic
        }
        SequentialAnimation {
            PauseAnimation {
                duration: 240
            }
            NumberAnimation {
                target: root
                property: "chromeReveal"
                to: 1
                duration: 320
                easing.type: Easing.OutCubic
            }
        }
    }

    Binding {
        target: Theme
        property: "vscale"
        value: root.height / 1080
    }

    property string homeFocus: "home"
    // The id of the game A on the HOME row would launch, "" for none, as tools/docs-media's Expect: asks.
    readonly property var returnLaunches: modal || !onHome || homeFocus !== "home" || sessionRunning ? null : home.currentGame ? String(home.currentGame.id) : ""

    function statusAction(id) {
        if (id === "search")
            push("pages/SearchPage.qml", {});
        else if (id === "account")
            push("pages/UserPage.qml", {});
        else
            openDrawer("quick");
    }

    readonly property var launchHints: launchScreen.waiting ? [
        {
            glyph: "B",
            label: "Cancel"
        }
    ] : !onHome && topPage && topPage.launching === true ? [
        {
            glyph: "A",
            label: "Select"
        }
    ] : []
    readonly property var hints: launching && !dialog.open && !sheet.open && !picker.open ? launchHints : dialog.open ? dialog.hints : sheet.open ? sheet.hints : picker.open ? picker.hints : folder.open ? folder.hints : drawer === "menu" ? mainMenu.hints : drawer === "quick" ? quick.hints : !onHome && topPage ? topPage.hints : homeFocus === "user" ? topBar.hints : home.hints

    function pick(spec, done) {
        picker.show(spec, after(done));
    }

    function joinNetwork(n) {
        var wifi = api.screens.network;
        if (n.active) {
            forgetNetwork(n.ssid);
            return;
        }
        if (!n.joinable) {
            Sound.play("edge");
            Base.Notices.fail(n.ssid + " uses " + (n.security === "wep" ? "WEP" : "WPA Enterprise") + " security, which Universe does not set up: join it from a desktop's settings.");
            return;
        }
        if (wifi.needsPassword(n.ssid)) {
            askPassword(n.ssid);
            return;
        }
        Sound.play("ok");
        wifi.join(n.ssid, "");
    }

    function askPassword(ssid) {
        prompt({
            title: "Enter the password for " + ssid,
            value: "",
            secret: true,
            max: 63
        }, function (v) {
            if (v !== null && v !== "")
                api.screens.network.join(ssid, v);
        });
    }

    function forgetNetwork(ssid) {
        Sound.play("ok");
        dialogAsk({
            message: "Forget " + ssid + "?",
            detail: "This system will no longer connect to it on its own. Connecting again needs its password.",
            buttons: ["Cancel", "Forget"],
            danger: 1
        }, function (i) {
            if (i === 1)
                api.screens.network.forget(ssid);
        });
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.ground
    }

    property real drawerShade: drawer !== "" ? 1 : 0

    Behavior on drawerShade {
        Ease {
            duration: Theme.durDrawer
        }
    }

    Item {
        id: homeLayer

        anchors.fill: parent
        layer.enabled: !Theme.software && root.drawerShade > 0
        layer.effect: Blurred {
            amount: root.drawerShade
        }
        opacity: root.onHome || root.depth === 1 && root.topOverlay ? 1.0 : 0.0
        visible: opacity > 0.01
        scale: root.onHome || root.depth === 1 && root.topOverlay ? 1.0 : 0.95

        Behavior on scale {
            id: homeZoom

            Swap {
                entering: homeZoom.targetValue > 0.99
            }
        }

        Behavior on opacity {
            id: homeFade

            Swap {
                entering: homeFade.targetValue > 0.5
            }
        }

        HomePage {
            id: home
            objectName: "homePage"
            anchors.fill: parent
            opacity: root.rowReveal
            transform: Translate {
                x: (1 - root.rowReveal) * Theme.dp(80)
            }
            shell: root
            focus: root.onHome && root.homeFocus === "home"
            onEscapedUp: {
                root.homeFocus = "user";
                topBar.forceActiveFocus();
            }
            onPointed: root.homeFocus = "home"
        }
    }

    Repeater {
        id: pages
        model: root.stack

        Loader {
            id: pageLoader

            readonly property bool isTop: index === root.depth - 1
            readonly property bool shown: isTop || index === root.depth - 2 && root.topOverlay

            anchors.fill: parent
            layer.enabled: !Theme.software && root.drawerShade > 0
            layer.effect: Blurred {
                amount: root.drawerShade
            }
            source: model.source
            opacity: 0.0
            visible: opacity > 0.01
            focus: isTop
            onShownChanged: {
                if (item && item.overlay === true)
                    return;
                if (shown) {
                    shrink.stop();
                    grow.restart();
                } else {
                    grow.stop();
                    shrink.restart();
                }
            }

            NumberAnimation {
                id: shrink
                target: pageLoader
                property: "scale"
                to: 0.95
                duration: Theme.durPageOut
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curvePageOut
            }

            SequentialAnimation {
                id: grow

                PropertyAction {
                    target: pageLoader
                    property: "scale"
                    value: 0.95
                }
                PauseAnimation {
                    duration: Theme.durPageOut
                }
                NumberAnimation {
                    target: pageLoader
                    property: "scale"
                    to: 1
                    duration: Theme.durPageIn
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.curvePageIn
                }
            }

            Behavior on opacity {
                id: pageFade

                enabled: !api.screens.onboarding.resuming

                Swap {
                    entering: pageFade.targetValue > 0.5
                }
            }

            Rectangle {
                anchors.fill: parent
                z: -1
                color: Theme.ground
                visible: !(pageLoader.item && pageLoader.item.overlay === true)
            }

            // Bound after creation, so a page fades in instead of appearing at full opacity.
            Component.onCompleted: opacity = Qt.binding(function () {
                return shown ? 1.0 : 0.0;
            })

            onLoaded: {
                // An overlay is a modal: it fades in place, without the page's push.
                if (item.overlay === true) {
                    grow.stop();
                    scale = 1;
                }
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
                    root.playPop();
                    root.pop();
                }
            }
        }
    }

    Rectangle {
        id: chip

        readonly property bool shown: root.sessionRunning && hintBar.visible && !root.onHome
        property int elapsed: 0

        x: Theme.dp(160)
        y: parent.height - (Theme.dp(Theme.hintBarHeight) + height) / 2
        z: 11.6
        width: chipRow.width + Theme.dp(36)
        height: Theme.dp(50)
        radius: height / 2
        color: Theme.card
        border.width: 1
        border.color: Theme.hairline
        opacity: shown ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            Ease {
                duration: Theme.durQuick
            }
        }

        Timer {
            interval: 60000
            running: chip.shown
            repeat: true
            triggeredOnStart: true
            onTriggered: {
                var started = root.session && root.session.started_at ? Date.parse(root.session.started_at) : NaN;
                chip.elapsed = isNaN(started) ? 0 : Math.max(0, Math.round((Date.now() - started) / 1000));
            }
        }

        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: Theme.dp(12)

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(12)
                height: width
                radius: width / 2
                color: Theme.okGreen
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: (root.session && root.session.title ? root.session.title : "") + " · " + Math.max(1, Math.floor(chip.elapsed / 60)) + " min"
                font.pixelSize: Theme.sp(Theme.fontTiny)
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        z: 9
        color: Theme.scrim
        opacity: root.drawerShade
        visible: opacity > 0.001

        TapHandler {
            enabled: root.drawer !== ""
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onTapped: root.closeDrawer()
        }
    }

    MainMenu {
        id: mainMenu
        z: 9
        y: Theme.dp(Theme.topBarHeight)
        height: parent.height - y
        open: root.drawer === "menu"
        entries: root.menuEntries
        game: root.sessionRunning ? api.allGames.byId(root.playingId) : null
        current: root.depth === 0 ? "home" : Object.keys(root.menuPages).find(key => root.menuPages[key] === root.stack.get(0).source) || ""
        onPicked: function (act) {
            root.menuPick(act);
        }
        onSideways: root.openDrawer("quick")
        onCloseRequested: root.closeDrawer()
    }

    QuickAccess {
        id: quick
        z: 9
        anchors.right: parent.right
        y: Theme.dp(Theme.topBarHeight)
        height: parent.height - y
        open: root.drawer === "quick"
        gameRows: root.sessionRunning
        onSideways: root.openDrawer("menu")
        onCloseRequested: root.closeDrawer()
        onPicked: function (act) {
            if (act === "sleep") {
                root.drawer = "";
                api.system.run("suspend");
            }
        }
    }

    // One header for every screen, still while what is under it moves.
    TopBar {
        id: topBar
        objectName: "topBar"

        readonly property bool bare: root.topPage !== null && root.topPage.bare === true
        readonly property bool shown: root.launching || dialog.open && !bare || root.onHome || root.topPage !== null && !bare && root.topPage.ownHeader !== true
        property real presence: shown ? 1 : 0

        Behavior on presence {
            id: headerFade

            // Back at once: only a page without the header fades it, with the screen it leaves.
            NumberAnimation {
                duration: headerFade.targetValue > 0.5 ? 0 : Theme.durPageOut
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curvePageOut
            }
        }

        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        // Above the shade of a side menu and over the launch screen: the header stays lit.
        z: root.launching ? 12.5 : dialog.open ? 11.2 : root.drawerShade > 0 ? 9.5 : 0
        opacity: presence * root.chromeReveal
        visible: opacity > 0.01
        transform: Translate {
            y: -(1 - root.chromeReveal) * Theme.dp(24)
        }
        passive: !root.onHome
        searching: !root.onHome && root.topPage !== null && root.topPage.searchField === true
        focus: root.onHome && root.homeFocus === "user"
        onActivated: function (id) {
            root.statusAction(id);
        }
        onEscapedDown: {
            root.homeFocus = "home";
            home.forceActiveFocus();
        }
        onPointed: root.homeFocus = "user"
    }

    HintBar {
        id: hintBar
        objectName: "hintBar"
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        // Over the launch screen too.
        z: root.launching ? 12.3 : 11.5
        hints: root.hints
        menuLabel: root.setupUp ? "" : "Menu"
        onMenuTapped: {
            if (root.launching) {
                if (launchScreen.waiting)
                    api.home.openDock();
            } else if (root.drawer !== "")
                root.closeDrawer();
            else
                root.openDrawer("menu");
        }
        hairline: !root.onHome && !sheet.open && !(root.topPage && root.topPage.bare === true)
        visible: !(root.topPage && root.topPage.bare === true && !dialog.open && !sheet.open)
    }

    TextSheet {
        id: sheet
        objectName: "textSheet"
        anchors.fill: parent
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight)
        z: 10
    }

    Picker {
        id: picker
        objectName: "picker"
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

    LaunchScreen {
        id: launchScreen
        anchors.fill: parent
        z: 12
    }

    Toast {
        z: 13
    }

    Connections {
        target: api.screens.network
        // Under a pairing question these say so in a notice: a dialog would take the question's place.
        function onFailed(ssid, reason, message) {
            if (reason !== "password" || root.pairing !== null) {
                Base.Notices.fail(reason === "password" ? "Could not connect to " + ssid + ": the password was not accepted" : message !== "" ? message : "Could not connect to " + ssid);
                return;
            }
            root.dialogAsk({
                message: "Could not connect to " + ssid,
                detail: "The password was not accepted.",
                buttons: ["Cancel", "Try Again"]
            }, function (i) {
                if (i === 1)
                    root.askPassword(ssid);
            });
        }
        function onJoined(ssid, connectivity) {
            if (connectivity === "full")
                Base.Notices.show("Connected to " + ssid);
            else
                Base.Notices.fail("Connected to " + ssid + (connectivity === "portal" ? ", which wants a sign-in from a web browser" : ", without access to the internet"));
        }
        function onChecked(connectivity) {
            var detail = ({
                    full: "Connected to the internet.",
                    limited: "Connected to the network, without access to the internet.",
                    portal: "The network wants a sign-in from a web browser first.",
                    none: "Not connected to the internet."
                })[connectivity] || "The test could not run.";
            if (root.pairing !== null) {
                Base.Notices.show(detail);
                return;
            }
            root.dialogAsk({
                message: "Connection Test",
                detail: detail,
                buttons: ["OK"]
            }, null);
        }
    }

    Connections {
        target: api.screens.bluetooth
        function onDone(action, address) {
            if (action !== "pair")
                return;
            var d = api.screens.bluetooth.paired.find(function (p) {
                return p.address === address;
            });
            Base.Notices.show("Paired " + (d ? d.name : address));
        }
    }

    property string lastShown: api.home.shown

    // What the in-game menu asked for, once the launcher is back up.
    function openLanding(landing) {
        if (landing === "")
            return;
        goHome();
        if (landing === "controller") {
            push("pages/ControllersPage.qml", {});
        } else if (landing === "library") {
            push("pages/AllSoftwarePage.qml", {});
        } else if (landing === "settings") {
            push("pages/SettingsPage.qml", {});
        } else if (landing === "assistant") {
            push("pages/FormPage.qml", {
                module: "assistant"
            });
        } else if (playingId !== "") {
            var page = {
                details: "GamePage",
                achievements: "AchievementsPage",
                screenshots: "AlbumPage",
                recordings: "AlbumPage",
                journal: "NewsPage",
                sessions: "PlayLogPage"
            }[landing];
            if (page)
                push("pages/" + page + ".qml", {
                    gameId: playingId
                });
        }
    }

    Connections {
        target: api.home
        // HOME is the console's STEAM button: the main menu here, the in-game one over a game.
        function onPressed() {
            if (api.home.open) {
                api.home.closeDock();
            } else if (root.launching) {
                if (launchScreen.waiting)
                    api.home.openDock();
            } else if (root.sessionRunning && api.home.shown === "game") {
                api.home.openDock();
            } else if (!root.modal) {
                if (root.drawer !== "")
                    root.closeDrawer();
                else
                    root.openDrawer("menu");
            }
        }
        function onChanged() {
            var shown = api.home.shown;
            if (shown === "launcher" && root.lastShown === "game") {
                root.drawer = "";
                root.openLanding(api.home.takeLanding());
            }
            root.lastShown = shown;
        }
    }
}
