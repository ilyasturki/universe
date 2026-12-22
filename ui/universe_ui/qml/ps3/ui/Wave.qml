import QtQuick
import "../core"
import "Months.js" as Months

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
    // The console's ribbon is widest and greyest at dusk.
    readonly property real evening: {
        Theme.clock;
        return Math.sin(Math.PI * Months.darkness(Theme.waveColour, Theme.waveDayNight, new Date()));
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
                    property real evening: wave.evening
                    property size res: Qt.size(width, height)
                    property color midColour: wave.colours[1]
                    property color leftColour: wave.colours[3]
                    property color rightColour: wave.colours[4]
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

        Rectangle {
            gradient: Gradient {
                GradientStop {
                    position: 0
                    color: wave.colours[0]
                }
                GradientStop {
                    position: 0.5
                    color: wave.colours[1]
                }
                GradientStop {
                    position: 1
                    color: wave.colours[2]
                }
            }

            Image {
                anchors.fill: parent
                source: Qt.resolvedUrl("../assets/wave-still.png")
                opacity: Math.min(1, Theme.waveAmount)
            }
        }
    }
}
