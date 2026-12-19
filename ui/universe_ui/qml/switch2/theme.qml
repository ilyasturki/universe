import QtQuick
import "../core" as Base
import "core"
import "sound"
import "ui"
import "pages"

FocusScope {
    id: root

    focus: true

    Component.onCompleted: {
        Sound.preload();
        if (api.boot.running)
            blank();
        else
            start();
    }

    function start() {
        if (api.theme.takeLanding() === "themes")
            push("pages/SettingsPage.qml", {
                section: "themes"
            });
        else if (api.screens.onboarding.needed)
            push("pages/OnboardingPage.qml", {});
        else if (api.screens.changelog.pending.length > 0)
            push("pages/ChangelogPage.qml", {
                fresh: true
            });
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

    Binding {
        target: Base.Theme
        property: "software"
        value: root.GraphicsInfo.api === GraphicsInfo.Software
    }

    Binding {
        target: Base.Theme
        property: "covered"
        value: api.home.underGame || !api.focus.active
    }

    Binding {
        target: api.screens.controller
        property: "walkOffersPaused"
        value: root.settingUp || root.modal
    }

    // args travel as JSON: a library reload can delete a Game under a page, so pages carry ids.
    readonly property ListModel stack: ListModel {}
    readonly property int depth: stack.count
    readonly property bool onHome: depth === 0
    property string homeFocus: "home"
    property bool launching: false
    // The id of the game A on the HOME row would launch, "" for none, as tools/docs-media's Expect: asks.
    readonly property var returnLaunches: modal || !onHome || homeFocus !== "home" || sessionRunning ? null : home.currentGame ? String(home.currentGame.id) : ""
    readonly property bool modal: dialog.open || sheet.open || picker.open || folder.open || launching
    readonly property var session: api.universe.currentSession
    readonly property bool sessionRunning: session !== null && session !== undefined && session.session_id !== undefined
    property var pendingLaunch: null
    property bool quitAfterStop: false

    readonly property var barItems: [
        {
            id: "software",
            icon: "grid",
            color: Theme.barRed,
            label: "All Software",
            source: "pages/AllSoftwarePage.qml"
        },
        {
            id: "news",
            icon: "news",
            color: Theme.barGreen,
            label: "Journal",
            source: "pages/NewsPage.qml"
        },
        {
            id: "shop",
            icon: "shop",
            color: Theme.barOrange,
            label: "Install",
            source: "pages/InstallPage.qml"
        },
        {
            id: "album",
            icon: "album",
            color: Theme.barBlue,
            label: "Album",
            source: "pages/AlbumPage.qml"
        },
        {
            id: "controllers",
            icon: "controllers",
            color: Theme.barGrey,
            label: "Controllers",
            source: "pages/ControllersPage.qml"
        },
        {
            id: "settings",
            icon: "settings",
            color: Theme.barGrey,
            label: "System Settings",
            source: "pages/SettingsPage.qml"
        },
        {
            id: "power",
            icon: "power",
            color: Theme.barGrey,
            label: "Power"
        }
    ]

    readonly property Item topPage: pages.count > 0 && pages.itemAt(pages.count - 1) ? pages.itemAt(pages.count - 1).item : null
    readonly property bool settingUp: topPage !== null && topPage.objectName === "onboardingPage"
    readonly property bool topOverlay: topPage !== null && topPage.overlay === true
    readonly property var hints: dialog.open ? dialog.hints : sheet.open ? sheet.hints : picker.open ? picker.hints : folder.open ? folder.hints : !onHome && topPage ? topPage.hints : homeFocus === "bar" ? bottomBar.hints : homeFocus === "user" ? topBar.hints : home.hints

    function push(source, args) {
        stack.append({
            source: source,
            argsJson: JSON.stringify(args || {})
        });
        Qt.callLater(focusTop);
    }

    function pop() {
        if (depth === 0)
            return;
        stack.remove(depth - 1);
        Qt.callLater(focusTop);
    }

    function goHome() {
        if (depth === 0 || settingUp)
            return;
        Sound.play("home");
        stack.clear();
        homeFocus = "home";
        Qt.callLater(focusTop);
    }

    function focusTop() {
        var target = onHome ? (homeFocus === "bar" ? bottomBar : homeFocus === "user" ? topBar : home) : topPage;
        if (!modal && target)
            target.forceActiveFocus();
    }

    function openBar(item) {
        if (item.id === "power")
            askPower();
        else
            push(item.source, {});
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
                label: "Sleep Mode",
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

    function askPower() {
        var session = api.universe.currentSession;
        var items = powerItems();
        pick({
            title: "Power Options",
            choices: items.map(function (i) {
                return i.label;
            })
        }, function (i) {
            var act = i >= 0 ? items[i].act : "";
            if ((act === "quit" || act === "logout") && root.sessionRunning)
                dialogAsk({
                    message: act === "logout" ? "Log out?" : "Quit Universe?",
                    detail: root.session.title + " will be closed. Unsaved progress will be lost.",
                    buttons: ["Cancel", act === "logout" ? "Log Out" : "Quit"],
                    danger: 1,
                    index: 0
                }, function (k) {
                    if (k !== 1)
                        return;
                    // The game's unit outlives the launcher: Quit stops it first, Log Out ends the whole session.
                    if (act === "quit" && root.sessionRunning) {
                        root.quitAfterStop = true;
                        root.stopSession();
                    } else
                        Qt.quit();
                });
            else if (act === "quit" || act === "logout")
                Qt.quit();
            else if (act === "lock")
                api.lock.lock();
            else if (act === "suspend")
                api.system.run("suspend");
            else if (act === "reboot" || act === "power_off")
                confirmPower(act, session);
            else
                api.keys.dropHold();
        });
    }

    function confirmPower(act, session) {
        var restart = act === "reboot";
        dialogAsk({
            message: restart ? "Restart the system?" : "Turn off the system?",
            detail: session ? session.title + " will be closed. Unsaved progress will be lost." : "",
            buttons: ["Cancel", restart ? "Restart" : "Turn Off"],
            danger: 1,
            index: 0
        }, function (i) {
            if (i !== 1)
                return;
            Base.Notices.show(restart ? "Restarting…" : "Turning off…", "power");
            api.system.run(act);
        });
    }

    function after(done) {
        return function (v, all) {
            if (done)
                done(v, all);
            focusTop();
        };
    }

    function dialogAsk(spec, done) {
        dialog.show(spec, after(done));
    }
    function prompt(spec, done) {
        sheet.show(spec, after(done));
    }
    // `done(first, second)`, or `done(null)` when cancelled.
    function promptPair(spec, done) {
        sheet.showPair(spec, after(function (v) {
            done(v === null ? null : v[0], v === null ? "" : v[1]);
        }));
    }
    function pick(spec, done) {
        picker.show(spec, after(done));
    }

    function searchOn(game) {
        var sites = api.screens.links.sites(game.id);
        pick({
            title: "Search on",
            choices: sites.map(function (site) {
                return site.label;
            }),
            acts: sites.map(function (site) {
                return "search:" + site.id;
            })
        }, function (i) {
            if (i < 0)
                return;
            if (api.screens.links.open(sites[i].url) === "none")
                push("pages/LinkPage.qml", {
                    gameId: game.id,
                    site: sites[i]
                });
        });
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

    property var pairing: null
    // A question that came while another dialog or the keyboard was up: shown once that closes, so neither loses its answer.
    property bool pairingWaits: false

    function askPairing(request) {
        var bt = api.screens.bluetooth;
        if (pairing !== null && pairing.id === request.id) {
            pairing = request;
            if (request.kind === "display")
                dialog.detail = request.detail;
            return;
        }
        if (pairing === null && (dialog.open || sheet.open)) {
            pairingWaits = true;
            return;
        }
        pairingWaits = false;
        pairing = request;
        var answered = function () {
            var mine = root.pairing !== null && root.pairing.id === request.id;
            if (mine)
                root.pairing = null;
            return mine;
        };
        if (request.kind === "passkey" || request.kind === "pin") {
            prompt({
                title: request.title,
                value: "",
                numeric: request.kind === "passkey",
                max: request.kind === "passkey" ? 6 : 16
            }, function (v) {
                if (!answered())
                    return;
                if (v === null || v === "")
                    bt.answer(false);
                else
                    bt.answerText(v);
            });
            return;
        }
        var display = request.kind === "display";
        dialogAsk({
            message: request.title,
            detail: request.detail,
            buttons: display ? ["Cancel"] : ["Cancel", "Pair"]
        }, function (i) {
            if (answered())
                bt.answer(!display && i === 1);
        });
    }

    function resumePairing() {
        if (!pairingWaits || dialog.open || sheet.open)
            return;
        pairingWaits = false;
        var request = api.screens.bluetooth.request;
        if (request)
            askPairing(request);
    }

    function browse(spec, done) {
        folder.show(spec, after(done));
    }

    function menu(title, items, done) {
        pick({
            title: title,
            choices: items.map(function (i) {
                return i.label;
            }),
            acts: items.map(function (i) {
                return i.act;
            })
        }, function (i) {
            if (i >= 0)
                done(items[i].act);
        });
    }

    function componentOptions(ident, title) {
        var items = api.screens.components.actions(ident);
        if (items.length === 0) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        componentMenu(ident, items, title);
    }
    function componentMenu(ident, items, title) {
        menu(title, items.map(function (i) {
            return {
                label: i.label,
                act: i.action
            };
        }), function (action) {
            root.componentAction(ident, action);
        });
    }
    // The kind whose add-ons the picker lists while it is open, "" otherwise, and the items it shows.
    property string addonsShown: ""
    property var addonsItems: []
    function addonsChoices(kind) {
        addonsItems = api.screens.addons.items(kind);
        return addonsItems.map(function (i) {
            return i.detail ? i.label + " · " + i.detail : i.label;
        });
    }
    function addonsMenu(kind) {
        var addons = api.screens.addons;
        Sound.play("ok");
        addonsShown = kind;
        pick({
            title: "Add-ons",
            choices: addonsChoices(kind)
        }, function (i) {
            var ident = i >= 0 ? root.addonsItems[i].action : "";
            root.addonsShown = "";
            if (ident === "")
                return;
            var actions = addons.actions(ident);
            if (actions.length === 0)
                Sound.play("edge");
            else if (actions.length === 1)
                root.addonAction(ident, actions[0].action);
            else
                menu("", actions.map(function (i) {
                    return {
                        label: i.label,
                        act: i.action
                    };
                }), function (action) {
                    root.addonAction(ident, action);
                });
        });
    }
    function addonAction(ident, action) {
        var addons = api.screens.addons;
        var ask = addons.confirm(ident, action);
        if (!ask) {
            Sound.play("edge");
            return;
        }
        dialogAsk({
            message: ask.message,
            detail: ask.detail,
            buttons: [ask.no, ask.yes],
            danger: ask.danger === true ? 1 : -1
        }, function (i) {
            if (i === 1)
                Sound.play(addons.act(ident, action) ? "ok" : "edge");
        });
    }

    function componentAction(ident, action) {
        var components = api.screens.components;
        if (action === "versions") {
            componentMenu(ident, components.versionActions(ident), "Another version");
            return;
        }
        var ask = components.confirm(ident, action);
        if (!ask) {
            Sound.play(components.act(ident, action) ? "ok" : "edge");
            return;
        }
        dialogAsk({
            message: ask.message,
            detail: ask.detail,
            buttons: [ask.no, ask.yes],
            danger: action === "rollback" || action === "uninstall" || action.indexOf("remove:") === 0 ? 1 : -1
        }, function (i) {
            if (i === 1)
                Sound.play(components.act(ident, action) ? "ok" : "edge");
        });
    }

    function launch(game, from) {
        if (!game || launchScreen.running || api.home.pending)
            return;
        if (sessionRunning) {
            if (game.id === session.id) {
                resume();
                return;
            }
            var running = session.title;
            dialogAsk({
                message: "Close " + running + " and start " + game.title + "?",
                detail: "Unsaved progress in " + running + " will be lost.",
                buttons: ["Cancel", "Close and start"],
                danger: 1
            }, function (i) {
                if (i !== 1)
                    return;
                root.pendingLaunch = game;
                root.stopSession();
            });
            return;
        }
        Sound.play("launch");
        launching = true;
        launchScreen.begin(game, from);
    }

    function resume() {
        if (!sessionRunning) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        api.home.toGame();
    }

    function closeSoftware(game) {
        if (!sessionRunning) {
            Sound.play("edge");
            return;
        }
        dialogAsk({
            message: "Close the software?",
            detail: "Unsaved progress in " + session.title + " will be lost.",
            buttons: ["Cancel", "Close"],
            danger: 1
        }, function (i) {
            if (i === 1)
                root.stopSession();
        });
    }

    // The unit gets a SIGTERM, a second one after ~3 s: the notice covers the wait.
    function stopSession() {
        if (!sessionRunning)
            return;
        Base.Notices.show("Closing " + session.title + "…", "stop");
        api.home.stop();
    }

    function showToast(text) {
        Base.Notices.show(text);
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.ground
    }

    Item {
        id: homeLayer

        anchors.fill: parent
        opacity: root.onHome || root.depth === 1 && root.topOverlay ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            id: homeFade

            Swap {
                entering: homeFade.targetValue > 0.5
            }
        }

        TopBar {
            id: topBar
            objectName: "topBar"
            focus: root.onHome && root.homeFocus === "user"
            onActivated: root.push("pages/UserPage.qml", {})
            onEscapedDown: {
                root.homeFocus = "home";
                home.forceActiveFocus();
            }
            onPointed: root.homeFocus = "user"
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            opacity: root.chromeReveal
            transform: Translate {
                y: -(1 - root.chromeReveal) * Theme.dp(24)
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
            onEscapedDown: {
                root.homeFocus = "bar";
                bottomBar.forceActiveFocus();
            }
            onEscapedUp: {
                root.homeFocus = "user";
                topBar.forceActiveFocus();
            }
            onPointed: root.homeFocus = "home"
        }

        BottomBar {
            id: bottomBar
            objectName: "bottomBar"
            x: (parent.width - width) / 2
            y: Theme.dp(Theme.barY)
            items: root.barItems
            focus: root.onHome && root.homeFocus === "bar"
            opacity: root.chromeReveal
            transform: Translate {
                y: (1 - root.chromeReveal) * Theme.dp(24)
            }
            onActivated: function (item) {
                root.openBar(item);
            }
            onEscapedUp: {
                root.homeFocus = "home";
                home.forceActiveFocus();
            }
            onPointed: root.homeFocus = "bar"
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
            source: model.source
            opacity: 0.0
            visible: opacity > 0.01
            focus: isTop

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
                    Sound.play(root.depth === 1 ? "home" : "back");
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

    HintBar {
        id: hintBar
        objectName: "hintBar"
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        z: 11.5
        hints: root.hints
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
        onFinished: {
            root.launching = false;
            root.focusTop();
        }
        onFailed: function (game, message) {
            Base.Notices.fail("Could not start" + (game ? " " + game.title : "") + (message ? ": " + message : ""));
        }
    }

    Toast {
        z: 13
    }

    Connections {
        target: api.universe
        function onError(kind, message) {
            Base.Notices.fail(message);
            root.pendingLaunch = null;
            root.quitAfterStop = false;
        }
        function onNotice(message) {
            Base.Notices.show(message);
        }
        function onSessionEnded(sessionId, id, duration, end) {
            var game = api.allGames.byId(id);
            var minutes = Math.max(1, Math.round(duration / 60)) + " min";
            if (game && (end === "crashed" || end === "killed"))
                Base.Notices.fail(game.title + (end === "crashed" ? " crashed after " : " was killed after ") + minutes + ". See its Play Log.", "stop");
            else if (game)
                Base.Notices.show(game.title + " · " + minutes, "stop");
            if (root.quitAfterStop) {
                Qt.quit();
                return;
            }
            if (root.pendingLaunch)
                root.launch(root.pendingLaunch);
            root.pendingLaunch = null;
        }
    }

    Connections {
        target: api.screens.pendingJournals
        function onAppeared(session, title) {
            Base.Notices.show("Journal: writing " + title + "…", "journal:" + session);
        }
        function onResolved(session, id, state, text) {
            if (state === "failed")
                Base.Notices.fail("Journal failed: " + text, "journal:" + session);
            else
                Base.Notices.show((state === "deferred" ? "Journal put off: " : "Journal: ") + text, "journal:" + session);
        }
    }

    Connections {
        target: api.screens.addons
        function onMessage(text) {
            Base.Notices.show(text);
        }
        function onListingChanged() {
            if (root.addonsShown !== "" && picker.open)
                picker.refresh(root.addonsChoices(root.addonsShown));
        }
    }

    Connections {
        target: api.screens.components
        function onInstallProposed(gameId, component, name, version) {
            var ask = api.screens.components.question(component);
            var game = api.allGames.byId(gameId);
            root.dialogAsk({
                message: gameId ? "Install " + name + " " + version + " to play" + (game ? " " + game.title : "") + "?" : ask.message,
                detail: ask ? ask.detail : "",
                buttons: ["Not now", gameId ? "Install and play" : "Install"]
            }, function (i) {
                if (i === 1)
                    api.screens.components.installFor(gameId, component);
            });
        }
        function onReadyToLaunch(gameId) {
            var game = api.allGames.byId(gameId);
            if (game)
                root.launch(game);
        }
        function onMessage(text) {
            Base.Notices.show(text);
        }
    }

    Connections {
        target: api.screens.controller
        function onMacroNotice(text) {
            Base.Notices.show(text);
        }
        // A pad of a family never set up: the walk through its buttons, offered once.
        function onWalkOffered(family, name) {
            dialogAsk({
                message: "Set up the buttons of " + name + "?",
                detail: "Universe already knows this controller. Pressing each button in turn makes sure every one is where it should be. You can also do it later, from Controllers.",
                buttons: ["Not now", "Set up"]
            }, function (i) {
                if (i !== 1) {
                    api.screens.controller.declineWalk(family);
                    return;
                }
                if (root.topPage && root.topPage.startWalk)
                    root.topPage.startWalk();
                else
                    root.push("pages/ControllersPage.qml", {
                        walk: true
                    });
            });
        }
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
        target: dialog
        function onOpenChanged() {
            Qt.callLater(root.resumePairing);
        }
    }

    Connections {
        target: sheet
        function onOpenChanged() {
            Qt.callLater(root.resumePairing);
        }
    }

    Connections {
        target: api.screens.bluetooth
        function onRequestChanged() {
            var request = api.screens.bluetooth.request;
            if (request) {
                root.askPairing(request);
                return;
            }
            root.pairingWaits = false;
            var was = root.pairing;
            if (was === null)
                return;
            root.pairing = null;
            if ((was.kind === "passkey" || was.kind === "pin") && sheet.open)
                sheet.finish(null);
            else if (dialog.open)
                dialog.finish(-1);
        }
        function onDone(action, address) {
            if (action !== "pair")
                return;
            var d = api.screens.bluetooth.paired.find(function (p) {
                return p.address === address;
            });
            Base.Notices.show("Paired " + (d ? d.name : address));
        }
        // A no from the user, or BlueZ withdrawing its question, needs no notice.
        function onFailed(action, address, reason, message) {
            if (reason !== "canceled" && reason !== "rejected")
                Base.Notices.fail(action === "pair" ? "Could not pair: " + message : message);
        }
    }

    // B held: the way out from anywhere, the bar's own Power Options.
    Connections {
        target: api.keys
        function onCancelHeld() {
            if (!root.modal)
                askPower();
        }
    }

    Connections {
        target: api.system
        function onFailed(action, message) {
            Base.Notices.fail("Could not " + ({
                    suspend: "enter Sleep Mode",
                    reboot: "restart",
                    power_off: "turn off"
                })[action] + ": " + message, "power");
        }
        function onControlFailed(id, message) {
            Base.Notices.fail(message, "bolt");
        }
    }

    Connections {
        target: api.home
        // A tap: the host holds HOME back until its release, since a hold opens Quick Settings.
        function onPressed() {
            if (api.home.open) {
                api.home.closeDock();
                return;
            }
            if (!root.sessionRunning || root.launching)
                return;
            if (api.home.shown === "game") {
                if (root.depth === 0)
                    Sound.play("home");
                api.home.toLauncher();
                root.goHome();
            } else if (!root.modal) {
                root.resume();
            }
        }
    }

    Keys.onPressed: function (event) {
        if (root.modal) {
            event.accepted = true;
            if (root.launching && launchScreen.waiting && !event.isAutoRepeat && api.keys.isCancel(event)) {
                if (launchScreen.launchedSession === "") {
                    Base.Notices.show("Closing " + launchScreen.game.title + "…", "stop");
                    api.home.stop();
                }
                launchScreen.done();
            }
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isCancel(event)) {
            event.accepted = true;
            if (!root.onHome) {
                Sound.play(root.depth === 1 ? "home" : "back");
                root.pop();
            } else if (root.homeFocus === "bar" || root.homeFocus === "user") {
                Sound.play("back");
                root.homeFocus = "home";
                home.forceActiveFocus();
            } else {
                Sound.play("edge");
            }
            return;
        }
        if (api.keys.isMenu(event)) {
            event.accepted = true;
            root.goHome();
        }
    }
}
