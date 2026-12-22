import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "../../kit/Removal.js" as Removal

// The journal as a column of the cross: every session, newest first; Cross reads its entry, or asks for one.
FocusScope {
    id: page

    objectName: "newsPage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var store: api.screens.news
    readonly property var rows: store.rows
    property string filterId: ""
    property double now: Date.now()
    readonly property int index: column.index

    readonly property var entries: rows.filter(function (r) {
        return filterId === "" || r.gameId === filterId;
    })
    readonly property var current: column.index >= 0 && column.index < entries.length ? entries[column.index] : null
    readonly property var game: filterId !== "" ? api.allGames.byId(filterId) : null
    readonly property bool anyPending: rows.some(function (r) {
        return r.state === "pending";
    })

    readonly property var hints: {
        var out = [
            {
                glyph: "Y",
                label: "Options",
                dim: current === null
            }
        ];
        if (current && current.hasRecording)
            out.push({
                glyph: "X",
                label: "Play Recording"
            });
        out.push({
            glyph: "B",
            label: "Back"
        }, {
            glyph: "A",
            label: current && blank(current) ? "Write" : "Read",
            dim: current === null || current.state === "pending"
        });
        return out;
    }

    Component.onCompleted: store.loadAll()
    Component.onDestruction: store.unload()

    onArgsChanged: {
        if (args.gameId)
            filterId = args.gameId;
    }

    Timer {
        interval: 1000
        running: page.anyPending
        repeat: true
        onTriggered: page.now = Date.now()
    }

    function blank(row) {
        return row.state === "none" || row.state === "deferred" || row.state === "failed";
    }

    function elapsed(startedAt) {
        var s = Math.round((now - Date.parse(startedAt)) / 1000);
        if (isNaN(s))
            return "";
        s = Math.max(0, s);
        if (s < 60)
            return s + " s";
        if (s < 3600)
            return Math.floor(s / 60) + " min";
        return Math.floor(s / 3600) + " h " + ("0" + Math.floor((s % 3600) / 60)).slice(-2);
    }

    function entryOf(r) {
        var g = api.allGames.byId(r.gameId);
        var note = r.state === "pending" ? page.elapsed(r.started_at) + " so far" : r.state === "deferred" ? r.reason + ". Another try " + r.retryText + "." : r.state === "failed" ? r.reason : "";
        var written = r.state === "written";
        return {
            key: r.gameId + ":" + r.session,
            icon: written ? "book" : r.state === "failed" ? "info" : r.state === "none" ? "plus" : "clock",
            picture: !written ? "" : r.images.length > 0 ? r.images[0] : g ? Entries.picture(g) : "",
            wide: written,
            faded: r.state === "none",
            title: r.state === "pending" ? "Writing the entry…" : r.state === "none" ? "No entry yet" : r.title,
            desc: [[r.gameTitle, r.dateText, r.durationText].filter(Boolean).join("   "), note].filter(Boolean).join("\n")
        };
    }

    function activate() {
        var row = current;
        if (!row || row.state === "pending") {
            Sound.play("edge");
            return;
        }
        if (blank(row)) {
            write(row, false);
            return;
        }
        Sound.play("ok");
        shell.push("pages/ArticlePage.qml", {
            gameId: row.gameId,
            session: row.session
        });
    }

    // Hands the session to the journal module: a first entry, another try, or a fresh one over what is there.
    function write(row, again) {
        if (!row || row.state === "pending") {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        store.write(row.gameId, row.session, again);
    }

    function watch(row) {
        if (!row || !row.hasRecording) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        shell.push("pages/PlayerPage.qml", {
            gameId: row.gameId,
            session: row.session
        });
    }

    function setFilter(id) {
        filterId = id;
        column.jumpTo(0);
    }

    function pickGame() {
        var ids = [""];
        var choices = ["All Games"];
        var counts = [rows.length];
        rows.forEach(function (r) {
            var i = ids.indexOf(r.gameId);
            if (i < 0) {
                ids.push(r.gameId);
                choices.push(r.gameTitle);
                counts.push(1);
            } else
                counts[i]++;
        });
        shell.pick({
            title: "Show",
            choices: choices.map(function (c, i) {
                return i === 0 ? c : c + "  (" + counts[i] + ")";
            }),
            index: Math.max(0, ids.indexOf(filterId))
        }, function (i) {
            if (i >= 0)
                setFilter(ids[i]);
        });
    }

    function options() {
        var row = current;
        if (!row) {
            Sound.play("edge");
            return;
        }
        var pending = row.state === "pending";
        var items = [];
        if (row.state === "written")
            items.push({
                label: "Read",
                act: "read"
            });
        if (blank(row))
            items.push({
                label: row.state === "none" ? "Write the Entry" : "Try Again Now",
                act: "write"
            });
        if (row.state === "written")
            items.push({
                label: "Write It Again",
                act: "rewrite"
            });
        if (row.hasRecording)
            items.push({
                label: "Play Recording",
                act: "recording"
            });
        items.push({
            label: filterId === "" ? "Only " + row.gameTitle : "All Games",
            act: "filter",
            gap: true
        }, {
            label: "Show…",
            act: "show"
        });
        if (row.state !== "none" || row.hasRecording)
            items.push({
                label: pending ? "Cancel the Writing…" : row.state === "none" ? "Delete Recording…" : "Delete Entry…",
                act: "remove",
                gap: true
            });
        Sound.play("ok");
        shell.showMenu({
            title: row.gameTitle + " · " + row.dateText,
            items: items
        }, function (i) {
            if (i < 0)
                return;
            var act = items[i].act;
            var reload = function () {
                store.loadAll();
            };
            if (act === "read")
                activate();
            else if (act === "write")
                write(row, false);
            else if (act === "rewrite")
                write(row, true);
            else if (act === "recording")
                watch(row);
            else if (act === "filter")
                setFilter(filterId === "" ? row.gameId : "");
            else if (act === "show")
                pickGame();
            else if (row.state === "none")
                Removal.recording(shell, api.screens, Object.assign({
                    hasJournal: false
                }, row), reload);
            else
                Removal.entry(shell, api.screens, row, reload);
        });
    }

    Trail {
        icon: "book"
        picture: page.game ? Entries.picture(page.game) : ""
    }

    KeptColumn {
        id: column

        objectName: "newsList"
        width: parent.width
        height: parent.height - Theme.dp(70)
        clip: true
        focus: true
        list: page.entries.map(page.entryOf)
        menued: page.shell !== null && page.shell.menuUp === true
        empty: page.store.loading ? "Loading…" : page.rows.length === 0 ? "No entries yet. The journal writes one after each session." : "No entries for this game yet."
        onActivated: page.activate()
        onOptions: page.options()
        onInfo: page.watch(page.current)
        onEscapedLeft: page.closeRequested()
        onEscapedRight: page.activate()
    }
}
