import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

// The console's question: the screen dimmed between two hairlines, the words in the middle, the answers under them.
Modal {
    id: dialog

    property string message: ""
    property string detail: ""
    property var buttons: []
    property int index: 0
    property int dangerIndex: -1

    readonly property var hints: []

    function show(spec, done) {
        message = spec.message || "";
        detail = spec.detail || "";
        buttons = spec.buttons || ["OK"];
        index = spec.index !== undefined ? spec.index : buttons.length - 1;
        dangerIndex = spec.danger !== undefined ? spec.danger : -1;
        bodyView.contentY = 0;
        present(done);
    }

    function scroll(d) {
        var next = Math.max(0, Math.min(bodyView.contentHeight - bodyView.height, bodyView.contentY + d * Theme.dp(120)));
        if (next === bodyView.contentY) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        bodyView.contentY = next;
    }

    carded: false
    scrimOpacity: 0.9

    Keys.onPressed: function (event) {
        event.accepted = true;
        var arrow = event.key === Qt.Key_Left || event.key === Qt.Key_Right || event.key === Qt.Key_Up || event.key === Qt.Key_Down;
        if (event.isAutoRepeat && !arrow)
            return;
        if (api.keys.isAccept(event)) {
            Sound.play("ok");
            finish(index);
        } else if (api.keys.isCancel(event)) {
            Sound.play("back");
            api.keys.dropHold();
            finish(0);
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            index = Sound.stepped(index, event.key === Qt.Key_Left ? -1 : 1, buttons.length);
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            scroll(event.key === Qt.Key_Up ? -1 : 1);
        }
    }

    Rectangle {
        x: 0
        y: Theme.dp(200)
        width: parent.width
        height: Theme.dp(2)
        color: Theme.hairline
    }
    Rectangle {
        x: 0
        y: parent.height - Theme.dp(200)
        width: parent.width
        height: Theme.dp(2)
        color: Theme.hairline
    }

    Flickable {
        id: bodyView
        objectName: "scroll"

        readonly property real room: dialog.height - Theme.dp(520)

        width: Math.min(Theme.dp(1100), parent.width - Theme.dp(240))
        height: Math.min(room, body.height)
        anchors.horizontalCenter: parent.horizontalCenter
        y: Theme.dp(240) + (room - height) / 2
        contentWidth: width
        contentHeight: body.height
        interactive: false
        clip: true

        Behavior on contentY {
            id: scrollEase
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }

        Column {
            id: body

            width: bodyView.width
            spacing: Theme.dp(28)

            Label {
                width: parent.width
                text: dialog.message
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                lineHeight: 1.2
                font.pixelSize: Theme.sp(Theme.fontTitle)
            }

            Label {
                width: parent.width
                visible: dialog.detail !== ""
                text: dialog.detail
                color: Theme.textSecondary
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: Theme.sp(Theme.fontBody)
                wrapMode: Text.WordWrap
                lineHeight: 1.25
            }
        }
    }

    Kit.Swipe {
        flickable: bodyView
        ease: scrollEase
    }

    Choices {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(216)
        buttons: dialog.buttons
        index: dialog.index
        shown: dialog.open
        dangerIndex: dialog.dangerIndex
        onPointed: index => dialog.index = index
    }
}
