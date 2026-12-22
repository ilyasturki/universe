import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit
import "Shade.js" as Shade

Kit.Modal {
    id: modal

    // The console's dialog: sides and edges that bulge, over a room gone dark.
    property bool pillow: false

    scrimColor: pillow ? Qt.rgba(0, 0, 0, 0.66) : Theme.scrim
    cardColor: pillow ? "transparent" : Theme.dialog
    cardRadius: Theme.dp(72)
    cardEdge: pillow ? "transparent" : "white"
    openMs: 150
    closeMs: 170
    easing: Easing.InOutQuad
    onPresented: Sound.play("open")

    Canvas {
        id: shape

        readonly property real room: Theme.dp(48)

        z: -1
        x: -room
        y: -room
        width: parent.width + 2 * room
        height: parent.height + 2 * room
        visible: modal.pillow
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        // A Canvas paints even off screen, and these shadows are slow to draw.
        onVisibleChanged: requestPaint()
        onPaint: {
            if (!visible)
                return;
            var c = getContext("2d");
            var w = shape.width - 2 * room, h = shape.height - 2 * room;
            var r = Theme.dp(80), side = Theme.dp(30), lid = Theme.dp(10);
            c.reset();
            c.translate(room, room);
            function outline() {
                c.beginPath();
                c.moveTo(r, lid);
                c.quadraticCurveTo(w / 2, -lid, w - r, lid);
                c.quadraticCurveTo(w - side / 2, lid, w - side / 2, r);
                c.quadraticCurveTo(w + side / 2, h / 2, w - side / 2, h - r);
                c.quadraticCurveTo(w - side / 2, h - lid, w - r, h - lid);
                c.quadraticCurveTo(w / 2, h + lid, r, h - lid);
                c.quadraticCurveTo(side / 2, h - lid, side / 2, h - r);
                c.quadraticCurveTo(-side / 2, h / 2, side / 2, r);
                c.quadraticCurveTo(side / 2, lid, r, lid);
                c.closePath();
            }
            Shade.cast(c, outline, "rgba(0, 0, 0, 0.03)", Theme.dp(34), 0, Theme.dp(10));
            outline();
            var face = c.createLinearGradient(0, 0, 0, h);
            face.addColorStop(0, "#f6f7f6");
            face.addColorStop(1, "#e2e5e4");
            c.fillStyle = face;
            c.fill();
        }
    }
}
