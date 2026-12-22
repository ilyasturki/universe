import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

// The options panel △ slides in from the right: menus, drop-downs and the power choices.
// Items: { label, detail, glyph, icon, check, toggle, danger, gap }.
Modal {
    id: menu

    property string title: ""
    property var items: []
    property int index: 0
    // △ picks for all the games a game's setting reaches.
    property string alt: ""
    // What each choice would look like, called as the cursor reaches it.
    property var preview: null
    onIndexChanged: if (open && preview)
        preview(index)

    readonly property var hints: alt === "" ? [] : [
        {
            glyph: "Y",
            label: alt
        },
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "This Game"
        }
    ]
    readonly property real rowHeight: Theme.dp(62)

    carded: false
    openMs: Theme.durPanel
    closeMs: Theme.durPanelOut
    scrimOpacity: preview ? 0.02 : 0.2

    function show(spec, done) {
        if (!spec.items || spec.items.length === 0) {
            Sound.play("edge");
            return;
        }
        listEase.enabled = false;
        preview = null;
        title = spec.title || "";
        // The index before the rows: they are built lit where the cursor is.
        index = Math.max(0, Math.min(spec.items.length - 1, spec.index !== undefined ? spec.index : 0));
        items = spec.items;
        alt = spec.alt || "";
        present(done);
        preview = spec.preview || null;
        list.positionViewAtIndex(index, ListView.Contain);
        listEase.enabled = true;
    }

    Keys.onPressed: function (event) {
        event.accepted = true;
        if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            index = Sound.stepped(index, event.key === Qt.Key_Up ? -1 : 1, items.length);
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            Sound.play(items[index] && items[index].toggle !== undefined ? "select" : "ok");
            finish(index);
        } else if (api.keys.isFilters(event) && alt !== "") {
            Sound.play("ok");
            finish(index, true);
        } else if (api.keys.isCancel(event) || api.keys.isFilters(event) || api.keys.isMenu(event) || event.key === Qt.Key_Left) {
            Sound.play("back");
            api.keys.dropHold();
            finish(-1);
        } else if (event.key === Qt.Key_Right) {
            Sound.play("edge");
        }
    }

    Item {
        id: panel

        width: Theme.dp(1920 - Theme.optionsX)
        height: parent.height
        x: parent.width - width + (menu.open ? 0 : Theme.dp(34))

        Behavior on x {
            NumberAnimation {
                duration: Theme.durPanel
                easing.type: Easing.OutCubic
            }
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop {
                    position: 0
                    color: Theme.alpha(Theme.panel, 0.88)
                }
                GradientStop {
                    position: 1
                    color: Theme.alpha(Theme.panel, 0.97)
                }
            }
        }
        Rectangle {
            width: Theme.dp(2)
            height: parent.height
            color: Theme.hairline
        }

        Kit.Block {}

        Label {
            x: Theme.dp(44)
            y: Theme.dp(150)
            width: parent.width - x - Theme.dp(30)
            visible: menu.title !== ""
            text: menu.title
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        ListView {
            id: list

            y: Theme.dp(210)
            width: parent.width
            height: parent.height - y - Theme.dp(120)
            model: menu.items
            currentIndex: menu.index
            interactive: false
            clip: true
            highlightFollowsCurrentItem: false

            onCurrentIndexChanged: {
                if (!listEase.enabled)
                    return;
                var row = itemAtIndex(currentIndex);
                if (row)
                    Theme.reveal(list, row.y, row.y + row.height, height);
                else
                    positionViewAtIndex(currentIndex, ListView.Contain);
            }

            Behavior on contentY {
                id: listEase
                NumberAnimation {
                    duration: Theme.durSlide
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.slide
                }
            }

            delegate: Item {
                id: row

                required property var modelData
                required property int index
                readonly property bool focused: menu.open && index === menu.index
                readonly property string detail: modelData.detail || ""

                width: list.width
                height: body.height + (modelData.gap ? Theme.dp(26) : 0)

                Accessible.role: modelData.check !== undefined || modelData.toggle !== undefined ? Accessible.CheckBox : Accessible.Button
                Accessible.name: modelData.label || ""
                Accessible.description: detail
                Accessible.checked: modelData.check === true || modelData.toggle === true
                Accessible.focusable: true
                Accessible.focused: focused
                Accessible.onPressAction: menu.finish(index)

                Rectangle {
                    visible: row.modelData.gap === true
                    x: Theme.dp(44)
                    y: Theme.dp(12)
                    width: parent.width - Theme.dp(88)
                    height: 1
                    color: Theme.hairline
                }

                Item {
                    id: body

                    y: row.modelData.gap ? Theme.dp(26) : 0
                    width: parent.width
                    height: Math.max(menu.rowHeight, words.height + Theme.dp(20))

                    Rectangle {
                        objectName: "menuRow"
                        anchors.fill: parent
                        anchors.leftMargin: Theme.dp(20)
                        visible: row.focused
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop {
                                position: 0
                                color: Qt.rgba(1, 1, 1, 0.22)
                            }
                            GradientStop {
                                position: 1
                                color: Qt.rgba(1, 1, 1, 0.02)
                            }
                        }
                    }

                    XIcon {
                        id: mark
                        x: Theme.dp(36)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(30)
                        height: width
                        visible: row.modelData.check === true || row.modelData.toggle === true
                        kind: "check"
                    }

                    Column {
                        id: words

                        x: Theme.dp(80)
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x - Theme.dp(30)
                        spacing: Theme.dp(4)

                        Label {
                            width: parent.width
                            text: row.modelData.label || ""
                            color: row.modelData.danger ? Theme.danger : row.focused ? Theme.text : Theme.textSecondary
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                        }

                        Label {
                            width: parent.width
                            visible: row.detail !== ""
                            text: row.detail
                            color: Theme.textMuted
                            wrapMode: Text.WordWrap
                            maximumLineCount: 3
                            font.pixelSize: Theme.sp(Theme.fontTiny)
                        }
                    }

                    Kit.Touch {
                        direct: true
                        onPicked: menu.index = row.index
                    }
                }
            }
        }

        Kit.Swipe {
            flickable: list
        }
    }
}
