import QtQuick
import "../core" as Base

// The root of a console look's theme.qml: the page stack, the questions, and what the app asks for from anywhere (a launch,
// a pairing, an install, the power). The look draws the items it is given here and overrides the functions of the first block.
FocusScope {
    id: root

    // Not `home`: beside it QML leaves `onHome` unbound.
    required property Item homePage
    required property Repeater pages
    required property Item dialog
    required property Item sheet
    required property Item folder
    // The list picker or menu `choose` opens.
    required property Item chooser
    // The launch poster: `running`, `waiting`, `launchedSession`, `begin(game, from)`, `done()`.
    required property Item splash

    property Item focusTarget: onHome ? homePage : topPage
    // The console's own words.
    property string machine: "system"
    property string restMode: "Sleep Mode"
    property string restNotice: ""
    property string playLog: "Play Log"
    property string controllersPlace: "Controllers"
    property string settingsName: "Settings"
    // Its buttons in title case: "Not Now".
    property bool titled: false

    // `title` as the look writes its buttons and menus; its proper names must be on its first word.
    function cased(title) {
        return titled ? title : title.charAt(0) + title.slice(1).toLowerCase();
    }

    function play(sound) {
    }
    // items: [{ label, act, glyph, detail, danger, gap }], `done(i)`, -1 when cancelled.
    function choose(title, items, done) {
    }
    // The items of an open `choose`, changed under it.
    function rechoose(items) {
    }
    function powerItems() {
        return [];
    }
    function choosePower(items, done) {
        choose("Power", items, done);
    }
    function closeQuestion(title) {
        return {
            message: "Close " + title + "?",
            detail: "Unsaved progress will be lost.",
            close: "Close"
        };
    }
    // What the keyboard asks for a passkey or a PIN.
    function pairingTitle(request) {
        return request.title;
    }
    function pairingDetail(request) {
        return request.detail;
    }
    // HOME reached from a page: its cursor where the console puts it.
    function resetHome() {
    }
    // B on HOME: whether something there took it.
    function homeBack() {
        return false;
    }
    function playPop() {
        play("back");
    }

    focus: true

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
    property bool launching: false
    // The startup animation is over and the first page is up.
    property bool started: false
    readonly property bool modal: dialog.open || sheet.open || chooser.open || folder.open || launching
    readonly property var session: api.universe.currentSession
    readonly property bool sessionRunning: session !== null && session !== undefined && session.session_id !== undefined
    readonly property string playingId: sessionRunning && session.id !== undefined ? session.id : ""
    property var pendingLaunch: null
    property bool quitAfterStop: false

    readonly property Item topPage: pages.count > 0 && pages.itemAt(pages.count - 1) ? pages.itemAt(pages.count - 1).item : null
    readonly property bool settingUp: topPage !== null && topPage.objectName === "onboardingPage"
    readonly property bool topOverlay: topPage !== null && topPage.overlay === true

    // The first page of a start, once the startup animation lifts.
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
        started = true;
    }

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
        root.play("home");
        stack.clear();
        root.resetHome();
        Qt.callLater(focusTop);
    }

    function focusTop() {
        if (!modal && focusTarget)
            focusTarget.forceActiveFocus();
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
    function browse(spec, done) {
        folder.show(spec, after(done));
    }
    // `done(act)` of the item picked.
    function menu(title, items, done) {
        root.choose(title, items, function (i) {
            if (i >= 0)
                done(items[i].act);
        });
    }

    function showToast(text) {
        Base.Notices.show(text);
    }

    function searchOn(game) {
        var sites = api.screens.links.sites(game.id);
        menu("Search on", sites.map(function (site) {
            return {
                label: site.label,
                act: "search:" + site.id
            };
        }), function (act) {
            var site = sites.filter(function (s) {
                return "search:" + s.id === act;
            })[0];
            if (api.screens.links.open(site.url) === "none")
                push("pages/LinkPage.qml", {
                    gameId: game.id,
                    site: site
                });
        });
    }

    // B held, and the look's own way to the power.
    function askPower() {
        var session = api.universe.currentSession;
        var items = root.powerItems();
        root.choosePower(items, function (i) {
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
            else if (act === "suspend") {
                if (root.restNotice !== "")
                    Base.Notices.show(root.restNotice, "power");
                api.system.run("suspend");
            } else if (act === "reboot" || act === "power_off")
                confirmPower(act, session);
            else
                api.keys.dropHold();
        });
    }

    function confirmPower(act, session) {
        var restart = act === "reboot";
        dialogAsk({
            message: (restart ? "Restart the " : "Turn off the ") + machine + "?",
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

    Connections {
        target: api.keys
        function onCancelHeld() {
            if (!root.modal)
                root.askPower();
        }
    }

    Connections {
        target: api.system
        function onFailed(action, message) {
            Base.Notices.fail("Could not " + ({
                    suspend: "enter " + root.restMode,
                    reboot: "restart",
                    power_off: "turn off"
                })[action] + ": " + message, "power");
        }
        function onControlFailed(id, message) {
            Base.Notices.fail(message, "bolt");
        }
    }

    // `from` is what the poster grows out of, for a look whose poster does.
    function launch(game, from) {
        if (!game || splash.running || api.home.pending)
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
        root.play("launch");
        launching = true;
        splash.begin(game, from);
    }

    function resume() {
        if (!sessionRunning) {
            root.play("edge");
            return;
        }
        root.play("ok");
        api.home.toGame();
    }

    function closeSoftware(game) {
        if (!sessionRunning) {
            root.play("edge");
            return;
        }
        var ask = root.closeQuestion(session.title);
        dialogAsk({
            message: ask.message,
            detail: ask.detail,
            buttons: ["Cancel", ask.close],
            danger: 1
        }, function (i) {
            if (i === 1)
                root.stopSession();
        });
    }

    // The unit gets a SIGTERM, a second one after ~3 s: `stopping` puts up the notice that covers the wait.
    function stopSession() {
        if (sessionRunning)
            api.home.stop();
    }

    Connections {
        target: api.home
        function onStopping(title) {
            Base.Notices.show("Closing " + title + "…", "stop");
        }
    }

    Connections {
        target: root.splash
        function onFinished() {
            root.launching = false;
            root.focusTop();
        }
        function onFailed(game, message) {
            Base.Notices.fail("Could not start" + (game ? " " + game.title : "") + (message ? ": " + message : ""));
        }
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
                Base.Notices.fail(game.title + (end === "crashed" ? " crashed after " : " was killed after ") + minutes + ". See its " + root.playLog + ".", "stop");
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

    // The agent's question on the dialog or the sheet, wherever the user is.
    property var pairing: null
    // A question that came while another dialog or the keyboard was up: shown once that closes, so neither loses its answer.
    property bool pairingWaits: false

    function askPairing(request) {
        var bt = api.screens.bluetooth;
        if (pairing !== null && pairing.id === request.id) {
            pairing = request;
            if (request.kind === "display")
                dialog.detail = root.pairingDetail(request);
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
                title: root.pairingTitle(request),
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

    // BlueZ took the question back (paired, timed out, cancelled): its dialog or sheet goes without an answer.
    function dropPairing() {
        pairingWaits = false;
        var was = pairing;
        if (was === null)
            return;
        pairing = null;
        if (was.kind === "passkey" || was.kind === "pin") {
            if (sheet.open)
                sheet.finish(null);
        } else if (dialog.open)
            dialog.finish(-1);
    }

    function resumePairing() {
        if (!pairingWaits || dialog.open || sheet.open)
            return;
        pairingWaits = false;
        var request = api.screens.bluetooth.request;
        if (request)
            askPairing(request);
    }

    Connections {
        target: root.dialog
        function onOpenChanged() {
            Qt.callLater(root.resumePairing);
            Qt.callLater(root.resumeProposal);
        }
    }

    Connections {
        target: root.sheet
        function onOpenChanged() {
            Qt.callLater(root.resumePairing);
        }
    }

    Connections {
        target: api.screens.bluetooth
        function onRequestChanged() {
            var request = api.screens.bluetooth.request;
            if (request)
                root.askPairing(request);
            else
                root.dropPairing();
        }
        // A no from the user, or BlueZ withdrawing its question, needs no notice.
        function onFailed(action, address, reason, message) {
            if (reason !== "canceled" && reason !== "rejected")
                Base.Notices.fail(action === "pair" ? "Could not pair: " + message : message);
        }
    }

    function asItems(rows) {
        return rows.map(function (i) {
            return {
                label: i.label,
                glyph: i.icon || "",
                danger: i.danger === true,
                act: i.action
            };
        });
    }

    function componentOptions(ident, title) {
        var items = api.screens.components.actions(ident);
        if (items.length === 0) {
            root.play("edge");
            return;
        }
        root.play("ok");
        componentMenu(ident, items, title);
    }
    function componentMenu(ident, items, title) {
        menu(title, asItems(items), function (action) {
            root.componentAction(ident, action);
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
            root.play(components.act(ident, action) ? "ok" : "edge");
            return;
        }
        dialogAsk({
            message: ask.message,
            detail: ask.detail,
            buttons: [ask.no, ask.yes],
            danger: action === "rollback" || action === "uninstall" || action.indexOf("remove:") === 0 ? 1 : -1
        }, function (i) {
            if (i === 1)
                root.play(components.act(ident, action) ? "ok" : "edge");
        });
    }

    // Installs proposed while a dialog was up: each asked once it closes.
    property var proposals: []

    function resumeProposal() {
        if (dialog.open || proposals.length === 0)
            return;
        var next = proposals[0];
        proposals = proposals.slice(1);
        var gameId = next[0], component = next[1], name = next[2], version = next[3];
        var ask = api.screens.components.question(component);
        var game = api.allGames.byId(gameId);
        var install = root.cased("Install and Play");
        dialogAsk({
            message: gameId ? "Install " + name + " " + version + " to play" + (game ? " " + game.title : "") + "?" : ask.message,
            detail: ask ? ask.detail : "",
            buttons: [root.cased("Not Now"), gameId ? install : "Install"]
        }, function (i) {
            if (i === 1)
                api.screens.components.installFor(gameId, component);
        });
    }

    // The kind whose add-ons the menu lists while it is open, "" otherwise, and the items it shows.
    property string addonsShown: ""
    property var addonsItems: []
    function addonsRows(kind) {
        addonsItems = api.screens.addons.items(kind);
        return addonsItems.map(function (i) {
            return {
                label: i.label,
                glyph: i.icon || "",
                detail: i.detail || ""
            };
        });
    }
    function addonsMenu(kind) {
        var addons = api.screens.addons;
        root.play("ok");
        addonsShown = kind;
        root.choose("Add-ons", addonsRows(kind), function (i) {
            var ident = i >= 0 ? root.addonsItems[i].action : "";
            root.addonsShown = "";
            if (ident === "")
                return;
            var actions = addons.actions(ident);
            if (actions.length === 0)
                root.play("edge");
            else if (actions.length === 1)
                root.addonAction(ident, actions[0].action);
            else
                menu("", asItems(actions), function (action) {
                    root.addonAction(ident, action);
                });
        });
    }
    function addonAction(ident, action) {
        var addons = api.screens.addons;
        var ask = addons.confirm(ident, action);
        if (!ask) {
            root.play("edge");
            return;
        }
        dialogAsk({
            message: ask.message,
            detail: ask.detail,
            buttons: [ask.no, ask.yes],
            danger: ask.danger === true ? 1 : -1
        }, function (i) {
            if (i === 1)
                root.play(addons.act(ident, action) ? "ok" : "edge");
        });
    }

    Connections {
        target: api.screens.addons
        function onMessage(text) {
            Base.Notices.show(text);
        }
        function onListingChanged() {
            if (root.addonsShown !== "" && root.chooser.open)
                root.rechoose(root.addonsRows(root.addonsShown));
        }
    }

    Connections {
        target: api.screens.components
        function onInstallProposed(gameId, component, name, version) {
            root.proposals = root.proposals.concat([[gameId, component, name, version]]);
            root.resumeProposal();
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
            root.dialogAsk({
                message: "Set up the buttons of " + name + "?",
                detail: "Universe already knows this controller. Pressing each button in turn makes sure every one is where it should be. You can also do it later, from " + root.controllersPlace + ".",
                buttons: [root.cased("Not Now"), root.cased("Set Up")]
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

    Keys.onPressed: function (event) {
        if (root.modal) {
            event.accepted = true;
            if (root.launching && splash.waiting && !event.isAutoRepeat && api.keys.isCancel(event)) {
                if (splash.launchedSession === "")
                    api.home.stop();
                splash.done();
            }
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isCancel(event)) {
            event.accepted = true;
            if (!root.onHome) {
                root.playPop();
                root.pop();
            } else if (!root.homeBack())
                root.play("edge");
            return;
        }
        if (api.keys.isMenu(event)) {
            event.accepted = true;
            root.goHome();
        }
    }
}
