import QtQuick
import "../core"
import "../../ui" as Base

// A glass icon; `lift` runs 0 to 1 as it swells under the cursor.
Item {
    id: tile

    property var game: null
    // The colour of the folder the icon stands in, clear on the menu: it tints the glass and the empty slots.
    property color tint: "transparent"
    readonly property bool tinted: tint.a > 0
    readonly property color slot: tinted ? Qt.tint(Theme.slot, Qt.alpha(tint, 0.22)) : Theme.slot
    // False when the cursor leaves with the page: the icon then settles at once.
    property bool linger: true
    property bool focused: false
    property bool running: false
    readonly property bool installing: !empty && game.installing === true
    property real lift: 0
    readonly property bool empty: game === null || game === undefined
    readonly property real body: Theme.dp(220) + Theme.dp(56) * lift
    // A game, or what the grid draws like one: { kind: "app" } or { kind: "folder", color, minis }.
    readonly property string kind: empty || game.kind === undefined ? "" : game.kind
    readonly property bool isFolder: kind === "folder"
    readonly property url squareSource: empty ? "" : game.assets.square
    readonly property url boxSource: empty ? "" : game.assets.boxFront
    readonly property bool hasSquare: String(squareSource) !== "" && square.status !== Image.Error
    readonly property bool hasBox: !hasSquare && String(boxSource) !== "" && box.status !== Image.Error

    width: Theme.dp(220)
    height: width
    z: focused ? 2 : lift > 0 ? 1 : 0

    Accessible.ignored: empty
    Accessible.role: Accessible.Button
    Accessible.name: empty ? "" : game.title
    Accessible.focusable: true
    Accessible.focused: focused

    states: State {
        name: "up"
        when: tile.focused
        PropertyChanges {
            tile.lift: 1
        }
    }
    // Console timing: the new icon swells over three frames, the old one starts a frame later.
    transitions: [
        Transition {
            to: "up"
            NumberAnimation {
                property: "lift"
                duration: 50
                easing.type: Easing.OutQuad
            }
        },
        Transition {
            from: "up"
            SequentialAnimation {
                PauseAnimation {
                    duration: tile.linger ? 17 : 0
                }
                NumberAnimation {
                    property: "lift"
                    duration: 50
                    easing.type: Easing.OutQuad
                }
            }
        }
    ]

    Item {
        anchors.centerIn: parent
        width: Math.round(tile.body)
        height: width

        Repeater {
            model: tile.empty ? 0 : 3

            Rectangle {
                required property int index
                x: -Theme.dp(index * 2)
                y: Theme.dp(6 + index * 2)
                width: parent.width - 2 * x
                height: parent.height
                radius: Theme.dp(34 + index * 2)
                color: Qt.rgba(0.16, 0.24, 0.24, 0.08)
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.dp(32)
            color: tile.empty ? tile.slot : "white"
            border.width: Theme.dp(2)
            border.color: tile.tinted ? Qt.tint(Theme.glassEdge, Qt.alpha(tile.tint, 0.5)) : Theme.glassEdge
            gradient: tile.empty ? null : bevel

            Gradient {
                id: bevel
                GradientStop {
                    position: 0
                    color: "#ffffff"
                }
                GradientStop {
                    position: 1
                    color: tile.tinted ? Qt.tint("#cdd5d5", Qt.alpha(tile.tint, 0.4)) : "#cdd5d5"
                }
            }

            // Filled, not stroked: the layout check reads a stroke around nothing as a focus frame.
            Rectangle {
                anchors.fill: parent
                anchors.margins: Theme.dp(tile.empty ? 3 : 9)
                radius: Theme.dp(tile.empty ? 29 : 24)
                color: tile.empty ? "white" : tile.tinted ? Qt.tint("#d5dcdc", Qt.alpha(tile.tint, 0.3)) : "#d5dcdc"
                opacity: tile.empty ? 0.6 : 1

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: Theme.dp(3)
                    radius: Theme.dp(tile.empty ? 26 : 21)
                    color: tile.empty ? tile.slot : "#f8fafa"
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.dp(34)
            color: Theme.focus
            border.width: Theme.dp(3)
            border.color: Theme.focusEdge
            opacity: tile.empty ? 0 : tile.lift
            visible: opacity > 0
        }

        Base.RoundedMask {
            id: art
            objectName: "iconFrame"
            width: Theme.dp(190) + Theme.dp(34) * tile.lift
            // Under the cursor the picture squashes upward and leaves the plate to the word.
            height: Theme.dp(190) - Theme.dp(4) * tile.lift
            x: (parent.width - width) / 2
            y: Theme.dp(15) + Theme.dp(11) * tile.lift
            radius: Theme.dp(18)
            visible: !tile.empty

            Item {
                id: picture
                width: art.width
                height: art.width
                transform: Scale {
                    yScale: art.height / art.width
                }

                Rectangle {
                    anchors.fill: parent
                    color: tile.kind === "app" ? "#f4f6f6" : tile.isFolder ? tile.game.color : Theme.artShade
                }

                Grid {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: parent.height * 0.08
                    visible: tile.isFolder
                    columns: 3
                    spacing: parent.width * 0.035

                    Repeater {
                        model: tile.isFolder ? 9 : 0

                        Rectangle {
                            required property int index
                            readonly property var mini: tile.game.minis[index]
                            width: art.width * 0.24
                            height: width
                            radius: width * 0.18
                            color: mini === undefined ? Qt.rgba(1, 1, 1, 0.35) : "white"

                            Image {
                                anchors.fill: parent
                                anchors.margins: 1
                                source: parent.mini || ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                mipmap: true
                                sourceSize: Qt.size(96, 96)
                            }
                        }
                    }
                }

                Text {
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: parent.height * 0.03
                    x: parent.width * 0.06
                    width: parent.width * 0.88
                    visible: tile.isFolder && tile.lift < 0.5
                    text: tile.isFolder ? tile.game.title : ""
                    color: "white"
                    font.family: Theme.sans
                    font.weight: Font.Bold
                    font.pixelSize: Theme.dp(24)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                }

                Image {
                    anchors.fill: parent
                    anchors.margins: parent.width * 0.1
                    visible: tile.kind === "app"
                    source: tile.kind === "app" ? tile.game.icon : ""
                    sourceSize: Qt.size(256, 256)
                    mipmap: true
                }

                Image {
                    id: square
                    objectName: "iconArt"
                    anchors.fill: parent
                    source: tile.squareSource
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    mipmap: true
                    sourceSize: Qt.size(384, 384)
                    visible: tile.hasSquare
                }

                BoxArt {
                    id: box
                    anchors.fill: parent
                    source: String(tile.squareSource) === "" || square.status === Image.Error ? tile.boxSource : ""
                    pixels: 384
                    visible: tile.hasBox
                }

                Text {
                    anchors.fill: parent
                    anchors.margins: Theme.dp(10)
                    visible: !tile.hasSquare && !tile.hasBox && !tile.isFolder && tile.kind !== "app"
                    objectName: "tileTitle"
                    text: tile.empty ? "" : tile.game.title
                    color: Theme.text
                    font.family: Theme.sans
                    font.weight: Font.Medium
                    font.pixelSize: Theme.dp(28)
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    wrapMode: Text.Wrap
                    elide: Text.ElideRight
                    maximumLineCount: 4
                }
            }
        }

        // The game a session runs keeps a green tab on its icon.
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: -Theme.dp(12)
            width: Theme.dp(128)
            height: Theme.dp(34)
            radius: height / 2
            visible: tile.running
            color: Theme.okGreen
            border.width: Theme.dp(2)
            border.color: "white"

            Text {
                anchors.centerIn: parent
                text: "Playing"
                color: "white"
                font.family: Theme.sans
                font.weight: Font.Bold
                font.pixelSize: Theme.dp(20)
            }
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(22)
            width: parent.width * 0.72
            height: Theme.dp(14)
            radius: height / 2
            visible: tile.installing && tile.lift < 0.5
            color: Qt.rgba(0, 0, 0, 0.45)

            Rectangle {
                width: Math.max(height, parent.width * Math.max(0, tile.installing ? tile.game.progress : 0))
                height: parent.height
                radius: height / 2
                color: Theme.focus
            }
        }

        // Qt outlines a text by one pixel: the console's thick one is the word drawn round in a ring.
        Loader {
            objectName: "iconWord"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.bottom
            anchors.verticalCenterOffset: -Theme.dp(33)
            active: !tile.empty && tile.lift > 0

            sourceComponent: Item {
                width: word.implicitWidth
                height: word.implicitHeight
                opacity: tile.lift
                layer.enabled: opacity < 1 && !Theme.software

                Repeater {
                    model: 16

                    Text {
                        required property int index
                        readonly property real turn: index * Math.PI / 8
                        x: Math.cos(turn) * Theme.dp(4)
                        y: Math.sin(turn) * Theme.dp(4)
                        text: word.text
                        font: word.font
                        color: "#0c3d49"
                    }
                }

                Text {
                    id: word
                    text: tile.isFolder || tile.kind === "app" ? "Open" : tile.installing ? "Manage" : tile.running ? "Resume" : "Start"
                    color: "white"
                    font.family: Theme.sans
                    font.weight: Font.Medium
                    font.pixelSize: Theme.dp(42)
                }
            }
        }
    }
}
