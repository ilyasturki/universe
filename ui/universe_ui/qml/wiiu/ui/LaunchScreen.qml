import QtQuick
import "../core"

Item {
    id: screen

    property var game: null
    property bool waiting: false
    property string launchedSession: ""
    readonly property bool running: sequence.running || waiting || settle.running

    signal finished
    signal failed(var game, string message)

    function begin(target) {
        if (running)
            return;
        game = target;
        launchedSession = "";
        sequence.start();
    }

    function reset() {
        settle.stop();
        waiting = false;
        launchedSession = "";
        frame.opacity = 0.0;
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

    // The console's loading sheet: the icon and the name on a white card with round shoulders, no zoom from the grid.
    Rectangle {
        id: frame

        anchors.fill: parent
        color: "#d5d8d7"
        opacity: 0.0
        visible: opacity > 0.001

        Rectangle {
            x: Theme.dp(44)
            y: Theme.dp(56)
            width: parent.width - 2 * x
            height: parent.height - y + radius
            radius: Theme.dp(164)
            gradient: Gradient {
                GradientStop {
                    position: 0
                    color: "#f7f9f8"
                }
                GradientStop {
                    position: 1
                    color: "#e9ebea"
                }
            }
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: -Theme.dp(30)
            width: Theme.dp(190)
            height: width
            radius: Theme.dp(14)
            color: "white"

            Image {
                anchors.fill: parent
                anchors.margins: Theme.dp(6)
                source: screen.game ? String(screen.game.assets.square || screen.game.assets.boxFront || "") : ""
                sourceSize: Qt.size(384, 384)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 + Theme.dp(110)
            width: parent.width - Theme.dp(300)
            horizontalAlignment: Text.AlignHCenter
            text: screen.game ? screen.game.title : ""
            color: Theme.text
            elide: Text.ElideRight
            font.family: Theme.sans
            font.pixelSize: Theme.sp(50)
        }
    }

    SequentialAnimation {
        id: sequence

        NumberAnimation {
            target: frame
            property: "opacity"
            to: 1.0
            duration: 200
            easing.type: Easing.InQuad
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
