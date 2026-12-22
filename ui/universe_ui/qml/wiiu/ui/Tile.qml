import QtQuick
import "../core"
import "../../ui" as Base

// A glass icon; `lift` runs 0 to 1 as it swells under the cursor.
Item {
    id: tile

    property var game: null
    // False when the cursor leaves with the page: the icon then settles at once.
    property bool linger: true
    property bool focused: false
    property real lift: 0
    readonly property bool empty: game === null || game === undefined
    readonly property real body: Theme.dp(220) + Theme.dp(56) * lift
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

        Rectangle {
            y: Theme.dp(5)
            width: parent.width
            height: parent.height
            radius: Theme.dp(34)
            color: Qt.rgba(0.2, 0.3, 0.3, tile.empty ? 0 : 0.1)
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.dp(32)
            color: tile.empty ? Theme.slot : Theme.glass
            border.width: Theme.dp(2)
            border.color: Theme.glassEdge

            Rectangle {
                anchors.fill: parent
                anchors.margins: Theme.dp(3)
                radius: Theme.dp(29)
                color: "transparent"
                border.width: Theme.dp(3)
                border.color: "white"
                opacity: tile.empty ? 0.6 : 1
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
            width: Theme.dp(190) + Theme.dp(35) * tile.lift
            height: width
            x: (parent.width - width) / 2
            y: Theme.dp(15) + Theme.dp(11) * tile.lift
            radius: Theme.dp(18)
            visible: !tile.empty

            Rectangle {
                anchors.fill: parent
                color: Theme.artShade
            }

            Image {
                id: square
                anchors.fill: parent
                source: tile.squareSource
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                mipmap: true
                sourceSize: Qt.size(384, 384)
                visible: tile.hasSquare
            }

            // A game with only a box keeps it whole, over itself blown up.
            Item {
                anchors.fill: parent
                visible: tile.hasBox

                Image {
                    anchors.fill: parent
                    source: box.source
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 24
                    smooth: true
                }

                Image {
                    id: box
                    anchors.fill: parent
                    source: String(tile.squareSource) === "" || square.status === Image.Error ? tile.boxSource : ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    mipmap: true
                    sourceSize.height: 384
                }
            }

            Text {
                anchors.fill: parent
                anchors.margins: Theme.dp(10)
                visible: !tile.hasSquare && !tile.hasBox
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

        Text {
            id: start
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.bottom
            anchors.verticalCenterOffset: -Theme.dp(31)
            text: "Start"
            color: "white"
            style: Text.Outline
            styleColor: Theme.focusInk
            font.family: Theme.sans
            font.weight: Font.Bold
            font.pixelSize: Theme.dp(39)
            opacity: tile.empty ? 0 : tile.lift
            visible: opacity > 0
        }
    }
}
