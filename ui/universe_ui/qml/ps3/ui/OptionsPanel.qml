import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit
import "../../ui" as Base

// Items: { label, detail, glyph, icon, check, toggle, danger, gap, swatch }.
Modal {
    id: menu

    property string title: ""
    property var items: []
    property int index: 0
    property string alt: ""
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
    readonly property real rowHeight: Theme.dp(48)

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

    Kit.Block {
        onTapped: if (menu.open)
            api.keys.press("Cancel")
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
            color: Theme.alpha(Theme.panel, 0.97)
        }
        Rectangle {
            width: Theme.dp(2)
            height: parent.height
            color: Theme.hairline
        }

        Kit.Block {}

        Label {
            id: heading

            x: Theme.dp(44)
            y: Theme.dp(72)
            width: parent.width - x - Theme.dp(30)
            visible: menu.title !== ""
            text: menu.title
            color: Theme.textSecondary
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        ListView {
            id: list

            y: Math.max(Theme.dp(140), heading.y + heading.height + Theme.dp(24))
            width: parent.width
            height: parent.height - y - Theme.dp(menu.alt === "" ? 80 : 130)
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

                // Inside Touch, `menu` is its own bool.
                function take() {
                    menu.index = index;
                }

                width: list.width
                height: body.height + (modelData.gap ? Theme.dp(26) : 0)

                Accessible.role: modelData.check !== undefined || modelData.toggle !== undefined ? Accessible.CheckBox : Accessible.Button
                Accessible.name: modelData.label || ""
                Accessible.description: detail
                Accessible.checked: modelData.check === true || modelData.toggle === true
                Accessible.focusable: true
                Accessible.focused: focused
                Accessible.onPressAction: menu.finish(index)

                Item {
                    id: body

                    y: row.modelData.gap ? Theme.dp(26) : 0
                    width: parent.width
                    height: Math.max(menu.rowHeight, words.height + Theme.dp(8))

                    Item {
                        objectName: "menuRow"
                        anchors.fill: parent
                        anchors.leftMargin: Theme.dp(20)
                    }

                    Loader {
                        x: words.x + label.x
                        y: words.y + label.y
                        width: label.width
                        height: label.height
                        active: row.focused
                        sourceComponent: Glow {
                            source: label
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
                        width: parent.width - x - Theme.dp(row.modelData.swatch ? 100 : 30)
                        spacing: Theme.dp(4)

                        Label {
                            id: label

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

                    Rectangle {
                        objectName: "menuSwatch"
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.dp(44)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(48)
                        height: Theme.dp(28)
                        visible: !!row.modelData.swatch
                        color: row.modelData.swatch || "transparent"
                        border.width: Math.max(1, Theme.dp(1.5))
                        border.color: Theme.hairline
                    }

                    Kit.Touch {
                        direct: true
                        onPicked: row.take()
                    }
                }
            }
        }

        Repeater {
            model: [true, false]

            Item {
                required property bool modelData

                objectName: modelData ? "moreAbove" : "moreBelow"
                y: modelData ? list.y : list.y + list.height - height
                width: parent.width
                height: Theme.dp(56)
                visible: modelData ? list.contentY > list.originY + 1 : list.contentY + list.height < list.originY + list.contentHeight - 1

                Rectangle {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.dp(2)
                    rotation: parent.modelData ? 180 : 0
                    gradient: Gradient {
                        GradientStop {
                            position: 0
                            color: Theme.alpha(Theme.panel, 0)
                        }
                        GradientStop {
                            position: 0.8
                            color: Theme.alpha(Theme.panel, 1)
                        }
                    }
                }

                XIcon {
                    x: (parent.width - width) / 2
                    y: parent.modelData ? -Theme.dp(6) : parent.height - height + Theme.dp(6)
                    width: Theme.dp(22)
                    height: width
                    rotation: parent.modelData ? 90 : -90
                    kind: "caret"
                }
            }
        }

        Kit.Swipe {
            flickable: list
        }

        Base.WheelKeys {}
    }
}
