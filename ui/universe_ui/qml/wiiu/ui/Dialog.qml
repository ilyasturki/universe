import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Modal {
    id: dialog

    property string message: ""
    property string detail: ""
    property var buttons: []
    property int index: 0
    property int dangerIndex: -1

    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "OK"
        }
    ]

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

    pillow: true
    card.width: Theme.dp(1440)
    card.height: Math.min(dialog.height - Theme.dp(120), Math.max(Theme.dp(720), body.height + Theme.dp(200) + buttonRow.height))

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

    Flickable {
        id: bodyView
        objectName: "scroll"

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: buttonRow.top
        anchors.leftMargin: Theme.dp(140)
        anchors.rightMargin: Theme.dp(140)
        anchors.topMargin: Theme.dp(60)
        anchors.bottomMargin: Theme.dp(30)
        contentWidth: width
        contentHeight: body.height
        interactive: false
        clip: true

        Behavior on contentY {
            id: scrollEase
            Ease {}
        }

        Column {
            id: body

            width: bodyView.width
            y: Math.max(0, (bodyView.height - height) / 2)
            spacing: Theme.dp(10)

            Label {
                width: parent.width
                text: dialog.message
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: Theme.sp(52)
                wrapMode: Text.Wrap
                lineHeight: 1.25
            }

            Label {
                width: parent.width
                visible: dialog.detail !== ""
                text: dialog.detail
                horizontalAlignment: Text.AlignHCenter
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontSmall)
                wrapMode: Text.Wrap
                lineHeight: 1.25
            }
        }
    }

    Kit.Swipe {
        flickable: bodyView
        ease: scrollEase
    }

    Scrollbar {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(60)
        anchors.top: bodyView.top
        anchors.bottom: bodyView.bottom
        flickable: bodyView
    }

    Row {
        id: buttonRow

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(64)
        height: Theme.dp(148)
        spacing: Theme.dp(64)

        Repeater {
            model: dialog.buttons

            Item {
                id: button
                objectName: "dialogButton"

                readonly property bool focused: index === dialog.index
                readonly property bool danger: index === dialog.dangerIndex

                width: Math.min(Theme.dp(580), (dialog.card.width - Theme.dp(180) - (dialog.buttons.length - 1) * buttonRow.spacing) / dialog.buttons.length)
                height: buttonRow.height

                Raised {
                    anchors.fill: parent
                    face: button.danger ? Theme.danger : "white"
                    foot: button.danger ? "#b92f21" : "#e2e6e5"
                }

                Label {
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - Theme.dp(50))
                    elide: Text.ElideRight
                    text: modelData
                    color: button.danger ? "white" : Theme.text
                }

                Cursor {
                    anchors.centerIn: parent
                    visible: button.focused
                    width: parent.width + Theme.dp(22)
                    height: parent.height + Theme.dp(22)
                }

                Kit.Touch {
                    direct: true
                    onPicked: dialog.index = index
                }
            }
        }
    }
}
