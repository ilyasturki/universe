import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries

// Every session of one game, newest first; Cross reads what the game wrote.
FocusScope {
    id: page

    objectName: "playLogPage"
    property var shell: null
    property var args: ({})
    readonly property var hints: []
    signal closeRequested
    focus: true

    readonly property var game: args && args.gameId ? api.gameIncludingHidden(args.gameId) : null
    readonly property var store: api.screens.sessions
    readonly property var rows: store.rows
    // A session to land on, as the dock's "sessions" asks; once.
    property string landing: ""

    readonly property var entries: rows.length === 0 ? [
        {
            key: "none",
            label: "Not played yet",
            type: "static",
            icon: "clock",
            display: "",
            detail: "Every session and what the game wrote will be listed here."
        }
    ] : rows.map(function (r) {
        var bits = [];
        if (!r.live) {
            bits.push(r.endText);
            if (r.hasRecording)
                bits.push("Recorded");
            if (r.hasJournal)
                bits.push("Journal");
        }
        return {
            key: r.live ? "live" : r.session,
            label: r.live ? "Playing now" : r.dateText,
            type: "action",
            icon: r.live ? "play" : r.bad ? "info" : "clock",
            display: r.live ? "" : r.durationText,
            detail: bits.join(" · "),
            session: r.session,
            live: r.live,
            hasRecording: r.hasRecording,
            hasJournal: r.hasJournal
        };
    })

    onEntriesChanged: {
        list.swap(entries);
        landSoon.restart();
    }

    onArgsChanged: {
        landing = args && args.session ? String(args.session) : "";
        if (args && args.gameId)
            store.load(args.gameId);
        landSoon.restart();
    }

    Component.onDestruction: store.unload()

    function land() {
        var i = entries.findIndex(function (r) {
            return r.session === page.landing;
        });
        if (landing !== "" && i >= 0) {
            list.jumpTo(i);
            landing = "";
        }
    }

    function read(row) {
        Sound.play("ok");
        shell.push("pages/SessionLogPage.qml", {
            gameId: args.gameId,
            session: row.session,
            label: row.label
        });
    }

    function options() {
        var row = list.currentRow;
        if (!row || row.session === undefined) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        var items = [
            {
                label: "Read the Log",
                act: "log"
            }
        ];
        if (row.hasRecording)
            items.push({
                label: "Watch the Recording",
                act: "watch"
            });
        if (row.hasJournal)
            items.push({
                label: "Journal Entry",
                act: "journal"
            });
        var id = args.gameId;
        shell.showMenu({
            title: row.label,
            items: items
        }, function (i) {
            if (i < 0)
                return;
            var act = items[i].act;
            if (act === "log") {
                page.read(row);
            } else if (act === "watch") {
                api.screens.album.load(id);
                page.shell.push("pages/PlayerPage.qml", {
                    gameId: id,
                    session: row.session
                });
            } else if (act === "journal") {
                api.screens.news.load(id);
                page.shell.push("pages/ArticlePage.qml", {
                    gameId: id,
                    session: row.session
                });
            }
        });
    }

    // Not Qt.callLater: a call still queued when the page is popped would run on the dead page.
    Timer {
        id: landSoon
        interval: 0
        onTriggered: page.land()
    }

    Trail {
        icon: "clock"
        picture: page.game ? Entries.picture(page.game) : ""
    }

    Label {
        x: Theme.dp(316) - width / 2
        y: Theme.dp(Theme.itemY + 72)
        width: Theme.dp(300)
        horizontalAlignment: Text.AlignHCenter
        visible: page.rows.length > 0
        text: page.rows.length + (page.rows.length === 1 ? " session" : " sessions")
        color: Theme.textSecondary
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    XRows {
        id: list

        anchors.fill: parent
        focus: true
        shell: page.shell
        anchorX: Theme.dp(585)
        restIcon: 40
        onIcon: 80
        titleGap: 100
        valueRight: width - Theme.dp(520)
        menuKeys: true
        menued: page.shell !== null && page.shell.menuUp
        mark: "clock"

        onActivatedRow: (i, row) => page.read(row)
        onOptions: page.options()
        onEscapedLeft: {
            Sound.play("back");
            page.shell.pop();
        }
    }
}
