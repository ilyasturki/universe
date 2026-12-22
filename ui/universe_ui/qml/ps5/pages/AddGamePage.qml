import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit
import "../../kit/Forms.js" as Forms

// Add Game, as a Settings page: a file on this machine, a store, or what Lutris already has.
Kit.AddGamePage {
    id: page

    rows: rows
    readonly property bool strip: true
    property int part: 0
    // "parts" or "rows"
    property string zone: "parts"
    readonly property var parts: Forms.parts(content, "Game File")
    readonly property var partRows: parts[Math.max(0, Math.min(part, parts.length - 1))].rows

    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: zone !== "rows" || !currentRow || currentRow.heading ? "OK" : currentRow.action || "Select"
        }
    ]

    function land(i) {
        part = Math.max(0, parts.findIndex(function (p) {
            return p.rows.indexOf(content[i]) >= 0;
        }));
        partList.index = part;
    }

    onPartChanged: Qt.callLater(rows.reset)
    onPartsChanged: if (part >= parts.length)
        partList.index = part = parts.length - 1

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isCancel(event) && page.zone === "rows") {
            event.accepted = true;
            page.shell.play("back");
            page.zone = "parts";
            partList.forceActiveFocus();
        }
    }

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: title
        anchors.left: parent.left
        anchors.right: parent.right
        title: "Add Game"
    }

    SectionList {
        id: partList

        objectName: "partList"
        x: Theme.dp(172)
        y: title.height + Theme.dp(10)
        width: Theme.dp(430)
        height: parent.height - y - Theme.dp(96)
        sections: page.parts
        focus: page.zone === "parts"

        onActivated: function (i) {
            page.part = i;
        }
        onPointed: page.zone = "parts"
        onEscapedRight: {
            page.zone = "rows";
            rows.forceActiveFocus();
        }
    }

    Label {
        id: status
        x: rows.x
        y: title.height + Theme.dp(24)
        width: rows.width
        visible: text !== ""
        text: page.form.busy ? "Reading the Lutris library…" : api.allGames.count === 0 ? "Your first game: a file on this machine, a store, or what Lutris already has." : ""
        color: Theme.textSecondary
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    SettingsRows {
        id: rows

        shell: page.shell
        x: Theme.dp(672)
        y: title.height + Theme.dp(24) + (status.visible ? status.implicitHeight + Theme.dp(20) : 0)
        width: parent.width - x - Theme.dp(Theme.columnRight + 16)
        height: parent.height - y - Theme.dp(96)
        model: page.partRows
        focus: page.zone === "rows"

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedDown: page.shell.play("edge")
        onPointed: page.zone = "rows"
        onEscapedLeft: {
            page.zone = "parts";
            partList.forceActiveFocus();
        }
    }
}
