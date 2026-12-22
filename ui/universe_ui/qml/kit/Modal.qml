import QtQuick

// What opens over the page: a scrim, its children on a card (or over the whole screen, `carded` false), one answer to `callback`.
// The look gives the colours and the motion, and plays its sound on `presented`.
FocusScope {
    id: modal

    property bool open: false
    property var callback: null
    property bool carded: true
    property color scrimColor: "black"
    property real scrimOpacity: 1.0
    property color cardColor: "transparent"
    property color cardEdge: "transparent"
    property real cardRadius: 0
    property real closedScale: 1.0
    property int openMs: 0
    property int closeMs: openMs
    property int scrimMs: openMs
    property int easing: Easing.OutCubic
    readonly property alias card: card
    default property alias content: card.data

    signal presented

    anchors.fill: parent
    visible: scrim.opacity > 0.01
    focus: open

    function present(done) {
        callback = done || null;
        presented();
        open = true;
        forceActiveFocus();
    }

    function finish(value, all) {
        var cb = callback;
        callback = null;
        open = false;
        if (cb)
            cb(value, all === true);
    }

    component Fade: NumberAnimation {
        duration: modal.open ? modal.openMs : modal.closeMs
        easing.type: modal.easing
    }

    Rectangle {
        id: scrim
        objectName: "modalScrim"

        anchors.fill: parent
        color: modal.scrimColor
        opacity: modal.open ? modal.scrimOpacity : 0.0

        Behavior on opacity {
            Fade {
                duration: modal.open ? modal.scrimMs : modal.closeMs
            }
        }

        Block {
            onTapped: if (modal.open)
                api.keys.press("Cancel")
        }
    }

    Rectangle {
        id: card
        objectName: "modalCard"

        anchors.centerIn: modal.carded ? parent : undefined
        anchors.fill: modal.carded ? undefined : parent
        radius: modal.cardRadius
        color: modal.carded ? modal.cardColor : "transparent"
        border.width: modal.carded && modal.cardEdge.a > 0 ? 1 : 0
        border.color: modal.cardEdge
        // Fading out, it takes no finger: an A it sent would land on the page.
        enabled: modal.open
        opacity: modal.open ? 1.0 : 0.0
        scale: modal.open || !modal.carded ? 1.0 : modal.closedScale

        Behavior on opacity {
            Fade {}
        }
        Behavior on scale {
            Fade {}
        }

        Block {}
    }
}
