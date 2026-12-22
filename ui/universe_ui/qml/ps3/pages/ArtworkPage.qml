import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "../../kit/Artwork.js" as Artwork

// A game's artwork as a column of the cross: one item per slot with what shows there now and where it came from.
FocusScope {
    id: page

    objectName: "artworkPage"
    property var shell: null
    property var args: ({})
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var form: api.screens.artwork
    readonly property var slots: form.slots
    property alias index: column.index
    readonly property var current: index >= 0 && index < slots.length ? slots[index] : null
    readonly property string currentSlot: current ? current.slot : ""

    readonly property var hints: [
        {
            glyph: "Y",
            label: "Options"
        },
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "Open",
            dim: current === null
        }
    ]

    signal closeRequested

    focus: true

    onArgsChanged: {
        if (args && args.gameId)
            form.load(args.gameId);
    }
    Component.onDestruction: form.unload()

    Connections {
        target: page.form
        function onMessage(text) {
            page.shell.showToast(text);
        }
    }

    function open() {
        if (!current) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        shell.push("pages/ArtworkSlotPage.qml", {
            gameId: args.gameId,
            slot: current.slot
        });
    }

    function options() {
        if (!current) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        var slot = current.slot, label = current.label.toLowerCase();
        var items = [
            {
                label: "Open " + current.label,
                act: "open"
            },
            {
                label: "Fetch Missing Art",
                act: "fetch"
            },
            {
                label: "Wrong Game?",
                act: "search"
            },
            {
                label: "Use a File for the " + label + "…",
                act: "file"
            }
        ];
        shell.menu(current.label, items, function (act) {
            if (act === "open")
                page.open();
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
                        form.useFile(slot, path);
                });
        });
    }

    Trail {
        icon: "camera"
        picture: page.game ? Entries.picture(page.game) : ""
    }

    XColumn {
        id: column

        width: preview.x - Theme.dp(40)
        height: parent.height
        focus: true
        anchorX: Theme.dp(Math.min(600, 600 - (1920 - page.width / Theme.vscale) / 2))
        titleGap: 166
        aboveY: Theme.dp(330)
        stepY: Theme.rowStep(Theme.gameStep)
        titleRight: width
        valueRight: width
        menuKeys: false
        entries: page.slots.map(function (s) {
            return {
                key: s.slot,
                icon: "camera",
                picture: s.url,
                wide: true,
                logo: s.slot === "box_front" || s.slot === "square" || s.slot === "logo",
                title: s.label,
                desc: [s.use, s.kindLabel].filter(Boolean).join(" · "),
                value: s.kindLabel,
                faded: s.kind === "missing"
            };
        })

        onActivated: page.open()
        onEscapedLeft: page.closeRequested()
        onEscapedRight: page.open()

        Keys.onPressed: function (event) {
            if (event.isAutoRepeat || !(api.keys.isFilters(event) || api.keys.isMenu(event)))
                return;
            event.accepted = true;
            page.options();
        }
    }

    ArtPreview {
        id: preview
        picture: page.current ? page.current.url : ""
    }

    TrailCaption {
        title: page.game ? page.game.title : ""
        detail: ["Artwork", page.form.entryDiffers ? "On " + page.form.catalogue + " as " + page.form.entry : ""].filter(Boolean).join("\n")
    }
}
