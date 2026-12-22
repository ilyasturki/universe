import QtQuick
import "../core"
import "../sound"

// A store screenshot at full screen: Left and Right step through them, ○ or × closes.
FocusScope {
    id: viewer

    property var images: []
    property int index: 0
    property bool open: false

    signal closed

    anchors.fill: parent
    visible: backdrop.opacity > 0.01
    focus: open

    function show(i) {
        index = Math.max(0, Math.min(images.length - 1, i));
        open = true;
        forceActiveFocus();
    }

    function close() {
        Sound.play("back");
        open = false;
        viewer.closed();
    }

    function step(d) {
        index = Sound.stepped(index, d, images.length);
    }

    Keys.onPressed: function (event) {
        if (!open)
            return;
        event.accepted = true;
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            step(event.key === Qt.Key_Left ? -1 : 1);
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isCancel(event) || api.keys.isAccept(event))
            close();
    }

    Rectangle {
        id: backdrop
        anchors.fill: parent
        color: "#000000"
        opacity: viewer.open ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durFade
            }
        }
    }

    Image {
        anchors.fill: parent
        source: viewer.open && viewer.images.length > 0 ? viewer.images[viewer.index] : ""
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        sourceSize.width: 1920
        opacity: backdrop.opacity
    }

    Label {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(44)
        visible: viewer.open && viewer.images.length > 1
        text: (viewer.index + 1) + " / " + viewer.images.length
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    TapHandler {
        enabled: viewer.open
        onTapped: function (point) {
            if (point.position.x < viewer.width / 3)
                viewer.step(-1);
            else if (point.position.x > viewer.width * 2 / 3)
                viewer.step(1);
            else
                viewer.close();
        }
    }
}
