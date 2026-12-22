import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries

FocusScope {
    id: page

    objectName: "storagePage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var store: api.screens.storage
    readonly property var picked: list.acts ? list.currentRow : null
    readonly property var asks: picked ? store.question(picked.key) : null
    readonly property bool acts: picked !== null && (asks !== null || !!picked.gameId || picked.key === "retry")
    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: asks ? asks.confirm : "OK"
        }
    ]

    readonly property var entries: (store.error !== "" ? [
            {
                key: "retry",
                label: "Measure Again",
                type: "action",
                detail: store.error,
                icon: "refresh"
            }
        ] : store.loading && store.count === 0 ? [
            {
                key: "measuring",
                label: "Measuring every folder…",
                type: "static",
                icon: "clock"
            }
        ] : []).concat(store.rows.map(function (r) {
        var kind = r.key.split(":")[0];
        var game = r.gameId ? api.allGames.byId(r.gameId) : null;
        return Object.assign({}, r, {
            label: r.heading && r.display ? r.label + "   " + r.display : r.label,
            icon: r.heading ? "" : kind === "root" ? "disk" : kind === "game" ? "pad" : kind === "trash" ? "trash" : "",
            swatchImage: game ? String(Entries.picture(game)) : ""
        });
    }))
    onEntriesChanged: list.swap(entries, "retry")

    Component.onCompleted: store.load()

    onActiveFocusChanged: if (activeFocus && store.count > 0)
        store.load()

    function activate(index, row) {
        Sound.play("ok");
        if (row.key === "retry") {
            store.load();
            return;
        }
        if (row.gameId) {
            shell.push("pages/DataPage.qml", {
                gameId: row.gameId
            });
            return;
        }
        var ask = store.question(row.key);
        if (!ask)
            return;
        shell.dialogAsk({
            message: ask.title,
            detail: row.target,
            buttons: ["Cancel", ask.confirm],
            index: 0,
            danger: 1
        }, function (i) {
            if (i === 1)
                store.act(row.key);
        });
    }

    Trail {
        icon: "disk"
        badge: "wrench"
    }

    Column {
        x: Theme.dp(96)
        y: Theme.dp(72)
        width: Theme.dp(420)
        spacing: Theme.dp(8)

        Label {
            width: parent.width
            text: "Storage Settings"
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.sp(Theme.fontRow)
        }

        Label {
            width: parent.width
            visible: text !== ""
            text: page.store.free !== "" ? page.store.free + " free" : ""
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    XRows {
        id: list

        anchors.fill: parent
        shell: page.shell
        focus: true
        mark: "folder"
        Component.onCompleted: swap(page.entries, "retry")

        onActivatedRow: (i, row) => page.activate(i, row)
        onEscapedLeft: {
            Sound.play("back");
            page.closeRequested();
        }
    }
}
