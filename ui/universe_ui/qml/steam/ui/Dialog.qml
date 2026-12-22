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

    scrimColor: "#d9000000"
    scrimMs: 0
    cardColor: "#0c121a"
    cardEdge: "#24ffffff"
    cardRadius: Theme.dp(3)

    card.width: Theme.dp(936)
    card.height: Math.min(dialog.height - Theme.dp(120), body.height + Theme.dp(128) + buttonRow.height)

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
        anchors.margins: Theme.dp(54)
        anchors.bottomMargin: Theme.dp(20)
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
            spacing: Theme.dp(16)

            Label {
                width: parent.width
                text: dialog.message
                wrapMode: Text.WordWrap
                font.pixelSize: Theme.sp(34)
                font.weight: Font.Bold
            }

            Label {
                width: parent.width
                visible: dialog.detail !== ""
                text: dialog.detail
                color: Theme.textSecondary
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                lineHeight: 1.3
            }
        }
    }

    Kit.Swipe {
        flickable: bodyView
        ease: scrollEase
    }

    Scrollbar {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(16)
        anchors.top: bodyView.top
        anchors.bottom: bodyView.bottom
        flickable: bodyView
    }

    Row {
        id: buttonRow

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Theme.dp(54)
        height: Math.max(Theme.dp(56), Theme.sp(Theme.fontBody) * 2)
        spacing: Theme.dp(40)

        Repeater {
            model: dialog.buttons

            Rectangle {
                id: button

                readonly property bool focused: index === dialog.index
                readonly property bool danger: index === dialog.dangerIndex

                width: (buttonRow.width - buttonRow.spacing * (dialog.buttons.length - 1)) / dialog.buttons.length
                height: buttonRow.height
                objectName: "dialogButton"
                radius: Theme.dp(2)
                color: focused ? Theme.text : "#32363e"

                Behavior on color {
                    ColorAnimation {
                        duration: Theme.durQuick
                    }
                }

                Label {
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - Theme.dp(20))
                    text: modelData
                    elide: Text.ElideRight
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: Theme.dp(14)
                    color: button.focused ? Theme.lightInk : button.danger ? "#ff8a73" : Theme.text
                }

                Kit.Touch {
                    direct: true
                    onPicked: dialog.index = index
                }
            }
        }
    }
}
