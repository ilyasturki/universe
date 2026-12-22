import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "../../kit" as Kit

// One slot's choices as a column of the cross, the picked one whole at the right.
Kit.ArtworkSlotPage {
    id: page

    grid: column
    property alias cellIndex: column.index
    usesFromOptions: true

    readonly property bool whole: aspect < 1.5 || slot === "logo"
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
            label: cell === null ? "Enter" : cell.kind === "now" ? "Shown" : cell.kind === "under" ? "Back to Default" : cell.kind === "more" ? "Load More" : cell.kind === "key" ? "Add a Key" : "Use This",
            dim: cell === null || cell.kind === "now"
        }
    ]

    Trail {
        icon: "camera"
        picture: page.game ? Entries.picture(page.game) : ""
    }

    XColumn {
        id: column

        width: preview.x - Theme.dp(40)
        height: parent.height
        focus: true
        anchorX: Theme.dp(600)
        titleGap: 166
        aboveY: Theme.dp(330)
        stepY: Theme.rowStep(Theme.gameStep)
        titleRight: width
        valueRight: width
        menuKeys: false
        entries: page.cells.map(function (c) {
            var action = c.kind === "more" || c.kind === "key";
            var now = c.kind === "now";
            return {
                key: c.kind + (c.pick || ""),
                icon: action ? "plus" : "camera",
                picture: c.url,
                wide: !action,
                logo: page.whole,
                title: c.caption,
                value: now ? (page.picked ? "Your pick" : "Shown") : "",
                faded: c.kind === "under"
            };
        })

        onActivated: page.activate()
        onEscapedLeft: page.closeRequested()
        onEscapedRight: page.shell.play("edge")

        Keys.onPressed: function (event) {
            if (event.isAutoRepeat || !(api.keys.isFilters(event) || api.keys.isMenu(event)))
                return;
            event.accepted = true;
            page.options();
        }
    }

    ArtPreview {
        id: preview
        picture: page.cell ? page.cell.url : ""
    }

    TrailCaption {
        title: page.current ? page.current.label : "Artwork"
        detail: [page.game ? page.game.title : "", page.found !== "" ? page.found : page.cells.length <= 1 && !page.form.candidatesBusy ? "Nothing else for this slot." : ""].filter(Boolean).join("\n")
    }
}
