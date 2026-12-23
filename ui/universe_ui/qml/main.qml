import QtQuick
import QtQuick.Window
import "core"
import "kit" as Kit
import "ui"

Window {
    id: window

    width: 1920
    height: 1080
    visibility: api.fullscreen ? Window.FullScreen : Window.Windowed
    color: api.theme.ground
    title: "Universe"

    Loader {
        id: look

        objectName: "look"
        anchors.fill: parent
        source: api.theme.entry
        focus: true

        onLoaded: {
            var notice = api.theme.takeNotice();
            if (notice)
                Notices.fail(notice);
            Notices.show(api.takeNotice());
        }
        // Out of the status change: the fall back changes this very source.
        onStatusChanged: {
            if (status === Loader.Error)
                Qt.callLater(api.theme.failed);
        }
    }

    // Out here, an action's result outlives the page that started it.
    Connections {
        target: api.screens.gameData
        function onFinished(key, ok, message) {
            if (ok)
                Notices.show(message);
            else
                Notices.fail(message);
        }
    }

    Connections {
        target: api.screens.storage
        function onFinished(key, ok, message) {
            if (ok)
                Notices.show(message);
            else
                Notices.fail(message);
        }
    }

    Connections {
        target: api.screens.sources
        function onFinished(key, ok, message) {
            if (ok)
                Notices.show(message);
            else
                Notices.fail(message);
        }
    }

    Connections {
        target: api.screens.add
        function onMessage(text) {
            Notices.show(text);
        }
        function onFailed(text) {
            Notices.fail(text);
        }
    }

    // The old screen as it was (the ground alone at the start of a first run) while the new look is built under it: lifts once the setup card is up.
    Item {
        id: setupCover

        objectName: "setupCover"
        property bool held: api.screens.onboarding.resuming
        property bool covering: false
        anchors.fill: parent
        opacity: 0.0
        visible: opacity > 0.01
        // The first run opens on the ground alone: the Home never shows before the setup card is up.
        Component.onCompleted: {
            if (held) {
                opacity = 1.0;
                covering = true;
            }
        }
        onHeldChanged: {
            if (!held && covering) {
                covering = false;
                uncover.restart();
                Qt.callLater(api.keys.releaseInput);
            }
        }

        Rectangle {
            anchors.fill: parent
            color: api.theme.ground
            visible: frozen.status !== Image.Ready
        }

        Image {
            id: frozen

            anchors.fill: parent
            cache: false
            fillMode: Image.Stretch
        }

        NumberAnimation {
            id: uncover

            target: setupCover
            property: "opacity"
            to: 0.0
            duration: 240
        }

        // The setup card never came up in the new look: the screen is given back rather than held for good.
        Timer {
            interval: 5000
            running: setupCover.covering
            onTriggered: api.screens.onboarding.landed()
        }
    }

    Connections {
        target: api.screens.onboarding
        function onLookPicked(ident) {
            api.keys.holdInput();
            var size = Qt.size(Math.round(look.width * window.Screen.devicePixelRatio), Math.round(look.height * window.Screen.devicePixelRatio));
            var grabbed = look.item && look.grabToImage(function (result) {
                frozen.source = result.url;
                window.switchLook(ident);
            }, size);
            if (!grabbed)
                window.switchLook(ident);
        }
    }

    function switchLook(ident) {
        uncover.stop();
        setupCover.opacity = 1.0;
        setupCover.covering = true;
        if (!api.theme.pick(ident)) {
            api.screens.onboarding.pickLook("");
            api.keys.releaseInput();
        }
    }

    // Without a gamescope of ours nothing can be drawn over the game: the panel opens here.
    Kit.AskOverlay {
        anchors.fill: parent
        source: Qt.resolvedUrl(api.theme.ask)
        unit: Math.max(0.66, window.height / 1080)
        shows: !api.ask.overGame
    }

    LockScreen {
        anchors.fill: parent
        look: api.theme.lock === "" ? "" : Qt.resolvedUrl(api.theme.lock)
    }

    // Out here, it outlives the withdrawn look it names.
    QtObject {
        id: withdrawal

        readonly property string text: api.screens.addons.withdrawal
        readonly property bool seen: text !== "" && look.status === Loader.Ready && !api.boot.running && !api.lock.locked && api.home.shown !== "game"

        function say() {
            if (seen)
                Notices.keep(text, "withdrawn");
        }
        onSeenChanged: say()
        onTextChanged: say()
    }

    Timer {
        interval: 1000
        running: withdrawal.seen && Notices.current !== null && Notices.current.key === "withdrawn"
        onTriggered: api.screens.addons.withdrawalShown()
    }

    Connections {
        target: api.lock
        function onFinished(text) {
            Notices.show(text);
        }
    }

    // Outside the Loader, so a theme switch never replays it.
    Boot {
        anchors.fill: parent
    }
}
