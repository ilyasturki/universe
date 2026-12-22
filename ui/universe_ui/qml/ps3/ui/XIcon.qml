import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import "../core"
import "Icons.js" as Icons

// An icon of the cross: the console's glossy white glyph, or a picture (a game's art) in a plate of the shape given.
Item {
    id: icon

    property string kind: ""
    property url picture
    property string pictureName: ""
    // The picture is a mark shown whole, not a game's art on a plate.
    property bool logo: false
    property color tint: "#ffffff"
    // A plain fill in place of the gloss.
    property color flat: "transparent"
    property real glow: 0
    readonly property bool framed: picture.toString() !== "" && art.status !== Image.Error
    readonly property var path: Icons.of(kind)
    readonly property real side: Math.min(width, height)

    // Shapes, not a canvas: a software repaint on each new glyph stalls the cross's slides.
    component Glyph: Shape {
        id: glyph

        property alias color: fill.fillColor
        property alias gradient: fill.fillGradient

        width: 100
        height: 100
        x: (icon.width - width) / 2
        y: (icon.height - height) / 2
        scale: icon.path ? icon.side * (icon.path.size || 1) / 100 : 0
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            id: fill

            strokeColor: "transparent"
            strokeWidth: -1
            fillRule: icon.path && icon.path.odd ? ShapePath.OddEvenFill : ShapePath.WindingFill

            PathSvg {
                path: icon.path ? icon.path.d : ""
            }
        }
    }

    LinearGradient {
        id: gloss

        x1: 0
        y1: 0
        x2: 0
        y2: 100

        GradientStop {
            position: 0
            color: Qt.tint("#ffffff", Theme.alpha(icon.tint, 0.1))
        }
        GradientStop {
            position: 0.45
            color: Qt.tint("#e8e8f2", Theme.alpha(icon.tint, 0.35))
        }
        GradientStop {
            position: 1
            color: Qt.tint("#c4c4d6", Theme.alpha(icon.tint, 0.55))
        }
    }

    Loader {
        anchors.fill: parent
        active: icon.glow > 0 && !icon.framed && !Theme.software
        opacity: icon.glow
        sourceComponent: Item {
            Item {
                id: lit

                anchors.fill: parent
                visible: false
                layer.enabled: true

                Glyph {
                    color: "white"
                }
            }

            MultiEffect {
                anchors.fill: lit
                source: lit
                blurEnabled: true
                blur: 1
                blurMax: 32
                brightness: 0.2
                opacity: 0.8
            }
        }
    }

    Loader {
        anchors.fill: parent
        active: !icon.framed
        sourceComponent: Item {
            Glyph {
                y: (icon.height - height) / 2 + 3 * icon.side / 128
                color: "#40000000"
            }
            Glyph {
                color: icon.flat
                gradient: icon.flat.a > 0 ? null : gloss
            }
        }
    }

    Item {
        anchors.fill: parent
        visible: icon.framed

        Rectangle {
            anchors.fill: parent
            anchors.margins: -Theme.dp(6)
            visible: icon.glow > 0 && !icon.logo
            opacity: icon.glow * 0.5
            color: "#66ffffff"
            radius: Theme.dp(6)
        }

        Rectangle {
            x: art.width - width + Theme.dp(3)
            y: Theme.dp(5)
            width: art.width
            height: art.height
            color: Theme.shade
            visible: !icon.logo
        }

        Image {
            id: art

            objectName: icon.pictureName

            anchors.fill: parent
            anchors.rightMargin: icon.logo ? 0 : Theme.dp(3)
            anchors.bottomMargin: icon.logo ? 0 : Theme.dp(5)
            source: icon.picture
            asynchronous: true
            fillMode: icon.logo ? Image.PreserveAspectFit : Image.PreserveAspectCrop
            sourceSize.width: Math.ceil(Theme.dp(Theme.gameW))
            clip: true
        }
    }
}
