import QtQuick
import "../core"

// The focused game's art behind the screen, cross-fading as the cursor moves and sinking into the ground below.
Item {
    id: back

    property var game: null
    // How strongly the art shows; its fade into the ground is unchanged.
    property real strength: 1
    property color ground: Theme.ground
    clip: true
    readonly property string art: {
        if (!game)
            return "";
        var a = game.assets;
        return [a.background, a.banner, a.boxFront].map(String).filter(Boolean)[0] || "";
    }
    property bool first: true
    // 1 after a move to the right, -1 to the left: the picture leaving drifts against it.
    property int direction: 1

    onArtChanged: {
        first = !first;
        (first ? one : two).source = art;
    }
    Component.onCompleted: one.source = art

    component Layer: Item {
        id: layer

        property bool front: false
        property alias source: picture.source
        readonly property bool up: front && picture.status === Image.Ready

        anchors.fill: parent
        opacity: up ? 0.34 * back.strength : 0
        onFrontChanged: {
            (front ? leave : enter).stop();
            (front ? enter : leave).restart();
        }

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durBackdrop
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curve
            }
        }

        Image {
            id: picture
            width: parent.width
            height: parent.height
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 640
            transformOrigin: Item.Center
        }

        ParallelAnimation {
            id: enter

            NumberAnimation {
                target: picture
                property: "scale"
                from: 1.03
                to: 1
                duration: Theme.durBackdrop
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curve
            }
            PropertyAction {
                target: picture
                property: "x"
                value: 0
            }
        }

        ParallelAnimation {
            id: leave

            NumberAnimation {
                target: picture
                property: "scale"
                to: 1.08
                duration: Theme.durBackdrop
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curve
            }
            NumberAnimation {
                target: picture
                property: "x"
                to: -back.direction * Theme.dp(48)
                duration: Theme.durBackdrop
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curve
            }
        }
    }

    Layer {
        id: one
        front: back.first
    }
    Layer {
        id: two
        front: !back.first
    }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop {
                position: 0.45
                color: "transparent"
            }
            GradientStop {
                position: 1.0
                color: back.ground
            }
        }
    }
}
