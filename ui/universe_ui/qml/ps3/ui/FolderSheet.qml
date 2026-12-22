import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

// A folder or a file of this machine, as a plain list on the darkened screen.
Modal {
    id: sheet

    property var shell: null
    property string title: ""
    property string zone: "list"
    property int chipIndex: 0
    property int index: 0

    readonly property var browser: api.screens.paths
    readonly property bool files: browser.files
    readonly property var entries: browser.entries
    readonly property int rowCount: entries.length + 1

    readonly property var hints: {
        var out = [];
        if (!files)
            out.push({
                glyph: "X",
                label: "Use this folder"
            });
        out.push({
            glyph: "Y",
            label: "Type a path"
        });
        out.push({
            glyph: "B",
            label: "Cancel"
        });
        out.push({
            glyph: "A",
            label: zone === "chips" ? "Go" : index === 0 ? "Up" : (entries[index - 1] && !entries[index - 1].dir ? "Choose" : "Open")
        });
        return out;
    }

    readonly property real rowHeight: Theme.dp(68)

    carded: false
    scrimColor: "black"
    scrimOpacity: 0.82

    function show(spec, done) {
        title = spec.title || "Choose a folder";
        browser.open(spec.path || "", spec.files === true);
        zone = "list";
        index = 0;
        chipIndex = 0;
        present(done);
    }

    function activate() {
        if (zone === "chips") {
            Sound.play("ok");
            browser.go(browser.shortcuts[chipIndex].path);
            zone = "list";
            index = 0;
            return;
        }
        if (index === 0) {
            browser.up() ? Sound.play("ok") : Sound.play("edge");
            return;
        }
        var entry = entries[index - 1];
        if (!entry)
            return;
        Sound.play("ok");
        if (entry.dir) {
            browser.enter(index - 1);
            index = 0;
        } else {
            finish(entry.path);
        }
    }

    function typePath() {
        Sound.play("ok");
        var done = callback;
        callback = null;
        open = false;
        shell.prompt({
            title: "Path",
            value: browser.path,
            path: true
        }, done);
    }

    Keys.onUpPressed: {
        if (zone === "list" && index > 0)
            index--;
        else if (zone === "list" && browser.shortcuts.length > 0)
            zone = "chips";
        else {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
    }
    Keys.onDownPressed: {
        if (zone === "chips")
            zone = "list";
        else if (index < rowCount - 1)
            index++;
        else {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
    }
    function stepChip(d) {
        var next = chipIndex + d;
        if (zone === "chips" && next >= 0 && next < browser.shortcuts.length) {
            chipIndex = next;
            Sound.play("tick");
        } else {
            Sound.play("edge");
        }
    }
    Keys.onLeftPressed: stepChip(-1)
    Keys.onRightPressed: stepChip(1)

    Keys.onPressed: function (event) {
        event.accepted = true;
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            activate();
        } else if (api.keys.isCancel(event)) {
            Sound.play("back");
            finish(null);
        } else if (api.keys.isDetails(event)) {
            if (files)
                Sound.play("edge");
            else {
                Sound.play("ok");
                finish(browser.path);
            }
        } else if (api.keys.isFilters(event)) {
            typePath();
        }
    }

    Label {
        id: header
        x: Theme.dp(360)
        y: Theme.dp(96)
        width: parent.width - x * 2
        text: sheet.title
        font.pixelSize: Theme.sp(Theme.fontHead)
    }

    Label {
        id: where

        x: header.x
        anchors.top: header.bottom
        anchors.topMargin: Theme.dp(8)
        width: header.width
        text: sheet.browser.display(sheet.browser.path)
        color: Theme.textSecondary
        elide: Text.ElideMiddle
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    ListView {
        id: chips
        objectName: "chips"

        x: header.x
        y: Math.max(Theme.dp(220), where.y + where.height + Theme.dp(12))
        width: header.width
        height: count > 0 ? Theme.dp(54) : 0
        orientation: ListView.Horizontal
        spacing: Theme.dp(16)
        model: sheet.browser.shortcuts
        currentIndex: sheet.chipIndex
        interactive: false
        clip: true
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: 0
        preferredHighlightEnd: width
        highlightMoveDuration: Theme.durSlide
        highlightMoveVelocity: -1

        delegate: Item {
            id: chip

            required property var modelData
            required property int index
            readonly property bool focused: sheet.zone === "chips" && index === sheet.chipIndex

            width: word.implicitWidth + Theme.dp(44)
            height: chips.height

            Rectangle {
                anchors.fill: parent
                anchors.margins: Theme.dp(2)
                radius: height / 2
                color: chip.focused ? Qt.rgba(1, 1, 1, 0.24) : "transparent"
                border.width: Theme.dp(2)
                border.color: chip.focused ? "white" : Theme.hairline
            }

            Label {
                id: word
                anchors.centerIn: parent
                text: chip.modelData.label
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            Kit.Touch {
                current: chip.focused
                onPicked: {
                    sheet.zone = "chips";
                    sheet.chipIndex = chip.index;
                }
            }
        }
    }

    ListView {
        id: list

        x: header.x
        y: Theme.dp(300)
        width: header.width
        height: parent.height - y - Theme.dp(120)
        model: sheet.rowCount
        currentIndex: sheet.index
        interactive: false
        clip: true
        highlightFollowsCurrentItem: false
        onCurrentIndexChanged: Theme.reveal(list, currentIndex * sheet.rowHeight, (currentIndex + 1) * sheet.rowHeight, height)

        Behavior on contentY {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }

        delegate: Item {
            id: line

            required property int index
            readonly property bool focused: sheet.zone === "list" && index === sheet.index
            readonly property var entry: index === 0 ? null : sheet.entries[index - 1]

            width: list.width
            height: sheet.rowHeight

            Rectangle {
                anchors.fill: parent
                visible: line.focused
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
                x: Theme.dp(20)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(40)
                height: width
                kind: line.index === 0 ? "back" : line.entry && line.entry.dir ? "folder" : "disk"
            }

            Label {
                x: Theme.dp(84)
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x - Theme.dp(20)
                text: line.index === 0 ? ".." : line.entry ? line.entry.name : ""
                color: line.focused ? Theme.text : Theme.textSecondary
                elide: Text.ElideMiddle
            }

            Kit.Touch {
                current: line.focused
                onPicked: {
                    Sound.play("tick");
                    sheet.zone = "list";
                    sheet.index = line.index;
                }
            }
        }
    }

    Kit.Swipe {
        flickable: list
    }
}
