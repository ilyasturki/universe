import QtQuick
import "core"
import "sound"
import "ui"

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

    Ahead {
        running: !api.boot.running
        pages: root.tabs.map(function (tab) {
            return tab.source;
        }).concat("pages/DetailPage.qml", "pages/AddGamePage.qml", "pages/GameSettingsPage.qml", "pages/FormPage.qml").map(function (page) {
            return Qt.resolvedUrl(page);
        })
    }

    function start() {
        if (api.theme.landing === "themes")
            tabIndex = settingsTab;
        else if (api.screens.onboarding.needed) {
            instantSub = api.screens.onboarding.resuming;
            openSetup();
        } else if (api.screens.changelog.pending.length > 0)
            openChangelog(true);
    }

    // Under the startup animation: the ground alone, then the backdrop, the page and the bars come in as it opens, all at once after a skip.
    property real backdropReveal: 1.0
    property real pageReveal: 1.0
    property real chromeReveal: 1.0

    function blank() {
        backdropReveal = 0;
        pageReveal = 0;
        chromeReveal = 0;
    }

    Connections {
        target: api.boot
        function onLanded(skipped) {
            if (skipped) {
                revealAnim.stop();
                root.backdropReveal = 1;
                root.pageReveal = 1;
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
            property: "backdropReveal"
            to: 1
            duration: 450
            easing.type: Easing.InOutQuad
        }
        SequentialAnimation {
            PauseAnimation {
                duration: 200
            }
            NumberAnimation {
                target: root
                property: "pageReveal"
                to: 1
                duration: 420
                easing.type: Easing.OutCubic
            }
        }
        SequentialAnimation {
            PauseAnimation {
                duration: 420
            }
            NumberAnimation {
                target: root
                property: "chromeReveal"
                to: 1
                duration: 300
                easing.type: Easing.OutCubic
            }
        }
    }

    readonly property var tabs: [
        {
            name: "Home",
            icon: "home",
            source: "pages/HomePage.qml"
        },
        {
            name: "Library",
            icon: "grid",
            source: "pages/LibraryPage.qml"
        },
        {
            name: "Media",
            icon: "photos",
            source: "pages/MediaPage.qml"
        },
        {
            name: "Stats",
            icon: "bars",
            source: "pages/StatsPage.qml"
        },
        {
            name: "Settings",
            icon: "gear",
            source: "pages/SettingsPage.qml"
        }
    ]
    readonly property int libraryTab: 1
    readonly property int mediaTab: 2
    readonly property int statsTab: 3
    readonly property int settingsTab: 4
    property int tabIndex: 0
    property bool detailOpen: false
    property var detailGame: null
    property bool searchOpen: false
    property bool subOpen: false
    // A look picked in the setup is rebuilt with the setup card already up, not slid and faded in over the Home beneath.
    property bool instantSub: false
    property string subSource: ""
    property var subArgs: ({})
    property var subReturn: null
    property bool subSwapping: false
    // "page" | "chrome" | "search": one owner, so no two focus bindings race.
    property string focusOwner: "page"

    // Repeater.itemAt() is not a binding source; the active loader publishes itself.
    property Item activePage: null
    readonly property var focusTarget: searchOpen && searchLoader.item ? searchLoader.item : activePage
    readonly property var focusedGame: subOpen ? (subArgs.game || null) : detailOpen ? detailGame : (activePage ? activePage.currentGame : null)
    readonly property bool menuOpen: gameMenu.open
    // What the bar shows over any page while the sheet, a question or the game menu is up.
    readonly property var overlayHints: prompts.open ? prompts.hints : confirm.open ? confirm.hints : whatsNew.open ? whatsNew.hints : menuOpen ? gameMenu.hints : null
    // Read by a key script's Expect: the id Return launches, "" for none, null while a dialog, menu or page over the row takes the key.
    readonly property var returnLaunches: launching || launchOverlay.running || confirm.open || whatsNew.open || detailOpen || subOpen || menuOpen ? null : focusOwner !== "chrome" && focusTarget && focusTarget.currentGame ? String(focusTarget.currentGame.id) : ""
    readonly property var session: api.universe.currentSession
    readonly property bool sessionRunning: session != null && session.session_id !== undefined
    readonly property string playingId: sessionRunning ? session.id : ""
    property var pendingLaunch: null

    Binding {
        target: Theme
        property: "vscale"
        value: root.height / 1080
    }

    Binding {
        target: Theme
        property: "software"
        value: root.GraphicsInfo.api === GraphicsInfo.Software
    }

    Binding {
        target: Theme
        property: "covered"
        value: api.home.underGame || !api.focus.active
    }

    Binding {
        target: api.screens.controller
        property: "walkOffersPaused"
        value: root.subOpen && root.subSource.endsWith("OnboardingPage.qml") || confirm.open || root.launching || root.menuOpen
    }

    function goToTab(index) {
        // An A held on the tab left neither opens a menu nor launches over the next one.
        if (index !== tabIndex) {
            acceptHeld = false;
            holdTimer.stop();
        }
        tabIndex = index;
    }

    function stepTab(step) {
        goToTab((tabIndex + step + tabs.length) % tabs.length);
    }

    function openLibrary() {
        Sound.enter();
        goToTab(libraryTab);
    }

    // A section's id, or a search hit's target ({page: "section" or a section, id, key}) that `open` reveals.
    property var settingsLanding: ""
    property bool walkOnLanding: false

    function openSettings(section) {
        settingsLanding = section;
        goToTab(settingsTab);
        deliverLanding();
    }

    function deliverLanding() {
        if (settingsLanding === "" || tabIndex !== settingsTab || !activePage || !activePage.land)
            return;
        var landing = settingsLanding;
        settingsLanding = "";
        if (typeof landing === "string")
            activePage.land(landing);
        else
            activePage.open(landing);
        if (walkOnLanding) {
            walkOnLanding = false;
            api.screens.controller.startWalk();
        }
    }

    // A tab clicked opens and enters in one go, before its page has loaded: the focus lands once it is there.
    onActivePageChanged: {
        deliverLanding();
        if (activePage && focusOwner === "page" && !detailOpen && !subOpen && !menuOpen && !confirm.open && !whatsNew.open && !launching)
            focusTab();
    }

    function focusTab() {
        var loader = tabLoaders.itemAt(tabIndex);
        if (loader)
            loader.takeFocus();
    }

    function openAdd() {
        openSub("pages/AddGamePage.qml", {
            add: true
        });
    }

    function openSetup() {
        openSub("pages/OnboardingPage.qml", {
            setup: true
        });
    }

    function openChangelog(fresh) {
        whatsNew.show(fresh);
    }

    function restoreFocus() {
        // A page still loading holds the focus in its KeyHold, not on the tab under it.
        if (whatsNew.open)
            whatsNew.forceActiveFocus();
        else if (subOpen)
            (subLoader.item || subHold).forceActiveFocus();
        else if (detailOpen)
            (detailLoader.item || detailHold).forceActiveFocus();
        else if (focusOwner === "search" && searchLoader.item)
            searchLoader.item.forceActiveFocus();
        else if (focusOwner === "chrome")
            tabBar.forceActiveFocus();
        else
            focusTab();
    }

    function focusChrome() {
        Sound.panel();
        focusOwner = "chrome";
        tabBar.enter();
    }

    function focusPage() {
        focusOwner = "page";
        focusTab();
    }

    function openSearch() {
        Sound.enter();
        tabBar.index = tabBar.searchIndex;
        searchOpen = true;
        focusOwner = "search";
        restoreFocus();
    }

    function closeSearch() {
        searchOpen = false;
        focusOwner = "chrome";
        tabBar.forceActiveFocus();
    }

    // A setting found by the search: a runner's, a module's, a source's or a game's on its own page, the rest on its Settings section.
    function openSetting(target) {
        searchOpen = false;
        focusOwner = "page";
        var page = target.page;
        if (page === "runner" || page === "module" || page === "source") {
            var args = {
                key: target.key
            };
            args[page] = target.id;
            openSub("pages/FormPage.qml", args);
        } else if (page === "game") {
            var game = api.allGames.byId(target.id);
            if (game)
                openSub("pages/GameSettingsPage.qml", {
                    game: game,
                    key: target.key,
                    settingModule: target.module
                });
        } else {
            openSettings(target);
        }
        restoreFocus();
    }

    function openDetail(game) {
        if (!game)
            return;
        if (game.installing) {
            Sound.edge();
            return;
        }
        Sound.enter();
        // A page closed fades out where it stood: the same game opened again, during the fade or after, starts at the top.
        if (detailLoader.item && detailGame === game)
            detailLoader.item.reset();
        detailGame = game;
        detailOpen = true;
    }

    function closeDetail() {
        Sound.cancel();
        detailOpen = false;
        // Qt clears the loader's focus from C++ without re-evaluating the binding.
        restoreFocus();
    }

    function launchGame(game) {
        if (!game || launchOverlay.running || api.home.pending || confirm.open)
            return;
        if (game.installing) {
            Sound.enter();
            openSettings("install");
            return;
        }
        if (sessionRunning) {
            if (game.id === playingId) {
                resumeSession();
                return;
            }
            var running = session.title;
            confirm.ask({
                message: "Quit " + running + " and start " + game.title + "?",
                detail: "Unsaved progress in " + running + " will be lost.",
                yes: "Quit and start",
                no: "Keep playing"
            }, function (yes) {
                if (!yes)
                    return;
                root.pendingLaunch = game;
                root.stopSession();
            });
            return;
        }
        launching = true;
        Sound.enter();
        Sound.launch();
        launchOverlay.begin(game);
    }

    function resumeSession() {
        if (!sessionRunning || flip.growing)
            return;
        Sound.enter();
        if (api.home.frame === "") {
            api.home.toGame();
            return;
        }
        var page = root.activePage;
        var rect = root.tabIndex === 0 && !root.detailOpen && !root.subOpen && !root.searchOpen && page && page.playingTileRect ? page.playingTileRect(flip) : null;
        flip.fromTile(rect, function () {
            api.home.toGame();
        });
    }

    // A page with a menu of its own (Media) opens that; the others the game's, beside the focused cover.
    function pageMenu() {
        var t = root.focusTarget;
        if (!t || t.modal)
            return false;
        if (t.openMenu)
            t.openMenu();
        else if (t.currentGame && t.menuAnchor)
            openMenu(t.currentGame, t.menuAnchor);
        else
            return false;
        return true;
    }

    function homePressed() {
        if (root.launching || launchOverlay.running) {
            // The poster holds while the game loads, its session made or not yet: HOME raises the reduced dock over it, and where there is no overlay window the host lands home, which drops the poster.
            if (!launchOverlay.waiting)
                return;
            if (api.home.open)
                api.home.closeDock();
            else
                api.home.openDock();
            return;
        }
        if (!sessionRunning) {
            if (root.subOpen || confirm.open || root.menuOpen || whatsNew.open)
                return;
            pageMenu();
            return;
        }
        if (api.home.shown !== "game")
            resumeSession();
        else if (api.home.open)
            api.home.closeDock();
        else
            api.home.openDock();
    }

    function openSub(source, args) {
        if (!args.game && !args.runner && !args.module && !args.source && !args.add && !args.setup && !args.updates && !args.addon && args.addons === undefined)
            return;
        Sound.enter();
        showSub(source, args);
    }

    function showSub(source, args) {
        subArgs = args;
        subSource = source;
        subReturn = null;
        subOpen = true;
        restoreFocus();
    }

    function jumpSub(source, session) {
        if (!subOpen || subSwapping || source === subSource)
            return;
        Sound.enter();
        subReturn = subReturn && subReturn.source === source ? null : {
            source: subSource,
            session: subLoader.item && subLoader.item.currentSession ? subLoader.item.currentSession : ""
        };
        subSwapping = true;
        subSwap.target = {
            source: source,
            session: session
        };
        subSwap.restart();
    }

    readonly property Timer subSwap: Timer {
        property var target: null
        interval: Theme.durQuick
        onTriggered: {
            root.subArgs = target.args !== undefined ? target.args : {
                game: root.subArgs.game,
                session: target.session
            };
            root.subSource = target.source;
            root.subSwapping = false;
            root.restoreFocus();
        }
    }

    // `back` joins the page's args when B comes back to it: the new page is another instance, so where to land rides here.
    function pushSub(source, args, back) {
        if (!subOpen || subSwapping)
            return;
        Sound.enter();
        subReturn = {
            source: subSource,
            args: Object.assign({}, subArgs, back || {})
        };
        subSwapping = true;
        subSwap.target = {
            source: source,
            args: args
        };
        subSwap.restart();
    }

    function leaveFailedSub() {
        if (!subLoader.failed)
            return;
        Notices.fail("This page could not open");
        closeSub();
    }

    function closeSub() {
        Sound.cancel();
        if (subReturn) {
            var back = subReturn;
            subReturn = null;
            subSwapping = true;
            subSwap.target = back;
            subSwap.restart();
            return;
        }
        subOpen = false;
        restoreFocus();
    }

    function stopSession() {
        if (!sessionRunning)
            return;
        Sound.cancel();
        api.home.stop();
    }

    function mediaItems(game) {
        var out = [];
        var shots = (api.universe.screenshots(game.id) || []).length;
        var recordings = (api.universe.recordings(game.id) || []).length;
        var entries = (api.universe.journal(game.id) || []).length;
        if (shots > 0)
            out.push({
                icon: "camera",
                label: "Screenshots",
                action: "screenshots"
            });
        if (recordings > 0)
            out.push({
                icon: "film",
                label: "Recordings",
                action: "recordings"
            });
        if (entries > 0)
            out.push({
                icon: "book",
                label: "Journal",
                action: "journal"
            });
        return out;
    }

    function openMenu(game, anchor) {
        if (!game || !anchor)
            return;
        if (game.installing) {
            Sound.edge();
            return;
        }
        Sound.panel();
        var media = mediaItems(game);
        var items = sessionRunning && game.id === playingId ? [
            {
                icon: "play",
                label: "Resume",
                action: "resume"
            },
            {
                icon: "stop",
                label: "Quit " + session.title,
                action: "stop"
            }
        ] : [
            {
                icon: "play",
                label: game.playTime > 0 ? "Continue" : "Play",
                action: "play"
            }
        ];
        var look = [];
        if (!(detailOpen && detailGame === game))
            look.push({
                icon: "info",
                label: "Details",
                action: "details"
            });
        look.push({
            icon: game.favorite ? "heart" : "heart-outline",
            label: game.favorite ? "Remove from favourites" : "Add to favourites",
            action: "favourite"
        });
        look.push({
            icon: "sliders",
            label: "Game settings",
            action: "settings"
        });
        if (game.achievementsTotal > 0 || game.achievementsNoted)
            look.push({
                icon: "trophy",
                label: "Achievements",
                action: "achievements"
            });
        if (media.length > 0)
            look.push({
                icon: "photos",
                label: "Media",
                action: "media",
                more: true
            });
        look.push({
            icon: "search",
            label: "Search on…",
            action: "search",
            more: true
        });
        look.push({
            icon: "sliders",
            label: "Manage",
            action: "manage",
            more: true
        });
        look[0].gap = true;
        items = items.concat(look);
        var manage = [
            {
                icon: "image",
                label: "Artwork",
                action: "artwork"
            },
            {
                icon: "terminal",
                label: "Sessions and logs",
                action: "sessions"
            },
            {
                icon: "folder",
                label: "Data and saves",
                action: "data"
            },
            {
                icon: "eye-off",
                label: "Remove from library…",
                action: "remove",
                danger: true,
                gap: true
            }
        ];
        var openPage = function (action) {
            root.openGamePage(game, action);
        };
        var sites = api.screens.links.sites(game.id).map(function (site) {
            return {
                label: site.label,
                action: "search:" + site.id
            };
        });
        var searchOn = function (picked) {
            var site = api.screens.links.sites(game.id).filter(function (s) {
                return "search:" + s.id === picked;
            })[0];
            root.restoreFocus();
            root.openLink(game, site);
        };
        var askRemove = function () {
            Sound.panel();
            gameMenu.push([
                {
                    icon: "",
                    label: "Keep it",
                    action: ""
                },
                {
                    icon: "eye-off",
                    label: "Remove from the library",
                    action: "yes",
                    danger: true
                }
            ], "Remove " + game.title + "?", function (answer) {
                if (answer === "yes")
                    root.removeGame(game);
                root.restoreFocus();
            });
        };
        gameMenu.show(items, anchor, Qt.rect(0, 0, anchor.width, anchor.height), "", function (action) {
            if (action === "search") {
                Sound.enter();
                gameMenu.push(sites, "Search on…", searchOn);
                return;
            }
            if (action === "media" || action === "manage") {
                Sound.enter();
                gameMenu.push(action === "media" ? media : manage, action === "media" ? "Media" : "Manage", function (picked) {
                    if (picked === "remove") {
                        askRemove();
                    } else {
                        openPage(picked);
                    }
                });
                return;
            }
            root.restoreFocus();
            if (action === "play")
                root.launchGame(game);
            else if (action === "details")
                root.openDetail(game);
            else if (action === "favourite")
                root.toggleFavourite(game);
            else if (action === "stop")
                root.stopSession();
            else if (action === "resume")
                root.resumeSession();
            else if (action === "achievements" || action === "settings")
                openPage(action);
        });
    }

    // The search where this session opens links; with none, a page shows the link as a QR code.
    function openLink(game, site) {
        if (!site)
            return;
        if (api.screens.links.open(site.url) === "none")
            openSub("pages/LinkPage.qml", {
                game: game,
                site: site
            });
        else
            Sound.enter();
    }

    readonly property var gamePages: ({
            settings: "GameSettingsPage",
            artwork: "ArtworkPage",
            screenshots: "ScreenshotsPage",
            recordings: "RecordingsPage",
            journal: "JournalPage",
            sessions: "SessionsPage",
            data: "DataPage",
            achievements: "AchievementsPage"
        })

    // One of a game's pages by its menu action.
    function openGamePage(game, action) {
        restoreFocus();
        openSub("pages/" + gamePages[action] + ".qml", {
            game: game
        });
    }

    // The install folder, the hours and the journal stay on disk; the watcher drops the game from the library.
    function removeGame(game) {
        var title = game.title;
        if (detailOpen && detailGame === game)
            closeDetail();
        Sound.enter();
        if (api.universe.remove(game.id, false))
            Notices.show("Removed " + title + " from the library");
    }

    function toggleFavourite(game) {
        if (!searchOpen && activePage && activePage.toggleFavourite) {
            activePage.toggleFavourite();
            return;
        }
        game.favorite = !game.favorite;
        Sound.favourite(game.favorite);
    }

    // A launches on release; a hold this long opens the game menu instead.
    property bool acceptHeld: false
    readonly property Timer holdTimer: Timer {
        interval: 450
        onTriggered: {
            var p = root.focusTarget;
            if (!p || !p.menuAnchor)
                return;
            root.acceptHeld = false;
            root.openMenu(p.currentGame, p.menuAnchor);
        }
    }

    property bool launching: false
    readonly property bool pageOwnsBackdrop: activePage ? activePage.ownsBackdrop : false

    readonly property bool heroActive: detailOpen || pageOwnsBackdrop
    readonly property real heroHeight: detailOpen ? Theme.dp(Theme.heroDetail) : Theme.dp(Theme.tabBarHeight + Theme.heroBand)
    readonly property real detailScroll: detailLoader.item ? detailLoader.item.scrollY : 0

    property real scrimTop: activePage ? activePage.scrimTop : 0
    property real scrimMid: activePage ? activePage.scrimMid : 0
    property real scrimBottom: activePage ? activePage.scrimBottom : 0

    Behavior on scrimTop {
        Ease {
            duration: Theme.durView
        }
    }
    Behavior on scrimMid {
        Ease {
            duration: Theme.durView
        }
    }
    Behavior on scrimBottom {
        Ease {
            duration: Theme.durView
        }
    }

    component SceneFade: NumberAnimation {
        duration: root.launching ? Theme.durLaunch : Theme.durScene
        easing.type: root.launching ? Easing.InOutQuad : Easing.OutCubic
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.ground
    }

    BackgroundStage {
        anchors.fill: parent
        game: root.focusedGame
        blurRadius: art.cropped ? 56 : (root.activePage ? root.activePage.backdropBlur : 18)
        opacity: (root.launching || root.detailOpen || root.pageOwnsBackdrop) ? 0.0 : 1.0
        visible: opacity > 0.01

        Behavior on blurRadius {
            Ease {
                duration: Theme.durView
            }
        }
        Behavior on opacity {
            SceneFade {}
        }
    }

    Item {
        id: heroFrame

        y: -root.detailScroll * 0.45
        width: parent.width
        height: root.heroHeight
        clip: true
        opacity: root.heroActive && !root.launching ? 1.0 : 0.0
        visible: opacity > 0.01

        property real detail: root.detailOpen ? 1.0 : 0.0

        Behavior on height {
            Ease {
                duration: Theme.durScene
            }
        }
        Behavior on opacity {
            SceneFade {}
        }
        Behavior on detail {
            Ease {
                duration: Theme.durScene
            }
        }

        BackgroundStage {
            id: heroStage
            objectName: "heroStage"
            anchors.fill: parent
            game: root.focusedGame
            blurRadius: art.cropped ? 56 : 0
            zoomEnabled: false
            drift: art.cropped
            hero: true
            overscan: 1.06
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop {
                    position: 0.00
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.80 - 0.08 * heroFrame.detail)
                }
                GradientStop {
                    position: 0.38
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.45 - 0.09 * heroFrame.detail)
                }
                GradientStop {
                    position: 0.74
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.10)
                }
                GradientStop {
                    position: 1.00
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.00)
                }
            }
        }

        // Below a picture shorter than the frame the stage shows ground already: the fade ends with the art.
        Rectangle {
            width: parent.width
            height: Math.min(parent.height, heroStage.artBottom)
            gradient: Gradient {
                GradientStop {
                    position: 0.00
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.85 - 0.55 * heroFrame.detail)
                }
                GradientStop {
                    position: 0.14
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.40 - 0.28 * heroFrame.detail)
                }
                GradientStop {
                    position: 0.36 - 0.06 * heroFrame.detail
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.00)
                }
                GradientStop {
                    position: 0.80
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.55 + 0.25 * heroFrame.detail)
                }
                GradientStop {
                    position: 1.00
                    color: Theme.ground
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0.055, 0.059, 0.075, Math.min(0.88, root.detailScroll / Theme.dp(520)))
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.ground
        opacity: 1 - root.backdropReveal
        visible: opacity > 0
    }

    Item {
        anchors.fill: parent
        opacity: (root.launching || root.detailOpen) ? 0.0 : 1.0
        transform: Translate {
            y: root.detailOpen ? -Theme.dp(36) : 0
            Behavior on y {
                Ease {
                    duration: Theme.durScene
                }
            }
        }
        visible: opacity > 0.01

        Behavior on opacity {
            SceneFade {}
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop {
                    position: 0.00
                    color: Qt.rgba(0.055, 0.059, 0.075, root.scrimTop)
                }
                GradientStop {
                    position: 0.42
                    color: Qt.rgba(0.055, 0.059, 0.075, root.scrimMid)
                }
                GradientStop {
                    position: 1.00
                    color: Qt.rgba(0.055, 0.059, 0.075, root.scrimBottom)
                }
            }
        }

        TabBar {
            id: tabBar
            objectName: "tabBar"
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            tabs: root.tabs
            title: root.activePage && root.activePage.barTitle !== undefined ? root.activePage.barTitle : ""
            currentIndex: root.tabIndex
            focus: root.focusOwner === "chrome"
            opacity: root.chromeReveal

            onTabRequested: function (index) {
                root.goToTab(index);
            }
            onSearchRequested: root.openSearch()
            onPowerRequested: root.askPower()
            onResumeRequested: root.resumeSession()
            onMenuRequested: function (game, anchor) {
                root.openMenu(game, anchor);
            }
            onEntered: root.focusPage()
            // B over another tab goes home, as on its page; over Home it gives the page the focus back.
            onDismissed: {
                if (root.tabIndex !== 0)
                    root.goToTab(0);
                root.focusPage();
            }
            onPointed: root.focusOwner = "chrome"
        }

        Item {
            id: pageArea

            anchors.top: tabBar.bottom
            anchors.bottom: hintBar.top
            anchors.left: parent.left
            anchors.right: parent.right
            opacity: root.pageReveal
            transform: Translate {
                y: (1 - root.pageReveal) * Theme.dp(28)
            }

            Repeater {
                id: tabLoaders

                model: root.tabs

                Loader {
                    id: pageLoader

                    readonly property bool isActive: index === root.tabIndex
                    property bool activated: false

                    width: pageArea.width
                    height: pageArea.height
                    source: modelData.source
                    asynchronous: true
                    active: isActive || activated
                    focus: isActive && root.focusOwner === "page"
                    opacity: isActive ? 1.0 : 0.0
                    visible: opacity > 0.01
                    x: isActive ? 0 : (index > root.tabIndex ? 1 : -1) * Theme.dp(40)

                    Behavior on opacity {
                        Ease {
                            duration: Theme.durView
                        }
                    }
                    Behavior on x {
                        Ease {
                            duration: Theme.durView
                        }
                    }

                    KeyHold {
                        id: tabHold
                        objectName: "tabKeyHold"

                        anchors.fill: parent
                        focus: true
                        holding: !pageLoader.item && pageLoader.status !== Loader.Error
                        passTabKeys: true
                        target: pageLoader.item
                    }

                    function takeFocus() {
                        (item && !tabHold.owes() ? item : tabHold).forceActiveFocus();
                    }

                    function publish() {
                        if (isActive && item)
                            root.activePage = item;
                    }
                    onIsActiveChanged: {
                        publish();
                        if (!isActive && item && item.leave)
                            item.leave();
                    }
                    onLoaded: {
                        activated = true;
                        publish();
                        if ("menuOpen" in item)
                            item.menuOpen = Qt.binding(function () {
                                return root.menuOpen;
                            });
                        if ("flipCovering" in item)
                            item.flipCovering = Qt.binding(function () {
                                return flip.covering;
                            });
                        tabHold.release();
                    }

                    Connections {
                        target: pageLoader.item
                        ignoreUnknownSignals: true
                        function onDetailRequested(game) {
                            root.openDetail(game);
                        }
                        function onLaunchRequested(game) {
                            root.launchGame(game);
                        }
                        function onSettingsRequested(game) {
                            root.openSub("pages/GameSettingsPage.qml", {
                                game: game
                            });
                        }
                        function onRunnerRequested(runner) {
                            root.openSub("pages/FormPage.qml", {
                                runner: runner
                            });
                        }
                        function onModuleRequested(module) {
                            root.openSub("pages/FormPage.qml", {
                                module: module
                            });
                        }
                        function onSourceRequested(source) {
                            root.openSub("pages/FormPage.qml", {
                                source: source
                            });
                        }
                        function onAddonsRequested(kind) {
                            root.openSub("pages/FormPage.qml", {
                                addons: kind
                            });
                        }
                        function onUpdatesRequested() {
                            root.openSub("pages/FormPage.qml", {
                                updates: true
                            });
                        }
                        function onSetupRequested() {
                            root.openSetup();
                        }
                        function onChangelogRequested() {
                            root.openChangelog(false);
                        }
                        function onPowerRequested() {
                            root.askPower();
                        }
                        function onDataRequested(game) {
                            root.openSub("pages/DataPage.qml", {
                                game: game
                            });
                        }
                        function onArtworkRequested(game, slot) {
                            root.openSub("pages/ArtworkPage.qml", {
                                game: game,
                                slot: slot
                            });
                        }
                        function onRecordingsRequested(game, session) {
                            root.openSub("pages/RecordingsPage.qml", {
                                game: game,
                                session: session || ""
                            });
                        }
                        function onJournalRequested(game, session) {
                            root.openSub("pages/JournalPage.qml", {
                                game: game,
                                session: session || ""
                            });
                        }
                        function onLibraryRequested() {
                            root.openLibrary();
                        }
                        function onMenuRequested(game, anchor) {
                            root.openMenu(game, anchor);
                        }
                        function onChromeRequested() {
                            root.focusChrome();
                        }
                        function onAddRequested() {
                            root.openAdd();
                        }
                        function onStoreRequested() {
                            root.openSub("pages/AddGamePage.qml", {
                                add: true,
                                start: "store"
                            });
                        }
                        function onMessage(text) {
                            Notices.show(text);
                        }
                    }
                }
            }
        }

        HintBar {
            id: hintBar
            objectName: "hintBar"
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            opacity: root.subOpen && root.subArgs.setup ? 0.0 : root.chromeReveal
            visible: opacity > 0.01
            hints: root.overlayHints ? root.overlayHints : root.focusOwner === "chrome" ? tabBar.hints : root.focusOwner === "search" ? (searchLoader.item ? searchLoader.item.hints : []) : !root.activePage ? [] : root.activePage.modal ? root.activePage.hints : root.activePage.hints.concat([
                {
                    glyph: "LB RB",
                    label: "Tabs"
                }
            ])
        }
    }

    Loader {
        id: searchLoader

        property bool activated: false

        anchors.fill: parent
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight)
        active: root.searchOpen || activated
        focus: root.focusOwner === "search"
        source: "ui/SearchOverlay.qml"
        opacity: (root.detailOpen || root.launching) ? 0.0 : 1.0
        visible: opacity > 0.01

        Behavior on opacity {
            SceneFade {}
        }

        onLoaded: {
            activated = true;
            item.open = Qt.binding(function () {
                return root.searchOpen;
            });
            if (root.focusOwner === "search")
                item.forceActiveFocus();
        }

        Connections {
            target: searchLoader.item
            ignoreUnknownSignals: true
            function onCloseRequested() {
                root.closeSearch();
            }
            function onSettingRequested(target) {
                root.openSetting(target);
            }
        }
    }

    KeyHold {
        id: detailHold

        anchors.fill: parent
        focus: root.detailOpen && !root.subOpen
        holding: !detailLoader.item
        target: detailLoader.item

        Loader {
            id: detailLoader

            anchors.fill: parent
            active: root.detailOpen || detailLoader.opacity > 0.01
            asynchronous: true
            source: "pages/DetailPage.qml"
            focus: !detailHold.taking
            opacity: root.detailOpen && !root.launching && !root.subOpen ? 1.0 : 0.0
            transform: Translate {
                y: root.detailOpen ? 0 : Theme.dp(48)
                Behavior on y {
                    Ease {
                        duration: Theme.durScene
                    }
                }
            }

            onLoaded: {
                item.game = Qt.binding(function () {
                    return root.detailGame;
                });
                item.overlayHints = Qt.binding(function () {
                    return root.overlayHints;
                });
                item.forceActiveFocus();
                detailHold.release();
            }

            Connections {
                target: detailLoader.item
                ignoreUnknownSignals: true
                function onLaunchRequested(game) {
                    root.launchGame(game);
                }
                function onCloseRequested() {
                    root.closeDetail();
                }
                function onMenuRequested(game, anchor) {
                    root.openMenu(game, anchor);
                }
            }

            Behavior on opacity {
                SceneFade {}
            }
        }
    }

    // A sub-page jump fades over this, not over the tabs; the setup card stands on it alone.
    Rectangle {
        anchors.fill: parent
        color: Theme.ground
        opacity: root.subOpen && !root.launching ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            enabled: !root.instantSub

            Ease {
                duration: Theme.durScene
            }
        }
    }

    KeyHold {
        id: subHold

        anchors.fill: parent
        focus: root.subOpen
        holding: !subLoader.item
        target: subLoader.item

        Loader {
            id: subLoader
            objectName: "subLoader"

            anchors.fill: parent
            active: root.subOpen || subLoader.opacity > 0.01
            asynchronous: true
            source: root.subSource
            focus: !subHold.taking
            opacity: root.subOpen && !root.launching && !root.subSwapping ? 1.0 : 0.0
            visible: opacity > 0.01
            transform: Translate {
                y: root.subOpen ? 0 : Theme.dp(48)
                Behavior on y {
                    enabled: !root.instantSub
                    Ease {
                        duration: Theme.durScene
                    }
                }
            }

            onLoaded: {
                item.args = Qt.binding(function () {
                    return root.subArgs;
                });
                item.forceActiveFocus();
                subHold.release();
                root.instantSub = false;
            }
            readonly property bool failed: root.subOpen && status === Loader.Error
            onFailedChanged: {
                if (failed)
                    Qt.callLater(root.leaveFailedSub);
            }

            Connections {
                target: subLoader.item
                ignoreUnknownSignals: true
                function onCloseRequested() {
                    root.closeSub();
                }
                function onJumpRequested(source, session) {
                    root.jumpSub(source, session);
                }
                function onAddRequested(start) {
                    root.closeSub();
                    root.openSub("pages/AddGamePage.qml", {
                        add: true,
                        start: start
                    });
                }
                function onInstallRequested(source, section) {
                    root.closeSub();
                    if (section === "source")
                        root.openSub("pages/FormPage.qml", {
                            source: source
                        });
                    else
                        root.openSettings(section);
                }
                function onAddonRequested(id) {
                    root.pushSub("pages/FormPage.qml", {
                        addon: id
                    }, {
                        key: "addon",
                        settingModule: id
                    });
                }
                function onSettingsRequested(game) {
                    root.pushSub("pages/GameSettingsPage.qml", {
                        game: game
                    }, {
                        returnGame: game.id
                    });
                }
                function onMessage(text) {
                    Notices.show(text);
                }
            }

            Behavior on opacity {
                enabled: !root.instantSub
                Ease {
                    duration: root.subSwapping ? Theme.durQuick : Theme.durScene
                }
            }
        }
    }

    ChangelogDialog {
        id: whatsNew
        objectName: "whatsNew"
        anchors.fill: parent
        onClosed: root.restoreFocus()
    }

    ActionMenu {
        id: gameMenu
        objectName: "gameMenu"
        anchors.fill: parent
        // Covers the ring and halo, and the 5% a grid cover grows by.
        copyMargin: Theme.dp(26)
        gap: Theme.dp(44)
        onDismissed: root.restoreFocus()
    }

    ConfirmDialog {
        id: confirm
        objectName: "confirm"
        anchors.fill: parent
        onClosed: {
            root.restoreFocus();
            if (root.pairingWaits)
                Qt.callLater(root.askPairing);
        }
        onOpenChanged: Qt.callLater(root.resumeProposal)
    }

    // Text typed over whatever page is up: a Wi-Fi password, a code or PIN the pairing agent asks for.
    ValueEditor {
        id: prompts
        objectName: "prompts"
        anchors.fill: parent
        overhang: 0

        onClosed: {
            root.restoreFocus();
            // A cancelled sheet never calls back: a code still asked for after it closed is a no.
            var asked = root.pairingId;
            Qt.callLater(function () {
                if (asked !== 0 && root.pairingId === asked && root.pairingTyped) {
                    root.pairingId = 0;
                    api.screens.bluetooth.answer(false);
                }
                if (root.pairingWaits)
                    root.askPairing();
            });
        }
    }

    // The pairing agent's question on screen (its id, 0 for none; typed on the sheet or answered on the dialog), and whether one
    // waits for another question to leave the dialog.
    property int pairingId: 0
    property bool pairingTyped: false
    property bool pairingWaits: false

    Connections {
        target: api.screens.bluetooth
        function onRequestChanged() {
            root.askPairing();
        }
    }

    function askPairing() {
        var bt = api.screens.bluetooth;
        var request = bt.request;
        pairingWaits = false;
        if (request === null || request === undefined) {
            var shown = pairingId;
            pairingId = 0;
            if (shown !== 0 && pairingTyped) {
                prompts.hide();
                restoreFocus();
            } else if (shown !== 0 && confirm.open) {
                confirm.pending = null;
                confirm.hide();
                restoreFocus();
            }
            return;
        }
        if (pairingId === 0 && (confirm.open || prompts.open)) {
            pairingWaits = true;
            return;
        }
        var id = request.id;
        pairingId = id;
        pairingTyped = request.kind === "passkey" || request.kind === "pin";
        var answered = function (yes) {
            if (root.pairingId !== id)
                return;
            root.pairingId = 0;
            bt.answer(yes);
        };
        if (pairingTyped) {
            prompts.prompt(request.title, "", function (value) {
                if (root.pairingId !== id)
                    return;
                root.pairingId = 0;
                bt.answerText(value);
            }, request.kind === "passkey" ? "number" : "text");
        } else if (request.kind === "display") {
            confirm.choose(request.title, request.detail, [
                {
                    icon: "close",
                    label: "Cancel",
                    action: "cancel"
                }
            ], function () {
                answered(false);
            });
        } else {
            confirm.ask({
                message: request.title,
                detail: request.detail,
                no: "Cancel",
                yes: "Pair"
            }, answered);
        }
    }

    LaunchOverlay {
        id: launchOverlay
        objectName: "launchOverlay"
        anchors.fill: parent
        onFinished: {
            root.launching = false;
            if (root.activePage && root.activePage.leave)
                root.activePage.leave();
            root.restoreFocus();
        }
        onFailed: function (game, message) {
            Notices.fail("Could not launch" + (game ? " " + game.title : "") + (message ? ": " + message : ""));
        }
    }

    HomeFlip {
        id: flip
        objectName: "homeFlip"
        anchors.fill: parent
    }

    // The mouse back on a tab page takes the focus from the bar, without the pad's panel sound; the bar takes it through `pointed`.
    // A landing anywhere else (a detail, a sub page, the dock in its own window) is not the page's.
    Connections {
        target: Theme
        function onPointed(item) {
            if (root.focusOwner !== "chrome")
                return;
            for (var i = item; i; i = i.parent)
                if (i === pageArea) {
                    root.focusPage();
                    return;
                }
        }
        // The menu's backdrop lets a right click through to the cover under it: there it closes the menu, as B does.
        function onMenuRequested(pick) {
            if (root.menuOpen) {
                Sound.cancel();
                gameMenu.hide();
                gameMenu.dismissed();
                return;
            }
            pick();
            root.pageMenu();
        }
    }

    // Under everything, a right click is B.
    TapHandler {
        acceptedButtons: Qt.RightButton
        // A touch point has no buttons: unfiltered, a finger on nothing is B too.
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onTapped: api.keys.press("Cancel")
    }

    Connections {
        target: api.universe
        function onError(kind, message) {
            Notices.fail(message);
            root.pendingLaunch = null;
        }
        function onNotice(message) {
            Notices.show(message);
        }
        function onSessionEnded(sessionId, id, duration, end) {
            var game = api.allGames.byId(id);
            var minutes = Math.max(1, Math.round(duration / 60)) + " min";
            if (game && end === "crashed")
                Notices.fail(game.title + " crashed after " + minutes + " — its log is under Sessions and logs", "stop");
            else if (game && end === "killed")
                Notices.fail(game.title + " was killed after " + minutes + " — its log is under Sessions and logs", "stop");
            else if (game)
                Notices.show(game.title + " · " + minutes, "stop");
            var next = root.pendingLaunch;
            root.pendingLaunch = null;
            if (next)
                root.launchGame(next);
        }
    }

    // Installs proposed while a question was up: each asked once it closes, after a pairing that waits.
    property var proposals: []

    function resumeProposal() {
        if (confirm.open || pairingWaits || proposals.length === 0)
            return;
        var next = proposals[0];
        proposals = proposals.slice(1);
        var gameId = next[0], component = next[1], name = next[2], version = next[3];
        var ask = api.screens.components.question(component);
        var game = api.allGames.byId(gameId);
        confirm.ask({
            message: gameId ? "Install " + name + " " + version + " to play" + (game ? " " + game.title : "") + "?" : ask.message,
            detail: ask ? ask.detail : "",
            yes: gameId ? "Install and play" : "Install",
            no: "Not now"
        }, function (yes) {
            if (yes)
                api.screens.components.installFor(gameId, component);
        });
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
                root.launchGame(game);
        }
        function onMessage(text) {
            Notices.show(text);
        }
    }

    Connections {
        target: api.screens.controller
        function onMacroNotice(text) {
            Notices.show(text);
        }
        // A pad of a family never set up: the walk through its buttons, offered once.
        function onWalkOffered(family, name) {
            confirm.ask({
                message: "Set up the buttons of " + name + "?",
                detail: "Universe already knows this controller. Pressing each button in turn makes sure every one is where it should be. You can also do it later, from Settings › Controller.",
                yes: "Set up",
                no: "Not now"
            }, function (yes) {
                if (!yes) {
                    api.screens.controller.declineWalk(family);
                    return;
                }
                root.walkOnLanding = true;
                root.openSettings("controller");
            });
        }
    }

    Connections {
        target: api.home
        function onPressed() {
            root.homePressed();
        }
        // The unit gets a SIGTERM, a second one after ~3 s: the notice covers the wait.
        function onStopping(title) {
            Notices.show("Quitting " + title + "…", "stop");
        }
        function onChanged() {
            // Home from the dock over a loading game flips nothing: the launcher is already on screen under the poster, so the poster goes.
            var shown = api.home.shown;
            if (shown === "launcher" && root.lastShown === "game")
                root.landHome();
            else if (root.launching && launchOverlay.waiting && api.home.flipped)
                launchOverlay.handOver();
            root.lastShown = shown;
        }
    }

    property string lastShown: api.home.shown

    // A game that exits by itself leaves the launcher on screen too: no flip, nothing to zoom.
    function landHome() {
        var landing = api.home.takeLanding();
        if (root.launching || !api.home.flipped || api.home.frame === "") {
            api.home.covered();
            if (!root.launching && api.home.flipped && landing !== "") {
                clearToHome();
                openLanding(landing);
            }
            return;
        }
        clearToHome();
        var page = root.activePage;
        var tile = page && page.landOnPlaying ? page.landOnPlaying(flip) : null;
        // Under a page the frame fades rather than shrinking into a tile nobody sees; a quit lands on the tile's cover.
        flip.cover(landing === "" ? tile : null, tile && api.home.quitting ? page.playingCover() : "");
        openLanding(landing);
    }

    function clearToHome() {
        subReturn = null;
        subOpen = false;
        detailOpen = false;
        searchOpen = false;
        goToTab(0);
        focusPage();
    }

    function openLanding(landing) {
        if (landing === "controller") {
            openSettings("controller");
            return;
        }
        if (landing === "assistant") {
            openSub("pages/FormPage.qml", {
                module: "assistant"
            });
            return;
        }
        var game = landing !== "" ? api.allGames.byId(playingId) : null;
        if (!game)
            return;
        if (landing === "details")
            openDetail(game);
        else
            openSub("pages/" + {
                journal: "JournalPage",
                recordings: "RecordingsPage",
                screenshots: "ScreenshotsPage",
                sessions: "SessionsPage",
                achievements: "AchievementsPage"
            }[landing] + ".qml", {
                game: game
            });
    }

    // Quit the launcher (in the Universe session, log out), or what logind will do with the machine.
    function powerItems() {
        var can = api.system.actions;
        var items = [
            {
                icon: "exit",
                label: api.system.session ? "Log out" : "Quit Universe",
                action: api.system.session ? "logout" : "quit"
            }
        ];
        if (api.lock.available)
            items.push({
                icon: "lock",
                label: "Lock",
                action: "lock"
            });
        if (can.indexOf("suspend") >= 0)
            items.push({
                icon: "moon",
                label: "Suspend",
                action: "suspend"
            });
        if (can.indexOf("reboot") >= 0)
            items.push({
                icon: "refresh",
                label: "Reboot",
                action: "reboot"
            });
        if (can.indexOf("power_off") >= 0)
            items.push({
                icon: "power",
                label: "Power off",
                action: "power_off"
            });
        items.push({
            icon: "",
            label: "Stay",
            action: "",
            gap: true
        });
        return items;
    }

    // B held and Settings › About › Power.
    function askPower() {
        var session = api.universe.currentSession;
        var can = api.system.actions;
        var items = powerItems();
        var detail = api.system.steam ? "Back to Steam, whose menu has the power options." : session && can.length > 0 ? "Suspend keeps " + session.title + " running. The others close it." : "";
        confirm.choose("Power", detail, items, function (action) {
            if (action === "quit" || action === "logout")
                Qt.quit();
            else if (action === "lock")
                api.lock.lock();
            else if (action === "suspend")
                api.system.run("suspend");
            else if (action === "reboot" || action === "power_off")
                confirmPower(action, session);
        });
    }

    function confirmPower(action, session) {
        var reboot = action === "reboot";
        confirm.ask({
            message: reboot ? "Reboot the computer?" : "Power off the computer?",
            detail: session ? session.title + " is closed first." : "",
            yes: reboot ? "Reboot" : "Power off",
            no: "Cancel",
            index: 0
        }, function (yes) {
            if (!yes)
                return;
            Notices.show(reboot ? "Rebooting…" : "Powering off…", "power");
            api.system.run(action);
        });
    }

    Connections {
        target: api.keys
        function onCancelHeld() {
            if (root.launching || launchOverlay.running || confirm.open || root.searchOpen || root.menuOpen || (root.activePage && root.activePage.modal))
                return;
            root.askPower();
        }
    }

    Connections {
        target: api.system
        function onFailed(action, message) {
            Notices.fail("Could not " + ({
                    suspend: "suspend",
                    reboot: "reboot",
                    power_off: "power off"
                })[action] + ": " + message, "power");
        }
        function onControlFailed(id, message) {
            Notices.fail(message, "bolt");
        }
    }

    Connections {
        target: api.screens.pendingJournals
        function onAppeared(session, title) {
            Notices.show("Journal: writing " + title + "…", "journal:" + session);
        }
        function onResolved(session, id, state, text) {
            if (state === "failed")
                Notices.fail("Journal failed: " + text, "journal:" + session);
            else
                Notices.show((state === "deferred" ? "Journal put off: " : "Journal: ") + text, "journal:" + session);
        }
    }

    Keys.onPressed: function (event) {
        if (root.launching || root.subOpen || launchOverlay.running || confirm.open) {
            event.accepted = true;
            return;
        }
        if (event.isAutoRepeat)
            return;
        event.accepted = true;
        if (api.keys.isMenu(event)) {
            if (!root.menuOpen && !pageMenu())
                Sound.edge();
        } else if (api.keys.isPrevPage(event)) {
            Sound.space();
            stepTab(-1);
        } else if (api.keys.isNextPage(event)) {
            Sound.space();
            stepTab(1);
        } else if (api.keys.isAccept(event)) {
            root.acceptHeld = true;
            holdTimer.restart();
        } else if (api.keys.isDetails(event)) {
            if (root.focusTarget)
                openDetail(root.focusTarget.currentGame);
        } else if (api.keys.isCancel(event) && root.tabIndex !== 0) {
            Sound.cancel();
            goToTab(0);
        } else {
            event.accepted = false;
        }
    }

    Keys.onReleased: function (event) {
        // Pegasus repeats a held button as release/press pairs flagged auto-repeat.
        if (event.isAutoRepeat || !api.keys.isAccept(event) || !root.acceptHeld)
            return;
        event.accepted = true;
        root.acceptHeld = false;
        holdTimer.stop();
        if (root.launching || launchOverlay.running || confirm.open || root.detailOpen || root.menuOpen || !root.focusTarget)
            return;
        launchGame(root.focusTarget.currentGame);
    }
}
