import QtQuick
import Qt5Compat.GraphicalEffects
import "../core"

Item {
    id: root

    property var game: null
    property bool selected: false
    property url artSource: game ? game.assets.boxFront : ""
    // The running game's last frame, drawn over the art while set.
    property url frameSource: ""
    property real cornerRadius: Theme.dp(Theme.radiusCover)
    property real selectedScale: 1.05
    property real idleScale: 1.0
    property bool showHeart: true
    property bool playing: false
    property bool arriving: false
    property bool markHeld: false
    property real progress: -1
    property int focusOrigin: Item.Center
    property real ringOpacity: 1.0
    property real ringGap: Theme.dp(Theme.ringGap)
    // Under the mouse: hovering lifts the idle dimming, a click on a card that is not `current` is `picked`, on one that is, A; a right click picks it and opens its page.
    property bool pointable: false
    property bool current: false
    // Set, the art waits for its turn there before its first load; the frame and art replaced later never wait.
    property CoverQueue loadQueue: null
    property bool granted: loadQueue === null

    signal picked

    Accessible.role: Accessible.Button
    Accessible.name: root.game ? root.game.title : ""
    Accessible.description: root.playing ? "Playing" : root.arriving ? "Installing" : ""
    Accessible.focusable: true
    Accessible.focused: root.current
    Accessible.onPressAction: root.picked()

    function queueArt() {
        if (!loadQueue || granted)
            return;
        if (showsFrame)
            granted = true;
        if (showsFrame || String(artSource) === "")
            loadQueue.release(root);
        else
            loadQueue.request(root);
    }

    onArtSourceChanged: queueArt()
    onShowsFrameChanged: queueArt()
    onShownSourceChanged: if (loadQueue && String(shownSource) === "")
        loadQueue.release(root)
    Component.onCompleted: queueArt()
    Component.onDestruction: if (loadQueue)
        loadQueue.release(root)

    readonly property bool hovered: pointer.item !== null && pointer.item.hovering

    readonly property bool marked: playing || arriving
    // Kept until the mark has faded: the session's end clears `playing` and `quitting` in no set order.
    property bool quitSeen: false
    readonly property bool quitting: playing && api.home.quitting
    onQuittingChanged: if (quitting)
        quitSeen = true
    onMarkedChanged: if (marked && !quitting)
        quitSeen = false
    // Held as the mark fades.
    property string markText

    Binding on markText {
        when: root.marked
        value: root.arriving ? (root.progress >= 0 ? "INSTALLING · " + Math.round(root.progress * 100) + "%" : "INSTALLING") : root.quitSeen ? "QUITTING" : api.home.paused ? "PAUSED" : "PLAYING"
        restoreMode: Binding.RestoreNone
    }

    readonly property bool showsFrame: String(frameSource) !== ""
    readonly property url shownSource: showsFrame ? frameSource : granted ? artSource : ""
    readonly property bool artMissing: String(showsFrame ? frameSource : artSource) === "" || cover.status === Image.Error

    Behavior on ringOpacity {
        enabled: root.selected
        Ease {
            duration: Theme.durQuick
        }
    }

    Item {
        id: body

        anchors.fill: parent
        transformOrigin: root.focusOrigin

        // Inside the scaled body, so the mouse hits the art as drawn.
        Loader {
            id: pointer
            anchors.fill: parent
            active: root.pointable
            sourceComponent: Pointer {
                id: pointed

                current: root.current
                wash: 0
                onPicked: root.picked()

                // An exclusive grab: the root's right click, B, never sees this one's release and closes the menu it opened.
                TapHandler {
                    enabled: root.game !== null
                    acceptedButtons: Qt.RightButton
                    // A touch point has no buttons: unfiltered, this one would take a finger from the Pointer's own handler.
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    gesturePolicy: TapHandler.ReleaseWithinBounds
                    onTapped: Theme.menuRequested(function () {
                        Theme.pointed(pointed.parent);
                        if (!root.current)
                            root.picked();
                    })
                }
            }
        }
        opacity: root.selected || root.hovered ? 1.0 : Theme.idleOpacity
        scale: root.selected ? root.selectedScale : root.idleScale

        Behavior on opacity {
            Ease {
                easing.type: Easing.OutQuint
            }
        }
        Behavior on scale {
            Ease {
                easing.type: Easing.OutQuint
            }
        }

        // Behind the artwork: RectangularGlow paints its whole bounds, not just the halo.
        Loader {
            anchors.fill: parent
            active: root.selected
            opacity: root.ringOpacity
            sourceComponent: RectangularGlow {
                y: Theme.dp(18)
                glowRadius: Theme.dp(22)
                color: Qt.rgba(0, 0, 0, 0.55)
                cornerRadius: root.cornerRadius + glowRadius
            }
        }

        RoundedMask {
            id: art

            anchors.fill: parent
            radius: root.cornerRadius

            Rectangle {
                anchors.fill: parent
                color: Theme.cardBase
            }

            CrossfadeImage {
                id: cover
                objectName: "cover"

                anchors.fill: parent
                source: root.shownSource
                // A cover at the card's largest drawn size; the frame at the flip's, so the two share a decode.
                sourceSize: root.showsFrame ? Theme.frameSize : Qt.size(Math.ceil(root.width * Math.max(root.selectedScale, root.idleScale)), Math.ceil(root.height * Math.max(root.selectedScale, root.idleScale)))
                fillMode: Image.PreserveAspectCrop
                mipmap: true
                opaque: true
                duration: Theme.durBase
                opacity: root.arriving ? 0.45 : 1.0
                onStatusChanged: if (root.loadQueue && (status === Image.Ready || status === Image.Error))
                    root.loadQueue.release(root)
            }

            Loader {
                anchors.fill: parent
                active: root.artMissing

                sourceComponent: Rectangle {
                    gradient: Gradient {
                        GradientStop {
                            position: 0.0
                            color: Qt.lighter(Theme.cardBase, 1.5)
                        }
                        GradientStop {
                            position: 1.0
                            color: Theme.cardBase
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        width: parent.width - Theme.dp(24) * 2
                        text: root.game ? root.game.title : ""
                        color: Theme.text
                        font.family: Theme.sans
                        font.weight: Font.DemiBold
                        font.pixelSize: Math.max(Theme.sp(13), parent.width * 0.1)
                        horizontalAlignment: Text.AlignHCenter
                        lineHeight: 1.2
                        wrapMode: Text.WordWrap
                        lineHeight: 1.15
                        maximumLineCount: 5
                        elide: Text.ElideRight
                    }
                }
            }
        }

        Loader {
            objectName: "mark"
            active: root.marked || opacity > 0
            opacity: root.marked && !root.markHeld ? 1.0 : 0.0
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.margins: Theme.dp(12)

            Behavior on opacity {
                Ease {
                    duration: Theme.durBase
                }
            }

            sourceComponent: Rectangle {
                width: mark.width + Theme.dp(26)
                height: Theme.dp(30)
                radius: height / 2
                color: Qt.rgba(0.02, 0.02, 0.03, 0.72)

                Row {
                    id: mark
                    anchors.centerIn: parent
                    spacing: Theme.dp(8)

                    PulseDot {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(8)
                        running: root.playing || root.arriving
                    }

                    CapsLabel {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.markText
                        color: Theme.text
                        size: Theme.sp(13)
                    }
                }
            }
        }

        Loader {
            active: root.showHeart && root.game !== null && root.game.favorite
            width: Theme.dp(24)
            height: Theme.dp(24)
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: Theme.dp(12)

            sourceComponent: Canvas {
                onPaint: {
                    var ctx = getContext("2d");
                    ctx.reset();
                    var s = width / 24;
                    ctx.fillStyle = "#ffffff";
                    ctx.strokeStyle = Qt.rgba(0, 0, 0, 0.45);
                    ctx.lineWidth = 1.6 * s;
                    ctx.beginPath();
                    ctx.moveTo(12 * s, 21 * s);
                    ctx.bezierCurveTo(12 * s, 21 * s, 4 * s, 16 * s, 4 * s, 10.8 * s);
                    ctx.bezierCurveTo(4 * s, 7.4 * s, 9 * s, 5.6 * s, 12 * s, 8 * s);
                    ctx.bezierCurveTo(15 * s, 5.6 * s, 20 * s, 7.4 * s, 20 * s, 10.8 * s);
                    ctx.bezierCurveTo(20 * s, 16 * s, 12 * s, 21 * s, 12 * s, 21 * s);
                    ctx.closePath();
                    ctx.fill();
                    ctx.stroke();
                }
            }
        }

        // Outside the masked item, so the halo is not cut off.
        Loader {
            anchors.fill: parent
            active: root.selected
            opacity: root.ringOpacity
            sourceComponent: FocusRing {
                cornerRadius: root.cornerRadius
                gapWidth: root.ringGap
            }
        }
    }
}
