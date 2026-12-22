import QtQuick

// A game's saves, prefix and storage. The look draws `entries` in `rows`, a settings list.
FocusScope {
    id: page

    objectName: "dataPage"

    required property Item rows
    // The button a question opens on: 0 Cancel, 1 the act.
    property int asksOn: 1

    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var store: api.screens.gameData

    readonly property var entries: (store.error !== "" ? [
            {
                key: "retry",
                label: "Try Again",
                type: "action",
                detail: store.error
            }
        ] : store.loading && store.count === 0 ? [
            {
                key: "reading",
                label: "Reading the game's folders…",
                type: "static"
            }
        ] : []).concat(store.rows).map(function (r) {
        return Object.assign({}, r, {
            icon: r.heading ? "" : page.iconOf(r.key)
        });
    })
    onEntriesChanged: rows.swap(entries, "retry")
    Component.onCompleted: rows.swap(entries, "retry")
    Component.onDestruction: store.unload()

    // The glyph of a row, "" for none.
    function iconOf(key) {
        return "";
    }

    onArgsChanged: {
        if (args && args.gameId)
            store.load(args.gameId);
    }

    function activate(index, row) {
        shell.play("ok");
        if (row.key === "retry") {
            store.reload();
            return;
        }
        if (row.key === "run") {
            shell.browse({
                title: "Run a Program in the Prefix",
                path: "~",
                files: true
            }, function (path) {
                if (path !== null)
                    store.runProgram(path);
            });
            return;
        }
        var ask = store.question(row.key);
        if (!ask) {
            store.act(row.key);
            return;
        }
        shell.dialogAsk({
            message: ask.title,
            detail: ask.detail,
            buttons: ["Cancel", ask.confirm],
            index: asksOn,
            danger: ask.danger ? 1 : -1
        }, function (i) {
            if (i === 1)
                store.act(row.key);
        });
    }
}
