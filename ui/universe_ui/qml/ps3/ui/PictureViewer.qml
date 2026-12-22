import QtQuick
import "../core"
import "../sound"

// The console's photo viewer: one picture full screen, Left and Right through the others, △ its control panel.
FocusScope {
    id: viewer

    // [{ url, gameTitle, dateText, path, hasJournal }]
    property var rows: []
    property int index: 0
    property bool open: false
    property bool details: false
    readonly property var row: rows[index] || null
    readonly property bool panelOpen: panel.open
    readonly property var hints: panel.open ? [] : [
        {
            glyph: "Y",
            label: "Control Panel"
        },
        {
            glyph: "B",
            label: "Back"
        }
    ]

    signal closed
    signal journal
    signal remove

    anchors.fill: parent
    visible: backdrop.opacity > 0.01

    function show(i) {
        index = Math.max(0, Math.min(rows.length - 1, i));
        details = false;
        open = true;
        forceActiveFocus();
    }

    function close() {
        panel.open = false;
        open = false;
        viewer.closed();
    }

    function step(d) {
        index = Sound.stepped(index, d, rows.length);
    }

    onRowsChanged: {
        if (open && rows.length === 0)
            close();
        else if (index >= rows.length)
            index = Math.max(0, rows.length - 1);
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
        if (api.keys.isFilters(event) || api.keys.isMenu(event)) {
            Sound.play("ok");
            panel.show("next");
        } else if (api.keys.isDetails(event) && row && row.hasJournal) {
            Sound.play("ok");
            viewer.journal();
        } else if (api.keys.isCancel(event) || api.keys.isAccept(event)) {
            Sound.play("back");
            close();
        }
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
        source: viewer.open && viewer.row ? viewer.row.url : ""
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        sourceSize.width: 1920
        opacity: backdrop.opacity
    }

    TapHandler {
        enabled: viewer.open && !panel.open
        onTapped: function (point) {
            if (point.position.x < viewer.width / 3)
                viewer.step(-1);
            else if (point.position.x > viewer.width * 2 / 3)
                viewer.step(1);
            else
                api.keys.press("Filters");
        }
    }

    Column {
        x: Theme.dp(96)
        y: Theme.dp(64)
        width: parent.width - 2 * x
        visible: viewer.open && viewer.row !== null && (panel.open || viewer.details)
        spacing: Theme.dp(4)

        Label {
            width: parent.width
            text: viewer.row ? viewer.row.gameTitle : ""
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }

        Label {
            width: parent.width
            text: viewer.row ? viewer.row.dateText + "   " + (viewer.index + 1) + " / " + viewer.rows.length : ""
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            width: parent.width
            visible: viewer.details
            text: viewer.row ? viewer.row.path : ""
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            maximumLineCount: 3
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }
    }

    ControlPanel {
        id: panel

        objectName: "viewerPanel"
        items: [
            {
                act: "previous",
                label: "Previous",
                shape: "previous",
                dim: viewer.index <= 0
            },
            {
                act: "next",
                label: "Next",
                shape: "next",
                dim: viewer.index >= viewer.rows.length - 1
            },
            {
                act: "journal",
                label: "Journal Entry",
                icon: "book",
                dim: !(viewer.row && viewer.row.hasJournal)
            },
            {
                act: "details",
                label: "Information",
                icon: "info"
            },
            {
                act: "remove",
                label: "Delete",
                icon: "trash"
            }
        ]
        onDismissed: viewer.forceActiveFocus()
        onPicked: function (act) {
            if (act === "previous")
                viewer.step(-1);
            else if (act === "next")
                viewer.step(1);
            else if (act === "details")
                viewer.details = !viewer.details;
            else {
                panel.close();
                if (act === "journal")
                    viewer.journal();
                else
                    viewer.remove();
            }
        }
    }
}
