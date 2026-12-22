import QtQuick
import "../core"
import "../sound"

// The game's art grows out of where it was started to fill the screen, its logo drops in, and the launch waits under it.
Item {
    id: screen

    objectName: "launchScreen"
    property var game: null
    property bool waiting: false
    property string launchedSession: ""
    readonly property bool running: sequence.running || waiting || settle.running

    signal finished
    signal failed(var game, string message)

    property rect origin: Qt.rect(0, 0, width, height)
    property real grown: 0
    // Started from a full-width picture: what is under it stays in sight and leaves as it grows.
    readonly property bool pushes: origin.width >= width
    // The picture's own logo, left where it was to fade as the art grows.
    property Item leaving: null

    function begin(target, from) {
        if (running)
            return;
        game = target;
        launchedSession = "";
        if (from) {
            var p = from.mapToItem(screen, 0, 0);
            origin = Qt.rect(p.x, p.y, from.width, from.height);
        } else
            origin = Qt.rect(0, 0, width, height);
        leaving = from && from.logoItem ? from.logoItem : null;
        if (leaving) {
            var at = leaving.mapToItem(screen, 0, 0);
            ghost.x = at.x;
            ghost.y = at.y;
        }
        ghost.opacity = 1;
        ghost.scale = 1;
        grown = 0;
        frame.opacity = 0;
        hero.opacity = 1;
        block.drop = -Theme.dp(300);
        block.opacity = 0;
        Sound.play("launch");
        hold.duration = from && pushes ? 70 : 0;
        entrance.restart();
        sequence.restart();
    }

    function reset() {
        settle.stop();
        entrance.stop();
        waiting = false;
        launchedSession = "";
        frame.opacity = 0;
        game = null;
    }

    function done() {
        reset();
        finished();
    }

    // The player called it off.
    function cancel() {
        if (!running)
            return;
        sequence.stop();
        if (waiting && launchedSession === "")
            api.home.stop();
        done();
    }

    function abort(message) {
        var g = game;
        sequence.stop();
        done();
        failed(g, message);
    }

    Connections {
        target: api.universe
        function onLaunched(sessionId, id) {
            if (screen.waiting && screen.game && screen.game.id === id)
                screen.launchedSession = sessionId;
        }
        function onSessionShown(sessionId, ok) {
            if (!screen.waiting || sessionId !== screen.launchedSession)
                return;
            if (ok)
                screen.done();
            else
                settle.restart();
        }
        function onLaunchFailed(id, message) {
            if (screen.game && screen.game.id === id)
                screen.abort(message);
        }
        function onLaunchCalledOff(id) {
            if (screen.game && screen.game.id === id)
                screen.done();
        }
        function onSessionEnded(sessionId, id, duration) {
            if (screen.waiting && sessionId === screen.launchedSession)
                screen.done();
        }
    }

    Item {
        id: frame

        anchors.fill: parent
        opacity: 0
        visible: opacity > 0.001

        Rectangle {
            x: screen.pushes ? hero.x : 0
            y: screen.pushes ? hero.y : 0
            width: screen.pushes ? hero.width : parent.width
            height: screen.pushes ? hero.height : parent.height
            color: Theme.launchGround
        }

        Image {
            id: hero

            x: screen.origin.x * (1 - screen.grown)
            y: screen.origin.y * (1 - screen.grown)
            width: screen.origin.width + (parent.width - screen.origin.width) * screen.grown
            height: screen.origin.height + (parent.height - screen.origin.height) * screen.grown
            source: screen.game ? [screen.game.assets.background, screen.game.assets.banner, screen.game.assets.boxFront].map(String).filter(Boolean)[0] || "" : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 1920
            clip: true
        }

        Image {
            id: ghost

            visible: screen.leaving !== null
            width: screen.leaving ? screen.leaving.width : 0
            height: screen.leaving ? screen.leaving.height : 0
            source: screen.leaving ? screen.leaving.source : ""
            fillMode: Image.PreserveAspectFit
            horizontalAlignment: Image.AlignLeft
            verticalAlignment: Image.AlignBottom
            sourceSize.width: 1040
        }

        // The logo, a rule and what the launch waits for, dropping in together.
        Item {
            id: block

            property real drop: 0
            readonly property real middle: parent.height / 2
            readonly property real textGrow: Math.max(1, Theme.textScale)

            width: parent.width
            height: parent.height
            y: drop

            Image {
                id: logo

                anchors.horizontalCenter: parent.horizontalCenter
                y: block.middle - Theme.dp(195) - height / 2
                width: Theme.dp(340)
                height: Theme.dp(130)
                source: screen.game ? screen.game.assets.logo : ""
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                sourceSize.width: 840
            }

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                y: Theme.dp(80)
                width: parent.width * 0.6
                height: block.middle - Theme.dp(120) - y
                fontSizeMode: Text.Fit
                minimumPixelSize: Theme.sp(Theme.fontBody)
                visible: logo.status !== Image.Ready
                text: screen.game ? screen.game.title : ""
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignBottom
                wrapMode: Text.WordWrap
                elide: Text.ElideRight
                font.pixelSize: Theme.sp(48)
                font.weight: Font.ExtraBold
            }

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: block.middle - Theme.dp(90)
                width: parent.width / 2
                height: 1
                color: Theme.hairline
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: block.middle + Theme.dp(109) - height / 2
                spacing: Theme.dp(16)

                Item {
                    id: spinner

                    property int step: 0

                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(32) * block.textGrow
                    height: width

                    Repeater {
                        model: 8

                        Item {
                            required property int index

                            anchors.fill: parent
                            rotation: index * 45
                            opacity: 0.25 + 0.75 * ((index - spinner.step + 8) % 8) / 7

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: parent.width * 0.12
                                height: parent.height * 0.28
                                radius: width / 2
                                color: Theme.text
                            }
                        }
                    }

                    Timer {
                        interval: 100
                        running: frame.visible
                        repeat: true
                        onTriggered: spinner.step = (spinner.step + 1) % 8
                    }
                }

                Label {
                    objectName: "launchStatus"
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Starting launch…"
                    font.pixelSize: Theme.sp(Theme.fontBody)
                    font.weight: Font.DemiBold
                }
            }
        }
    }

    SequentialAnimation {
        id: entrance

        PauseAnimation {
            id: hold
        }

        NumberAnimation {
            target: frame
            property: "opacity"
            to: 1
            duration: 130
        }

        ParallelAnimation {
            NumberAnimation {
                target: screen
                property: "grown"
                to: 1
                duration: 800
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curvePageIn
            }
            NumberAnimation {
                target: hero
                property: "opacity"
                to: 0.2
                duration: 800
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curveEase
            }
            NumberAnimation {
                target: ghost
                property: "opacity"
                to: 0
                duration: 250
            }
            NumberAnimation {
                target: ghost
                property: "scale"
                to: 1.7
                duration: 250
            }
            NumberAnimation {
                target: block
                property: "drop"
                to: 0
                duration: 800
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curvePageIn
            }
            SequentialAnimation {
                PauseAnimation {
                    duration: 150
                }
                NumberAnimation {
                    target: block
                    property: "opacity"
                    to: 1
                    duration: 350
                }
            }
        }
    }

    SequentialAnimation {
        id: sequence

        PauseAnimation {
            duration: 490
        }
        ScriptAction {
            script: {
                if (screen.game) {
                    screen.waiting = true;
                    screen.game.launch();
                }
            }
        }
    }

    // Nobody could tell when the window came up (no shell extension): the screen holds this long.
    Timer {
        id: settle
        interval: 1500
        onTriggered: screen.done()
    }
}
