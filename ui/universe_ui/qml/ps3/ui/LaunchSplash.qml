import QtQuick
import "../core"

Item {
    id: splash

    property var game: null
    property bool waiting: false
    property string launchedSession: ""
    readonly property bool running: sequence.running || waiting || settle.running

    signal finished
    signal failed(var game, string message)

    readonly property url art: {
        if (!game)
            return "";
        var a = game.assets;
        return String(a.banner) !== "" ? a.banner : String(a.background) !== "" ? a.background : a.boxFront;
    }

    function begin(target) {
        if (running)
            return;
        game = target;
        launchedSession = "";
        sequence.start();
    }

    function reset() {
        sequence.stop();
        appear.stop();
        settle.stop();
        waiting = false;
        launchedSession = "";
        frame.opacity = 0.0;
        mark.opacity = 0.0;
        game = null;
    }

    function done() {
        reset();
        finished();
    }

    function abort(message) {
        var g = game;
        done();
        failed(g, message);
    }

    Connections {
        target: api.universe
        function onLaunched(sessionId, id) {
            if (splash.waiting && splash.game && splash.game.id === id)
                splash.launchedSession = sessionId;
        }
        function onSessionShown(sessionId, ok) {
            if (!splash.waiting || sessionId !== splash.launchedSession)
                return;
            if (ok)
                splash.done();
            else
                settle.restart();
        }
        function onLaunchFailed(id, message) {
            if (splash.game && splash.game.id === id)
                splash.abort(message);
        }
        function onLaunchCalledOff(id) {
            if (splash.game && splash.game.id === id)
                splash.done();
        }
        function onSessionEnded(sessionId, id, duration) {
            if (splash.waiting && sessionId === splash.launchedSession)
                splash.done();
        }
    }

    Rectangle {
        id: frame

        anchors.fill: parent
        color: "black"
        opacity: 0.0
        visible: opacity > 0.001

        Column {
            id: mark

            opacity: 0.0
            anchors.centerIn: parent
            spacing: Theme.dp(28)

            XIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Theme.dp(Theme.gameW)
                height: Theme.dp(Theme.gameH)
                kind: "pad"
                picture: splash.art
            }

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, splash.width - Theme.dp(400))
                text: splash.game ? splash.game.title : ""
                font.pixelSize: Theme.sp(Theme.fontRow)
            }
        }
    }

    SequentialAnimation {
        id: sequence

        NumberAnimation {
            target: frame
            property: "opacity"
            to: 1.0
            duration: 270
            easing.type: Easing.OutCubic
        }
        PauseAnimation {
            duration: 330
        }
        ScriptAction {
            script: {
                if (splash.game) {
                    appear.start();
                    splash.waiting = true;
                    splash.game.launch();
                }
            }
        }
    }

    NumberAnimation {
        id: appear

        target: mark
        property: "opacity"
        to: 1.0
        duration: 700
    }

    Timer {
        id: settle
        interval: 1500
        onTriggered: splash.done()
    }
}
