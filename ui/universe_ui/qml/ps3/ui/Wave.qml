import QtQuick
import "../core"
import "Months.js" as Months
import "Sheets.js" as Sheets

// The XMB's background: the colour's backdrop, three lit sheets of silk and their flakes.
Item {
    id: wave

    property bool running: true
    property real time: 40

    readonly property var colours: {
        Theme.clock;
        return Months.backdrop(Theme.waveColour, Theme.waveDayNight, new Date()).map(function (c) {
            return Qt.rgba(c[0], c[1], c[2], 1);
        });
    }
    readonly property bool sparkling: Theme.waveStyle !== "classic" && Theme.waveSparkles

    Timer {
        interval: 33
        repeat: true
        running: wave.running && wave.visible && !Theme.still
        onTriggered: wave.time += 0.033 * Theme.waveSpeed
    }

    Loader {
        anchors.fill: parent
        sourceComponent: Theme.software ? painted : shaded
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.15 * Theme.waveBrightness
    }

    Component {
        id: shaded

        Item {
            ShaderEffect {
                anchors.fill: parent
                property real time: wave.time % 3600
                property real sparkle: wave.sparkling ? Theme.waveAmount : 0
                property size res: Qt.size(width, height)
                property color topColour: wave.colours[0]
                property color midColour: wave.colours[1]
                property color bottomColour: wave.colours[2]
                property color leftColour: wave.colours[3]
                property color rightColour: wave.colours[4]
                blending: false
                fragmentShader: Qt.resolvedUrl("../assets/shaders/backdrop.frag.qsb")
            }
            Repeater {
                model: 3
                ShaderEffect {
                    required property int index
                    anchors.fill: parent
                    property real time: wave.time % 3600
                    property real amount: Theme.waveAmount
                    property real sheetIndex: index
                    property size res: Qt.size(width, height)
                    mesh: GridMesh {
                        resolution: Qt.size(180, 24)
                    }
                    vertexShader: Qt.resolvedUrl("../assets/shaders/ribbon.vert.qsb")
                    fragmentShader: Qt.resolvedUrl("../assets/shaders/ribbon.frag.qsb")
                }
            }
        }
    }

    Component {
        id: painted

        Canvas {
            readonly property var colours: wave.colours
            readonly property real amount: Theme.waveAmount
            onColoursChanged: requestPaint()
            onAmountChanged: requestPaint()

            onPaint: {
                var ctx = getContext("2d");
                ctx.reset();
                var back = ctx.createLinearGradient(0, 0, 0, height);
                back.addColorStop(0, colours[0]);
                back.addColorStop(0.5, colours[1]);
                back.addColorStop(1, colours[2]);
                ctx.fillStyle = back;
                ctx.fillRect(0, 0, width, height);
                ctx.scale(width / 1920, height / 1080);
                for (var k = 0; k < 3; k++) {
                    var edges = [0, 1].map(function (v) {
                        var points = [];
                        for (var i = 0; i <= 96; i++)
                            points.push(Sheets.sheet(i / 96, v, k, wave.time));
                        return points;
                    });
                    ctx.beginPath();
                    edges[0].forEach(function (p, i) {
                        if (i)
                            ctx.lineTo(p.x, p.y);
                        else
                            ctx.moveTo(p.x, p.y);
                    });
                    edges[1].slice().reverse().forEach(function (p) {
                        ctx.lineTo(p.x, p.y);
                    });
                    ctx.closePath();
                    ctx.fillStyle = Qt.rgba(0.94, 0.93, 1, 0.07 * amount);
                    ctx.fill();
                    ctx.strokeStyle = Qt.rgba(0.94, 0.93, 1, 0.16 * amount);
                    ctx.lineWidth = 2;
                    ctx.stroke();
                }
            }
        }
    }
}
