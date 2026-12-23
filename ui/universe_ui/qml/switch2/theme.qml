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
        Qt.resolvedUrl("pages/SoftwareInfoPage.qml"),
        Qt.resolvedUrl("pages/SoftwareOptionsPage.qml"),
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
    settingsName: "System Settings"
    focusTarget: !onHome ? topPage : homeFocus === "bar" ? bottomBar : homeFocus === "user" ? topBar : home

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
    function choosePower(items, done) {
        choose("Power Options", items, done);
    }

    function closeQuestion(title) {
        return {
            message: "Close the software?",
            detail: "Unsaved progress in " + title + " will be lost.",
            close: "Close"
        };
    }

    function resetHome() {
        homeFocus = "home";
    }
    function homeBack() {
        if (homeFocus === "home")
            return false;
        Sound.play("back");
        homeFocus = "home";
        home.forceActiveFocus();
        return true;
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

    readonly property var hints: dialog.open ? dialog.hints : sheet.open ? sheet.hints : picker.open ? picker.hints : folder.open ? folder.hints : !onHome && topPage ? topPage.hints : homeFocus === "bar" ? bottomBar.hints : homeFocus === "user" ? topBar.hints : home.hints

    function openBar(item) {
        if (item.id === "power")
            askPower();
        else
            push(item.source, {});
    }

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

    // The page Quick Settings or the assistant asked for over the game.
    function openLanding(landing) {
        var page = {
            controller: ["pages/ControllersPage.qml",
                {}
            ],
            assistant: ["pages/FormPage.qml",
                {
                    module: "assistant"
                }
            ]
        }[landing];
        if (page)
            push(page[0], page[1]);
    }

    Connections {
        target: api.home
        function onChanged() {
            if (api.home.shown === "launcher")
                root.openLanding(api.home.takeLanding());
        }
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
}
