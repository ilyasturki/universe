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
        grown = 0;
        frame.opacity = 0;
        hero.opacity = 1;
        block.drop = -Theme.dp(300);
        block.opacity = 0;
        Sound.play("launch");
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
            anchors.fill: parent
            color: Theme.stage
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

        Column {
            id: block

            property real drop: 0

            anchors.horizontalCenter: parent.horizontalCenter
            y: (parent.height - height) / 2 + drop
            width: parent.width * 0.6
            spacing: Theme.dp(40)

            Image {
                id: logo

                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(parent.width, Theme.dp(720))
                height: status === Image.Ready ? Theme.dp(320) : 0
                source: screen.game ? screen.game.assets.logo : ""
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                sourceSize.width: 1440
            }

            Label {
                width: parent.width
                visible: logo.status !== Image.Ready
                text: screen.game ? screen.game.title : ""
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
                font.pixelSize: Theme.sp(64)
                font.weight: Font.ExtraBold
            }

            Label {
                objectName: "launchStatus"
                width: parent.width
                text: "Starting launch…"
                horizontalAlignment: Text.AlignHCenter
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontBody)
            }
        }
    }

    ParallelAnimation {
        id: entrance

        NumberAnimation {
            target: frame
            property: "opacity"
            to: 1
            duration: 130
        }

        SequentialAnimation {
            PauseAnimation {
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
                }
                NumberAnimation {
                    target: block
                    property: "drop"
                    to: 0
                    duration: 800
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.curvePageIn
                }
                NumberAnimation {
                    target: block
                    property: "opacity"
                    to: 1
                    duration: 400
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
