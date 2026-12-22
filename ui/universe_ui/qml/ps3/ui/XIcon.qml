import QtQuick
import "../core"
import "Icons.js" as Icons

// An icon of the cross: the console's glossy white glyph, or a picture (a game's art) in a plate of the shape given.
Item {
    id: icon

    property string kind: ""
    property url picture
    // The picture is a mark shown whole, not a game's art on a plate.
    property bool logo: false
    property color tint: "#ffffff"
    // A plain fill in place of the gloss.
    property color flat: "transparent"
    property real glow: 0
    readonly property bool framed: picture.toString() !== "" && art.status !== Image.Error

    component Glyph: Canvas {
        property bool halo: false

        anchors.fill: parent
        anchors.margins: halo ? -Math.round(parent.width * 0.3) : 0
        onPaint: {
            var ctx = getContext("2d");
            ctx.reset();
            var p = Icons.of(icon.kind);
            if (!p)
                return;
            var pad = halo ? Math.round(icon.width * 0.3) : 0;
            var side = Math.min(width, height) - 2 * pad;
            if (side <= 0)
                return;
            ctx.translate((width - side) / 2, (height - side) / 2);
            ctx.scale(side / 100, side / 100);
            var size = p.size || 1;
            ctx.translate(50 * (1 - size), 50 * (1 - size));
            ctx.scale(size, size);
            ctx.path = p.d;
            ctx.fillRule = p.odd ? Qt.OddEvenFill : Qt.WindingFill;
            if (halo) {
                ctx.shadowColor = "rgba(255, 255, 255, 1)";
                ctx.shadowBlur = side * 0.22;
                ctx.fillStyle = "rgba(255, 255, 255, 0.55)";
                ctx.fill();
                return;
            }
            ctx.shadowColor = "rgba(0, 0, 0, 0.35)";
            ctx.shadowOffsetY = 3 * icon.width / 128;
            ctx.shadowBlur = 6 * icon.width / 128;
            var gloss = ctx.createLinearGradient(0, 0, 0, 100);
            gloss.addColorStop(0, Qt.tint("#ffffff", Theme.alpha(icon.tint, 0.1)));
            gloss.addColorStop(0.45, Qt.tint("#e8e8f2", Theme.alpha(icon.tint, 0.35)));
            gloss.addColorStop(1, Qt.tint("#c4c4d6", Theme.alpha(icon.tint, 0.55)));
            ctx.fillStyle = icon.flat.a > 0 ? icon.flat : gloss;
            ctx.fill();
        }
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        Connections {
            target: icon
            function onKindChanged() {
                requestPaint();
            }
            function onFlatChanged() {
                requestPaint();
            }
            function onTintChanged() {
                requestPaint();
            }
        }
    }

    Loader {
        anchors.fill: parent
        active: icon.glow > 0 && !icon.framed
        opacity: icon.glow
        sourceComponent: Item {
            Glyph {
                halo: true
            }
        }
    }

    Loader {
        anchors.fill: parent
        active: !icon.framed
        sourceComponent: Item {
            Glyph {}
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
            color: "transparent"
            border.width: Theme.dp(6)
            border.color: "#66ffffff"
            radius: Theme.dp(6)
        }

        Rectangle {
            x: Theme.dp(3)
            y: Theme.dp(5)
            width: parent.width
            height: parent.height
            color: Theme.shade
            visible: !icon.logo
        }

        Image {
            id: art

            anchors.fill: parent
            source: icon.picture
            asynchronous: true
            fillMode: icon.logo ? Image.PreserveAspectFit : Image.PreserveAspectCrop
            sourceSize.width: Math.ceil(Theme.dp(Theme.gameW))
            clip: true
        }
    }
}
