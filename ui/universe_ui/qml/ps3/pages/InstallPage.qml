import QtQuick
import "../core"
import "../sound"
import "../ui"
import "GameActions.js" as GameActions
import "../../kit" as Kit
import "../../core/Format.js" as Format

FocusScope {
    id: page

    objectName: "installPage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var sources: api.screens.sources
    // Every read of `sources.rows` copies the whole list out of Python.
    readonly property var listed: sources.rows
    // 0 the store's games, 1 Download Management.
    property int tab: 0
    // "main" (the columns) or "card" (a game's Install screen).
    property string zone: "main"
    property string cardId: ""
    property int cardIndex: 0
    readonly property bool cardOpen: zone === "card"

    readonly property string sourceName: sources.current ? sources.current.name : (sources.source || "Store")
    readonly property bool linked: sources.sources.length > 0
    readonly property bool loggedIn: sources.current ? sources.current.logged_in === true : false
    readonly property string gamesDir: sources.current && sources.current.games_dir ? sources.current.games_dir : ""
    readonly property bool running: sources.job !== null && sources.job !== undefined && (sources.job.ok === null || sources.job.ok === undefined)
    readonly property string libraryLine: sources.error !== "" ? sourceName + " unreachable · listing from " + (sources.libraryAge || "before") : sources.busy ? "Loading…" : !linked ? "" : (loggedIn ? "Signed in" : "Not signed in") + (sources.libraryAge ? " · refreshed " + sources.libraryAge : "")

    readonly property var collections: {
        var rows = listed;
        var all = rows.map(function (r, i) {
            return i;
        });
        if (sources.query)
            return all.length > 0 ? [
                {
                    id: "results",
                    title: "Results for “" + sources.query + "”",
                    items: all
                }
            ] : [];
        return [
            {
                id: "ready",
                title: "Ready to Install",
                items: all.filter(function (i) {
                    return !rows[i].installed;
                })
            },
            {
                id: "updates",
                title: "Updates",
                items: all.filter(function (i) {
                    return rows[i].installed && rows[i].pending;
                })
            },
            {
                id: "installed",
                title: "On This PC",
                items: all.filter(function (i) {
                    return rows[i].installed;
                })
            }
        ].filter(function (c) {
            return c.items.length > 0;
        });
    }

    readonly property real onDisk: listed.reduce(function (sum, r) {
        return sum + (r.installed ? r.disk_size : 0);
    }, 0)

    readonly property var lines: {
        var rows = listed, out = [], jobs = [], installed = [], busy = 0, paused = 0;
        for (var i = 0; i < rows.length; i++) {
            if (rows[i].busy || rows[i].partial) {
                jobs.push(i);
                rows[i].busy ? busy++ : paused++;
            } else if (rows[i].installed)
                installed.push(i);
        }
        if (jobs.length > 0) {
            out.push({
                heading: true,
                label: ["Installing", busy > 0 ? busy + " running" : "", paused > 0 ? paused + " paused" : ""].filter(Boolean).join(" · ")
            });
            jobs.forEach(function (k) {
                out.push({
                    row: k,
                    game: rows[k]
                });
            });
        }
        var ups = sources.updates;
        if (ups.length > 0) {
            out.push({
                heading: true,
                label: "Updates · " + Format.plural(ups.length, "update", "updates")
            });
            out.push({
                all: true
            });
            ups.forEach(function (u, k) {
                out.push({
                    update: k,
                    item: u
                });
            });
        }
        if (installed.length > 0)
            out.push({
                heading: true,
                label: "On This PC · " + Format.plural(installed.length, "game", "games") + (page.onDisk > 0 ? " · " + Format.bytes(page.onDisk) : "")
            });
        installed.forEach(function (k) {
            out.push({
                row: k,
                game: rows[k]
            });
        });
        return out;
    }

    function utility(act, icon, title, desc, value) {
        return {
            key: "do:" + act,
            act: act,
            icon: icon,
            title: title,
            desc: desc || "",
            value: value || ""
        };
    }

    function gameEntry(g, index) {
        var moving = g.busy || g.partial;
        return {
            key: "game:" + g.id,
            row: index,
            icon: "pad",
            picture: g.banner || g.image,
            wide: true,
            title: g.title,
            desc: moving ? statusOf(g) : [statusOf(g), g.installed ? "" : sizesOf(g)].filter(Boolean).join("\n"),
            value: isLive(g) && sources.job.total > 0 ? Math.floor(fractionOf(g) * 100) + "%" : g.sizeText,
            bar: moving ? fractionOf(g) : undefined
        };
    }

    readonly property var storeEntries: {
        var out = [];
        var add = function (e) {
            out.push(e);
        };
        if (sources.error !== "")
            add(utility("refresh", "info", "Try Again", sources.error));
        else if (sources.busy && collections.length === 0)
            add({
                key: "loading",
                icon: "refresh",
                title: "Loading…",
                dim: true
            });
        else if (!linked)
            add(utility("sources", "cloud", "No Store Linked Yet", "Link your stores in Settings › Stores; their games show up here to install."));
        else if (!loggedIn)
            add(utility("sources", "cloud", "Sign In to " + sourceName, "Link your stores in Settings › Stores; their games show up here to install."));
        else if (collections.length === 0)
            add(sources.query !== "" ? utility("clear", "back", "Nothing Matched “" + sources.query + "”", "Clear the search to see your games.") : utility("refresh", "refresh", "Nothing Here Yet", "Ask " + sourceName + " for your games again."));
        if (sources.stores.length > 1)
            add(utility("store", "bag", "Change Store", "", sourceName));
        add(utility("search", "search", "Search", "Search " + sourceName, sources.query));
        if (sources.query !== "" && collections.length > 0)
            add(utility("clear", "back", "Clear the Search"));
        add(utility("tab", "down", "Download Management", "", running ? "1 running" : sources.updates.length > 0 ? Format.plural(sources.updates.length, "update", "updates") : ""));
        collections.forEach(function (c) {
            out.push({
                key: "head:" + c.id,
                heading: true,
                title: c.title + " · " + Format.plural(c.items.length, "game", "games")
            });
            c.items.forEach(function (i) {
                if (listed[i])
                    out.push(gameEntry(listed[i], i));
            });
        });
        return out;
    }

    readonly property var downloadEntries: {
        var out = [utility("tab", "bag", linked ? sourceName : "Store", "Your store's games")];
        if (lines.length === 0)
            out.push(sources.busy ? {
                key: "loading",
                icon: "refresh",
                title: "Loading…",
                dim: true
            } : {
                key: "do:none",
                act: "tab",
                first: true,
                icon: "disk",
                title: "Nothing Installed Yet",
                desc: "What you install from a store shows up here."
            });
        lines.forEach(function (l, i) {
            if (l.heading)
                out.push({
                    key: "head:" + l.label.split(" ")[0],
                    heading: true,
                    title: l.label
                });
            else if (l.all)
                out.push({
                    key: "all",
                    line: i,
                    icon: "down",
                    title: "Update Everything",
                    desc: Format.plural(sources.updates.length, "update", "updates") + " from " + sourceName
                });
            else if (l.update !== undefined)
                out.push({
                    key: "update:" + l.item.id,
                    line: i,
                    icon: "refresh",
                    title: l.item.title,
                    desc: [l.item.version ? "Version " + l.item.version : "", l.item.date || ""].filter(Boolean).join(" · ")
                });
            else
                out.push(Object.assign(gameEntry(l.game, l.row), {
                    line: i,
                    desc: isLive(l.game) ? statusOf(l.game) : l.game.pending ? "Update available" : l.game.status
                }));
        });
        return out;
    }

    readonly property var column: tab === 0 ? store : downloads
    readonly property var entry: column.current
    readonly property int currentRow: entry && entry.row !== undefined && entry.row < listed.length ? entry.row : -1
    readonly property var current: currentRow >= 0 ? listed[currentRow] : null
    readonly property int lineIndex: tab === 1 && downloads.current && downloads.current.line !== undefined ? downloads.current.line : -1
    readonly property var line: lineIndex >= 0 && lineIndex < lines.length ? lines[lineIndex] : null

    readonly property int cardRow: {
        var id = cardId;
        return id === "" ? -1 : listed.findIndex(function (r) {
            return r.id === id;
        });
    }
    readonly property var cardEntry: cardRow >= 0 ? listed[cardRow] : null
    readonly property var cardActions: cardEntry ? actionsFor(cardEntry) : []

    readonly property var hints: {
        var out = [];
        if (running)
            out.push({
                glyph: "X",
                label: "Cancel " + (sources.job.label.indexOf("Updating") === 0 ? "Update" : "Install")
            });
        out.push({
            glyph: "Y",
            label: "Options"
        }, {
            glyph: "B",
            label: "Back"
        });
        var label = "";
        if (cardOpen && cardActions.length > 0)
            label = cardActions[Math.min(cardIndex, cardActions.length - 1)].label;
        else if (!cardOpen && line)
            label = line.all ? "Update Everything" : line.update !== undefined ? "Update" : "Open";
        else if (!cardOpen && current)
            label = "Open";
        if (label !== "")
            out.push({
                glyph: "A",
                label: label
            });
        return out;
    }

    Component.onCompleted: {
        sources.load();
        store.fill(storeEntries);
        downloads.fill(downloadEntries);
    }

    onStoreEntriesChanged: store.fill(storeEntries)
    onDownloadEntriesChanged: downloads.fill(downloadEntries)

    onArgsChanged: if (args && args.tab !== undefined)
        tab = args.tab === 1 || args.tab === "downloads" ? 1 : 0

    onCurrentChanged: if (current && !current.installed && !current.download_size)
        sources.peek(currentRow)

    onActiveFocusChanged: if (activeFocus)
        Qt.callLater(focusZone)
    onZoneChanged: Qt.callLater(focusZone)
    onTabChanged: Qt.callLater(focusZone)

    function focusZone() {
        var item = cardOpen ? card : column;
        if (activeFocus && !item.activeFocus)
            item.forceActiveFocus();
    }

    function setTab(t) {
        if (t < 0 || t > 1 || (t === tab && !cardOpen)) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        tab = t;
        zone = "main";
    }

    function fractionOf(g) {
        if (!g)
            return 0;
        if (g.busy && running && sources.job.game === g.id && sources.job.total > 0)
            return sources.job.done / sources.job.total;
        return g.disk_size > 0 ? g.partial_bytes / g.disk_size : 0;
    }

    function isLive(g) {
        return g !== null && g.busy && running && sources.job.game === g.id;
    }

    function statusOf(g) {
        if (!g)
            return "";
        if (isLive(g))
            return sources.job.message.replace(sources.job.label + " · ", "");
        if (g.busy || g.partial)
            return g.status;
        if (g.installed)
            return g.status + (g.sizeText ? " · " + g.sizeText : "");
        if (!g.owned)
            return "Not owned on " + sourceName;
        return "Owned on " + sourceName;
    }

    function sizesOf(g) {
        var parts = [];
        if (!g.installed && g.download_size > 0)
            parts.push(Format.bytes(g.download_size) + " to download");
        if (g.disk_size > 0)
            parts.push(Format.bytes(g.disk_size) + " on disk");
        if (parts.length === 0 && !g.installed)
            parts.push("Size not known yet");
        return parts.join(" · ");
    }

    function libraryGameOf(g) {
        return g && g.game_id !== "" ? api.allGames.byId(g.game_id) : null;
    }

    function mainOf(g) {
        if (g.busy)
            return {
                act: "cancel",
                label: "Cancel"
            };
        if (g.partial)
            return {
                act: "resume-download",
                label: "Resume"
            };
        if (g.pending)
            return {
                act: "update",
                label: "Update"
            };
        if (!g.installed && g.owned)
            return {
                act: "install",
                label: "Install"
            };
        if (g.installed && libraryGameOf(g))
            return {
                act: "play",
                label: "Start"
            };
        if (g.installed && g.game_id === "")
            return {
                act: "adopt",
                label: "Add to Library"
            };
        return null;
    }

    function moreOf(g) {
        var game = libraryGameOf(g);
        var discard = g.partial && !g.busy && !g.game_id ? [
            {
                label: "Delete Download…",
                act: "trash"
            }
        ] : [];
        if (!game)
            return g.installed && !g.linked ? [
                {
                    label: "Delete Files…",
                    act: "trash"
                }
            ] : discard;
        var session = api.universe.currentSession;
        var main = mainOf(g);
        var items = GameActions.options(game, !!session && session.id === game.id).filter(function (i) {
            return i.act !== "play" || (g.installed && (!main || main.act !== "play"));
        });
        if (g.installed && !api.universe.isPlaying(game.id)) {
            var at = items.findIndex(function (i) {
                return i.act === "remove";
            });
            items[at].gap = false;
            items.splice(at, 0, {
                label: "Uninstall…",
                act: "uninstall",
                gap: true
            });
        }
        return items;
    }

    function actionsFor(g) {
        var main = mainOf(g);
        var out = main ? [main] : [];
        if (moreOf(g).length > 0)
            out.push({
                act: "more",
                label: "Options"
            });
        return out;
    }

    function askInstall(g, index) {
        var free = sources.freeSpace > 0 ? Format.bytes(sources.freeSpace) + " free" + (gamesDir ? " in " + gamesDir : "") : gamesDir ? "Into " + gamesDir : "";
        shell.dialogAsk({
            message: "Do you want to install " + g.title + "?",
            detail: [sizesOf(g), free].filter(Boolean).join("\n"),
            buttons: ["Cancel", "Install"]
        }, function (k) {
            if (k === 1)
                Sound.play(sources.install(index) !== "" ? "ok" : "edge");
        });
    }

    function cancel() {
        if (!running) {
            Sound.play("edge");
            return;
        }
        sources.cancel() ? Sound.play("back") : Sound.play("edge");
    }

    function perform(id, g, index) {
        if (!g)
            return;
        var title = g.title, gameId = g.game_id;
        if (id === "install") {
            Sound.play("ok");
            askInstall(g, index);
        } else if (id === "resume-download" || id === "update") {
            Sound.play(sources.install(index) !== "" ? "ok" : "edge");
        } else if (id === "adopt") {
            Sound.play(sources.adopt(index) !== "" ? "ok" : "edge");
        } else if (id === "cancel") {
            cancel();
        } else if (id === "more") {
            Sound.play("open");
            var items = moreOf(g);
            shell.showMenu({
                title: title,
                items: items
            }, function (i) {
                if (i >= 0)
                    page.perform(items[i].act, g, index);
            });
        } else if (id === "uninstall") {
            var via = api.universe.uninstallVia(gameId);
            shell.dialogAsk({
                message: "Do you want to uninstall " + title + "?",
                detail: (via ? via + " removes the files" : "The install folder goes to the trash") + "; the hours and the journal stay.",
                buttons: ["Cancel", "Uninstall"],
                danger: 1,
                index: 0
            }, function (k) {
                if (k === 1)
                    sources.uninstall(gameId);
            });
        } else if (id === "trash" && g.partial) {
            shell.dialogAsk({
                message: "Do you want to delete " + title + "'s download?",
                detail: sources.discardVia ? sources.discardVia + " removes it." : "What came down goes to the trash.",
                buttons: ["Cancel", "Delete"],
                danger: 1,
                index: 0
            }, function (k) {
                if (k === 1)
                    sources.trash(g.id);
            });
        } else if (id === "trash") {
            shell.dialogAsk({
                message: "Do you want to delete " + title + "'s files?",
                detail: (sources.uninstalls ? sourceName + " uninstalls it" : g.dir + " goes to the trash") + ". No game in your library uses it.",
                buttons: ["Cancel", "Delete"],
                danger: 1,
                index: 0
            }, function (k) {
                if (k === 1)
                    sources.trash(g.id);
            });
        } else if (id === "remove") {
            shell.dialogAsk({
                message: "Do you want to remove " + title + " from the library?",
                detail: "The entry is archived; the files are left where they are.",
                buttons: ["Cancel", "Remove"],
                danger: 1,
                index: 0
            }, function (k) {
                if (k === 1)
                    sources.remove(gameId);
            });
        } else {
            shell.gameOption(id, gameId);
        }
    }

    function openCard(g) {
        if (!g) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        cardId = g.id;
        cardIndex = 0;
        body.contentY = 0;
        zone = "card";
    }

    function closeCard() {
        Sound.play("back");
        zone = "main";
    }

    function openSearch() {
        Sound.play("ok");
        shell.prompt({
            title: "Search " + sourceName,
            value: sources.query
        }, function (q) {
            if (q === null)
                return;
            store.kept = "";
            sources.search(q);
            tab = 0;
            zone = "main";
        });
    }

    function clearSearch() {
        Sound.play("back");
        store.kept = "";
        sources.search("");
    }

    function refresh() {
        Sound.play("ok");
        sources.refresh();
    }

    function openSources() {
        Sound.play("ok");
        shell.push("pages/SettingsPage.qml", {
            section: "sources"
        });
    }

    function openStores() {
        Sound.play("ok");
        shell.menu("Store", sources.stores.map(function (s) {
            return {
                label: s.name,
                check: s.id === sources.source,
                act: s.id
            };
        }), function (id) {
            if (id === sources.source)
                return;
            store.kept = "";
            sources.pick(id);
            tab = 0;
            zone = "main";
        });
    }

    function run(act) {
        if (act === "search")
            openSearch();
        else if (act === "clear")
            clearSearch();
        else if (act === "cancel-job")
            cancel();
        else if (act === "update-all")
            Sound.play(sources.updateAll() !== "" ? "ok" : "edge");
        else if (act === "store")
            openStores();
        else if (act === "tab")
            setTab(1 - tab);
        else if (act === "refresh")
            refresh();
        else if (act === "sources")
            openSources();
    }

    function activate(entry) {
        if (entry.act)
            run(entry.act);
        else if (line && line.all)
            run("update-all");
        else if (line && line.update !== undefined)
            Sound.play(sources.update(line.update) !== "" ? "ok" : "edge");
        else
            openCard(current);
    }

    function options() {
        var g = cardOpen ? cardEntry : current;
        var index = cardOpen ? cardRow : currentRow;
        var main = g ? mainOf(g) : null;
        var items = (main ? [main] : []).concat(g ? moreOf(g) : []);
        var general = [
            {
                label: "Search…",
                act: "search"
            }
        ];
        if (sources.query !== "")
            general.push({
                label: "Clear the Search",
                act: "clear"
            });
        if (running && !(g && g.busy))
            general.push({
                label: sources.job.label.indexOf("Updating") === 0 ? "Cancel the Update" : "Cancel the Install",
                act: "cancel-job"
            });
        if (sources.updates.length > 0)
            general.push({
                label: "Update Everything",
                act: "update-all"
            });
        if (sources.stores.length > 1)
            general.push({
                label: "Change Store",
                act: "store"
            });
        general.push({
            label: tab === 0 ? "Download Management" : linked ? sourceName : "Store",
            act: "tab"
        }, {
            label: "Refresh",
            act: "refresh"
        }, {
            label: "Sources Settings",
            act: "sources"
        });
        general[0].gap = items.length > 0;
        var own = items.length;
        items = items.concat(general);
        shell.showMenu({
            title: g ? g.title : sourceName,
            items: items
        }, function (i) {
            if (i < 0)
                return;
            if (i < own)
                page.perform(items[i].act, g, index);
            else
                page.run(items[i].act);
        });
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isPrevPage(event) || api.keys.isNextPage(event))
            setTab(api.keys.isPrevPage(event) ? 0 : 1);
        else if (api.keys.isFilters(event) || api.keys.isMenu(event))
            options();
        else if (api.keys.isDetails(event))
            cancel();
        else if (api.keys.isCancel(event) && cardOpen)
            closeCard();
        else if (api.keys.isCancel(event) && sources.query !== "")
            clearSearch();
        else
            return;
        event.accepted = true;
    }

    Connections {
        target: page.sources
        function onMessage(text) {
            page.shell.showToast(text);
        }
    }

    component Drill: XColumn {
        property string kept: ""
        property bool filling: false

        function fill(next) {
            filling = true;
            var was = index;
            entries = next;
            var at = next.findIndex(function (e) {
                return e.key === kept;
            });
            if (at < 0 && kept === "") {
                at = next.findIndex(function (e) {
                    return e.row !== undefined || e.line !== undefined || e.first === true;
                });
                if (at < 0)
                    at = next.findIndex(function (e) {
                        return !e.heading;
                    });
            }
            jumpTo(at >= 0 ? at : was);
            filling = false;
        }

        onIndexChanged: if (!filling && entries[index])
            kept = entries[index].key

        anchorX: Theme.dp(660)
        titleGap: 186
        restIcon: 40
        onIcon: 96
        stepY: Theme.rowStep(Theme.gameStep)
        aboveY: Theme.dp(330)
        titleRight: width - Theme.dp(60)
        valueRight: width - Theme.dp(96)
        menuKeys: false

        onEscapedRight: Sound.play("edge")
    }

    component Level: Item {
        property bool shown: false
        property real away: 0

        width: page.width
        height: page.height
        x: shown ? 0 : away
        opacity: shown ? 1 : 0
        visible: opacity > 0.01

        Behavior on x {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }
    }

    Level {
        id: columns

        shown: !page.cardOpen

        Trail {
            icon: page.tab === 0 ? "bag" : "down"
        }

        Level {
            shown: page.tab === 0
            away: -Theme.dp(120)

            Drill {
                id: store
                onActivated: (i, entry) => page.activate(entry)
                onEscapedLeft: page.closeRequested()
                anchors.fill: parent
                focus: page.tab === 0
                lit: page.tab === 0
            }
        }

        Level {
            shown: page.tab === 1
            away: Theme.dp(120)

            Drill {
                id: downloads
                onActivated: (i, entry) => page.activate(entry)
                onEscapedLeft: page.closeRequested()
                anchors.fill: parent
                focus: page.tab === 1
                lit: page.tab === 1
            }
        }

        Column {
            x: Theme.dp(96)
            y: Theme.dp(72)
            width: Theme.dp(430)
            spacing: Theme.dp(14)

            TrailCaption {
                x: 0
                y: 0
                title: page.tab === 0 ? (page.linked ? page.sourceName : "Store") : "Download Management"
                detail: page.libraryLine
            }

            Column {
                width: parent.width
                spacing: Theme.dp(8)
                visible: page.tab === 1 && page.gamesDir !== ""

                Label {
                    width: parent.width
                    text: page.sources.folders.length > 0 ? page.sources.folders.join("\n") : page.gamesDir
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    color: Theme.textSecondary
                    font.pixelSize: Theme.sp(Theme.fontTiny)
                }

                TransferBar {
                    width: parent.width
                    fraction: page.onDisk + page.sources.freeSpace > 0 ? page.onDisk / (page.onDisk + page.sources.freeSpace) : 0
                    fill: Theme.textSecondary
                }

                Label {
                    width: parent.width
                    text: [page.onDisk > 0 ? Format.bytes(page.onDisk) + " used" : "", page.sources.freeSpace > 0 ? Format.bytes(page.sources.freeSpace) + " free" : ""].filter(Boolean).join(" · ")
                    color: Theme.textSecondary
                    font.pixelSize: Theme.sp(Theme.fontTiny)
                }
            }

            Kit.JobLine {
                id: jobLine

                width: parent.width
                height: said.height + Theme.dp(18)
                job: page.sources.job

                Label {
                    id: said
                    width: parent.width
                    text: jobLine.text
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    font.pixelSize: Theme.sp(Theme.fontTiny)
                }

                TransferBar {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    fraction: jobLine.fraction
                    fill: jobLine.job && jobLine.job.ok === false ? Theme.danger : Theme.text
                }
            }
        }
    }

    Level {
        shown: page.cardOpen
        away: Theme.dp(120)

        FocusScope {
            id: card
            objectName: "installScreen"
            opacity: page.shell.dialog.open ? 0 : 1
            anchors.fill: parent

            readonly property var game: page.cardEntry
            readonly property var libraryGame: page.libraryGameOf(game)
            readonly property var facts: {
                var g = game;
                if (!g)
                    return [];
                var out = [];
                var add = function (label, value) {
                    if (value !== "")
                        out.push({
                            label: label,
                            value: value
                        });
                };
                add("Download Size", !g.installed && g.download_size > 0 ? Format.bytes(g.download_size) : "");
                add("Size on Disk", g.disk_size > 0 ? Format.bytes(g.disk_size) : !g.installed && !g.download_size ? "Not known yet" : "");
                add("Free Space", !g.installed && page.sources.freeSpace > 0 ? Format.bytes(page.sources.freeSpace) : "");
                add("Install To", !g.installed ? page.gamesDir : "");
                add("Found In", g.dir);
                return out;
            }

            function scroll(d) {
                var next = Math.max(0, Math.min(body.contentHeight - body.height, body.contentY + d * Theme.dp(160)));
                if (next === body.contentY) {
                    Sound.play("edge");
                    return;
                }
                Sound.play("tick");
                body.contentY = next;
            }

            Keys.onPressed: function (event) {
                if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                    page.cardIndex = Sound.stepped(page.cardIndex, event.key === Qt.Key_Left ? -1 : 1, page.cardActions.length);
                } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
                    scroll(event.key === Qt.Key_Up ? -1 : 1);
                } else if (!event.isAutoRepeat && api.keys.isAccept(event)) {
                    var a = page.cardActions[Math.min(page.cardIndex, page.cardActions.length - 1)];
                    a ? page.perform(a.act, page.cardEntry, page.cardRow) : Sound.play("edge");
                } else
                    return;
                event.accepted = true;
            }

            Frame {
                id: frame

                icon: card.game && card.game.installed ? "pad" : "down"
                title: card.game && card.game.installed ? page.sourceName : "Install"
            }

            Flickable {
                id: body

                y: frame.contentTop + Theme.dp(2)
                width: parent.width
                height: frame.contentBottom - y
                contentWidth: width
                contentHeight: sheetBody.height + Theme.dp(60)
                interactive: false
                clip: true

                Behavior on contentY {
                    id: scrollEase
                    NumberAnimation {
                        duration: Theme.durSlide
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.slide
                    }
                }

                Column {
                    id: sheetBody

                    y: Theme.dp(30)
                    width: body.width
                    spacing: Theme.dp(18)

                    XIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Theme.dp(Theme.gameW)
                        height: Theme.dp(Theme.gameH)
                        kind: "pad"
                        picture: card.game ? card.game.banner || card.game.image : ""
                    }

                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width - Theme.dp(192)
                        text: card.game ? card.game.title : ""
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                        maximumLineCount: 2
                        font.pixelSize: Theme.sp(Theme.fontTitle)
                    }

                    Label {
                        x: Theme.dp(96)
                        width: parent.width - 2 * x
                        text: page.statusOf(card.game)
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                        color: card.game && (card.game.pending || card.game.busy) ? Theme.accent : Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontRow)
                    }

                    TransferBar {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Theme.dp(640)
                        visible: card.game !== null && (card.game.busy || card.game.partial)
                        fraction: page.fractionOf(card.game)
                    }

                    Column {
                        width: parent.width
                        spacing: Theme.dp(6)

                        Repeater {
                            model: card.facts

                            Item {
                                required property var modelData

                                width: sheetBody.width
                                height: fact.height

                                Label {
                                    width: sheetBody.width / 2 - Theme.dp(20)
                                    horizontalAlignment: Text.AlignRight
                                    text: parent.modelData.label
                                    color: Theme.textSecondary
                                    font.pixelSize: Theme.sp(Theme.fontBody)
                                }

                                Label {
                                    id: fact
                                    x: sheetBody.width / 2 + Theme.dp(18)
                                    width: parent.width - x - Theme.dp(96)
                                    text: parent.modelData.value
                                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                    maximumLineCount: 3
                                    font.pixelSize: Theme.sp(Theme.fontBody)
                                }
                            }
                        }
                    }

                    Label {
                        x: Theme.dp(360)
                        width: parent.width - 2 * x
                        visible: text !== ""
                        text: card.libraryGame ? (card.libraryGame.summary || card.libraryGame.description || "") : ""
                        wrapMode: Text.WordWrap
                        maximumLineCount: 8
                        lineHeight: 1.3
                        font.pixelSize: Theme.sp(Theme.fontDesc)
                    }
                }
            }

            Kit.Swipe {
                flickable: body
                ease: scrollEase
            }

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                y: frame.contentBottom + Theme.dp(34)
                visible: page.cardActions.length === 0
                text: "Nothing to do with this game from here."
                color: Theme.textMuted
                font.pixelSize: Theme.sp(Theme.fontRow)
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: frame.contentBottom + Theme.dp(24)
                spacing: Theme.dp(80)

                Repeater {
                    model: page.cardActions

                    Item {
                        id: choice

                        required property var modelData
                        required property int index
                        readonly property bool focused: card.activeFocus && index === Math.min(page.cardIndex, page.cardActions.length - 1)

                        width: Math.max(Theme.dp(160), word.implicitWidth + Theme.dp(20))
                        height: Math.max(Theme.dp(60), word.height + Theme.dp(18))

                        Loader {
                            anchors.fill: word
                            active: choice.focused && !Theme.software
                            sourceComponent: Glow {
                                source: word
                            }
                        }

                        Label {
                            id: word
                            anchors.centerIn: parent
                            text: choice.modelData.label
                            color: choice.focused ? Theme.text : Theme.textMuted
                            font.pixelSize: Theme.sp(Theme.fontTitle)
                        }

                        Rectangle {
                            anchors.top: word.bottom
                            anchors.topMargin: Theme.dp(4)
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: word.width
                            height: Theme.dp(3)
                            color: word.color
                            visible: choice.focused
                        }

                        Kit.Touch {
                            direct: true
                            onPicked: page.cardIndex = choice.index
                        }
                    }
                }
            }
        }
    }
}
