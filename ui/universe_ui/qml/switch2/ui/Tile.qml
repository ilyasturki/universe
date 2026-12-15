import QtQuick
import "../core"
import "../../ui" as Base

Item {
    id: tile

    property var game: null
    property bool focused: false
    property bool installing: false
    // 0-1, or below 0 while the size is unknown
    property real progress: -1
    property real cornerRadius: Math.round(Theme.dp(Theme.radiusTile) * Math.min(width, height) / Theme.dp(Theme.tileSize))
    property bool outlineShown: true
    readonly property real titleScale: Theme.dp(Theme.tileSize) > 0 ? Math.min(width, height) / Theme.dp(Theme.tileSize) : 1

    readonly property bool empty: game === null || game === undefined

    readonly property url squareSource: empty ? "" : game.assets.square
    readonly property url boxSource: empty ? "" : game.assets.boxFront
    readonly property string shown: String(squareSource) !== "" && square.status !== Image.Error ? "square" : String(boxSource) !== "" && box.status !== Image.Error ? "box" : "none"

    Accessible.ignored: empty
    Accessible.role: Accessible.Button
    Accessible.name: empty ? "" : game.title
    Accessible.description: installing ? "Installing" : ""
    Accessible.focusable: true
    Accessible.focused: focused

    z: focused ? 2 : 1

    Base.RoundedMask {
        id: body

        anchors.fill: parent
        radius: tile.cornerRadius

        Rectangle {
            anchors.fill: parent
            radius: Theme.software ? tile.cornerRadius : 0
            color: tile.empty ? Theme.slot : Theme.artShade
        }

        Image {
            id: square
            anchors.fill: parent
            source: tile.squareSource
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            mipmap: true
            sourceSize.width: 512
            sourceSize.height: 512
            visible: tile.shown === "square"
        }

        Image {
            id: box
            anchors.fill: parent
            // Not derived from `shown`: that reads box.status back (binding loop).
            source: String(tile.squareSource) === "" || square.status === Image.Error ? tile.boxSource : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            mipmap: true
            sourceSize.height: 512
            visible: tile.shown === "box"
        }

        Item {
            id: band

            readonly property real stripe: height * 0.5

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Math.round(parent.height * 44 / 384)
            visible: tile.installing
            clip: true

            Rectangle {
                anchors.fill: parent
                color: Theme.stageScrimStrong
            }

            Row {
                id: stripes

                y: -band.height
                height: band.height * 3
                spacing: band.stripe

                Repeater {
                    model: band.visible && band.stripe > 0 ? Math.ceil(band.width / (band.stripe * 2)) + 3 : 0

                    Rectangle {
                        width: band.stripe
                        height: stripes.height
                        rotation: 45
                        color: Theme.stageStripe
                    }
                }

                NumberAnimation on x {
                    from: -band.stripe * 4
                    to: -band.stripe * 2
                    duration: 900
                    loops: Animation.Infinite
                    running: band.visible && !Theme.covered
                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                x: Math.round(parent.width * 28 / 384)
                width: parent.width - 2 * x
                height: Math.max(2, Math.round(parent.width * 6 / 384))
                radius: height / 2
                color: Theme.installTrack

                Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, tile.progress))
                    height: parent.height
                    radius: parent.radius
                    color: Theme.installFill
                    visible: tile.progress >= 0

                    Behavior on width {
                        Ease {}
                    }
                }
            }
        }

        Label {
            objectName: "tileTitle"
            anchors.centerIn: parent
            width: parent.width - Math.round(Theme.dp(40) * tile.titleScale)
            visible: !tile.empty && tile.shown === "none"
            text: tile.empty ? "" : tile.game.title
            color: Theme.artInk
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            maximumLineCount: 4
            lineHeight: 1.15
            elide: Text.ElideRight
            font.weight: Font.Bold
            font.pixelSize: Math.round(Math.max(Theme.sp(9), Theme.sp(34) * tile.titleScale))
        }
    }

    FocusOutline {
        target: body
        cornerRadius: tile.cornerRadius
        shown: tile.focused && tile.outlineShown
    }
}
