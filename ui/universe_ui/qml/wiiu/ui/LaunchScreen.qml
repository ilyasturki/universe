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

    function begin(target, from) {
        if (running)
            return;
        game = target;
        launchedSession = "";
        if (from) {
            var r = from.mapToItem(screen, 0, 0, from.width, from.height);
            halo.x = r.x;
            halo.y = r.y;
            halo.width = r.width;
            halo.height = r.height;
        }
        halo.shown = !!from;
        sequence.start();
    }

    function reset() {
        sequence.stop();
        halo.shown = false;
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

    // While the software starts, the pressed icon glows where it stands, then the sheet covers it.
    Item {
        id: halo

        property bool shown: false

        opacity: shown ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: 300
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.dp(34)
            color: "transparent"
            border.width: Theme.dp(14)
            border.color: Theme.focus
        }

        Repeater {
            model: 4

            Rectangle {
                required property int index

                anchors.fill: parent
                anchors.margins: -Theme.dp(10 + 11 * index)
                radius: Theme.dp(34 + 11 * index)
                color: "transparent"
                border.width: Theme.dp(12)
                border.color: Theme.focus
                opacity: 0.5 - 0.11 * index
            }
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

        ScriptAction {
            script: {
                if (screen.game) {
                    screen.waiting = true;
                    screen.game.launch();
                }
            }
        }
        PauseAnimation {
            duration: halo.shown ? 640 : 0
        }
        NumberAnimation {
            target: frame
            property: "opacity"
            to: 1.0
            duration: 200
            easing.type: Easing.InQuad
        }
    }

    // Nobody could tell when the window came up (no shell extension): the screen holds this long.
    Timer {
        id: settle
        interval: 1500
        onTriggered: screen.done()
    }
}
