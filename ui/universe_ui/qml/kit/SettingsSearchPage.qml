import QtQuick
import "Typed.js" as Typed

// Settings › Search: `content`, the ranked hits, in `rows`, and the keyboard, `panel`, while typing; a hit opens its page.
FocusScope {
    id: page

    objectName: "settingsSearchPage"

    required property Item panel
    required property Item rows

    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var search: api.screens.search
    property bool typing: true
    // What Start goes to: a page that lists more than the settings counts its own.
    property int hits: search.count
    readonly property bool blank: search.query.trim() === ""
    readonly property string placeholder: search.ready ? "Search every setting" : "Indexing…"
    readonly property string counted: search.count === 0 ? "No match" : search.count === 1 ? "1 hit" : search.count + " hits"
    // In the hits' place while there are none.
    readonly property string about: blank ? "Every page, every runner, module and game: by name, by what a setting does, by its value. A game's title narrows to it." : search.count === 0 ? "Nothing matches that." : ""

    readonly property var hints: typing && api.keys.mode === "keyboard" ? (search.count > 0 ? [
            {
                glyph: "A",
                label: "Hits"
            }
        ] : []).concat([
        {
            glyph: "B",
            label: "Back"
        }
    ]) : typing ? [
        {
            glyph: "Y",
            label: "Space"
        },
        {
            glyph: "X",
            label: "Clear"
        },
        {
            glyph: "B",
            label: "Delete"
        },
        {
            glyph: "A",
            label: "Type"
        }
    ].concat(hits > 0 ? [
        {
            glyph: "Start",
            label: "Hits"
        }
    ] : []) : [
        {
            glyph: "B",
            label: "Type"
        },
        {
            glyph: "A",
            label: rows.currentRow && rows.currentRow.kind === "gamekey" ? (rows.currentRow.expanded ? "Collapse" : "Expand") : "Open"
        }
    ]

    readonly property var content: search.results.map(function (r) {
        var out = Object.assign({}, r);
        // The value on the right, the description under; a game's row keeps its art.
        out.icon = r.image || (r.kind === "section" ? "settings" : "");
        out.iconSlot = r.kind === "gamerow" || r.kind === "game";
        if (r.advanced)
            out.detail = "Advanced" + (r.detail ? " · " + r.detail : "");
        return out;
    })

    function toRows() {
        if (hits === 0) {
            shell.play("edge");
            return;
        }
        shell.play("ok");
        typing = false;
        rows.forceActiveFocus();
    }

    function toKeys() {
        shell.play("back");
        typing = true;
        panel.forceActiveFocus();
    }

    function activate(index, row) {
        if (row.kind === "gamekey") {
            shell.play("select");
            search.expand(index);
            return;
        }
        shell.play("ok");
        open(row.target);
    }

    // The hit's page: a runner's, a module's, a source's or a game's over this one; a section of the settings page under it.
    function open(target) {
        if (["runner", "module", "source"].indexOf(target.page) >= 0) {
            var form = {
                key: target.key
            };
            form[target.page] = target.id;
            shell.push("pages/FormPage.qml", form);
        } else if (target.page === "game")
            shell.push("pages/GameSettingsPage.qml", {
                gameId: target.id,
                key: target.key,
                settingModule: target.module
            });
        else if (target.page === "controller" && target.key)
            shell.push("pages/ControllersPage.qml", {
                key: target.key
            });
        else {
            // This page goes with the pop: the shell is held, not read from it, when the settings page lands.
            // Opened from elsewhere than Settings (the home's search), Settings comes up to take the hit.
            var held = shell;
            held.pop();
            Qt.callLater(function () {
                if (held.topPage && held.topPage.land) {
                    held.topPage.land(target);
                    return;
                }
                held.push("pages/SettingsPage.qml", {});
                Qt.callLater(function () {
                    if (held.topPage && held.topPage.land)
                        held.topPage.land(target);
                });
            });
        }
    }

    onActiveFocusChanged: {
        if (!activeFocus)
            return;
        // Back from a hit's page: the values may have changed.
        search.load();
        (typing ? panel : rows).forceActiveFocus();
    }

    Component.onCompleted: {
        panel.built = true;
        panel.reset();
        search.load();
    }

    Connections {
        target: page.search
        function onQueryChanged() {
            page.rows.index = 0;
        }
    }

    // The keyboard's own keys.
    function panelKey(event) {
        var typed = Typed.by(event, api.keys.mode, "");
        event.accepted = typed !== "";
        if (typed === "put" || typed === "back") {
            shell.play("type");
            search.query = typed === "put" ? search.query + event.text : search.query.slice(0, -1);
        } else if (typed === "done")
            toRows();
        else if (typed === "cancel") {
            shell.play("back");
            shell.pop();
        }
        if (typed !== "" || event.isAutoRepeat)
            return;
        event.accepted = true;
        if (api.keys.isAccept(event))
            panel.press();
        else if (api.keys.isCancel(event)) {
            if (search.query === "") {
                shell.play("back");
                shell.pop();
            } else {
                shell.play("type");
                search.query = search.query.slice(0, -1);
            }
        } else if (api.keys.isDetails(event)) {
            shell.play("type");
            search.query = "";
        } else if (api.keys.isFilters(event)) {
            shell.play("type");
            search.query += " ";
        } else if (api.keys.isMenu(event))
            toRows();
        else
            event.accepted = false;
    }

    function rowsKey(event) {
        if (event.isAutoRepeat || !api.keys.isCancel(event))
            return;
        event.accepted = true;
        toKeys();
    }
}
