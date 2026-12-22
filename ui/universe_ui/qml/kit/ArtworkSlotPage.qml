import QtQuick
import "Artwork.js" as Artwork

// One slot's choices: what shows now, the default under a pick of yours, then the stores' and catalogues' candidates; A uses
// one. The look draws `cells` in `grid`, which has an `index`.
FocusScope {
    id: page

    objectName: "artworkSlotPage"

    required property Item grid
    // The options open on what A does.
    property bool usesFromOptions: false

    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property string slot: args && args.slot ? args.slot : ""
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var form: api.screens.artwork
    readonly property var current: {
        var slots = form.slots;
        return slots.find(function (s) {
            return s.slot === page.slot;
        }) || null;
    }
    readonly property real aspect: current ? current.aspect : 1
    readonly property bool picked: current !== null && current.hasOverride
    readonly property bool underShown: picked && current.hasDefault
    readonly property var candidates: form.candidatesSlot === slot ? form.candidates : []
    readonly property string found: form.candidatesBusy && candidates.length === 0 ? "Fetching…" : candidates.length === 0 ? "" : candidates.length + (form.more ? "+" : "") + " to pick from" + (form.entryDiffers ? " · " + form.catalogue + " has it as " + form.entry : "")

    readonly property var cells: {
        if (!current)
            return [];
        var out = [
            {
                kind: "now",
                url: current.url,
                caption: "Currently shown"
            }
        ];
        if (underShown)
            out.push({
                kind: "under",
                url: current.defaultUrl,
                caption: "Default under it"
            });
        for (var i = 0; i < candidates.length; i++)
            out.push({
                kind: "candidate",
                url: candidates[i].thumb,
                pick: candidates[i].url,
                caption: candidates[i].votes > 0 ? "▲ " + candidates[i].votes : candidates[i].providerLabel
            });
        if (form.more)
            out.push({
                kind: "more",
                url: "",
                caption: form.candidatesBusy ? "…" : "More"
            });
        if (!form.sgdbKey)
            out.push({
                kind: "key",
                url: "",
                caption: "Add a SteamGridDB key for more art"
            });
        return out;
    }
    readonly property var cell: grid.index < cells.length ? cells[grid.index] : null

    readonly property var hints: [
        {
            glyph: "Start",
            label: "Options"
        },
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: cell === null ? "OK" : cell.kind === "now" ? "Shown" : cell.kind === "under" ? "Back to default" : cell.kind === "more" ? "Load more" : cell.kind === "key" ? "Add a key" : "Use this",
            dim: cell === null || cell.kind === "now"
        }
    ]

    // The "under" cell comes and goes at index 1: the ring stays on the same candidate.
    onUnderShownChanged: grid.index = Math.max(0, grid.index + (underShown ? 1 : -1))

    // args.slot itself: the derived `slot` may not have caught up when the handler runs.
    onArgsChanged: {
        if (args && args.slot)
            form.loadCandidates(args.slot);
    }

    function activate() {
        if (!cell || cell.kind === "now") {
            shell.play("edge");
            return;
        }
        shell.play("ok");
        if (cell.kind === "under")
            form.removeOverride(slot);
        else if (cell.kind === "more")
            form.moreCandidates();
        else if (cell.kind === "key")
            Artwork.addKey(shell, form);
        else
            form.apply(slot, cell.pick);
    }

    function options() {
        if (!current) {
            shell.play("edge");
            return;
        }
        shell.play("ok");
        var label = current.label.toLowerCase();
        var items = [];
        if (usesFromOptions && cell && cell.kind !== "now")
            items.push({
                label: shell.cased(cell.kind === "under" ? "Back to Default" : cell.kind === "more" ? "Load More" : cell.kind === "key" ? "Add a Key" : "Use This"),
                glyph: "check",
                act: "activate"
            });
        if (picked)
            items.push({
                label: shell.cased("Back to Default"),
                glyph: "refresh",
                act: "default"
            });
        items.push({
            label: shell.cased("Fetch Missing Art"),
            glyph: "download",
            act: "fetch"
        }, {
            label: shell.cased("Wrong Game?"),
            glyph: "search",
            act: "search"
        }, {
            label: shell.cased("Use a File for the ") + label + "…",
            glyph: "file",
            act: "file"
        });
        shell.menu(current.label, items, function (act) {
            if (act === "activate")
                page.activate();
            else if (act === "default")
                form.removeOverride(page.slot);
            else if (act === "fetch")
                form.refresh();
            else if (act === "search")
                Artwork.search(shell, form);
            else if (act === "file")
                shell.browse({
                    title: "Use a file for the " + label,
                    path: "",
                    files: true
                }, function (path) {
                    if (path)
                        form.useFile(page.slot, path);
                });
        });
    }
}
