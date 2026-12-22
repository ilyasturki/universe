import QtQuick
import "Details.js" as Details
import "Forms.js" as Forms

// One game's own settings: its cards, then the modules'.
FormColumns {
    id: page

    objectName: "gameSettingsPage"

    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    // The look's own sentences under its rows, by key.
    property var ownDetails: ({})

    form: api.screens.gameSettings

    function family(card) {
        return card.caps === true ? 0 : 1;
    }

    function load() {
        if (args && args.gameId)
            form.load(args.gameId);
    }

    function row(i) {
        var src = form.rows[i], r = Details.withDetail(src, src.module, ownDetails);
        r.form = i;
        return r;
    }

    function activate(index, row) {
        if (row.type === "bool") {
            toggleRow(row);
        } else if (row.map === true) {
            shell.play("ok");
            Forms.addEntry(shell, row, function (name, value) {
                form.setMapEntry(row.form, name, value);
            }, Forms.allGames(row, function (name, value) {
                form.setMapEntryAll(row.form, name, value);
            }, shell.titled));
        } else {
            rows.edit(row, function (value) {
                form.setValue(row.form, value);
            }, Forms.allGames(row, function (value) {
                form.setValueAll(row.form, value);
            }, shell.titled));
        }
    }

    // What X and Y do, a switch flipped for all the games it reaches, the game's own value made every game's.
    function optionItems() {
        var row = pickedRow;
        var titled = shell !== null && shell.titled;
        var all = Forms.allGames(row, null, titled);
        var every = !all ? "" : titled ? all.label : all.label.charAt(0).toLowerCase() + all.label.slice(1);
        var items = [];
        if (canReset)
            items.push({
                label: titled ? (row.entry ? "Remove This Entry" : "Reset to Default") : row.entry ? "Remove" : "Reset",
                glyph: "refresh",
                act: "reset"
            });
        if (all && row.type === "bool")
            items.push({
                label: (titled ? (row.value ? "Turn Off for " : "Turn On for ") : row.value ? "Turn off for " : "Turn on for ") + every,
                glyph: "globe",
                act: "flipAll"
            });
        if (all && form.promotable(row))
            items.push({
                label: "Apply to " + every,
                glyph: "globe",
                act: "promote"
            });
        if (form.hasAdvanced)
            items.push({
                label: (form.showAdvanced ? "Hide " : "Show ") + (titled ? "Advanced Settings" : "advanced"),
                glyph: "sliders",
                act: "advanced"
            });
        return items;
    }

    function options() {
        var items = optionItems();
        if (items.length === 0) {
            shell.play("edge");
            return;
        }
        var row = pickedRow;
        shell.play("ok");
        shell.menu(game ? game.title : "Game Settings", items, function (act) {
            if (act === "reset")
                page.resetRow();
            else if (act === "flipAll")
                shell.play(form.toggleAll(row.form) ? "select" : "edge");
            else if (act === "promote")
                shell.play(form.promote(row.form) ? "select" : "edge");
            else if (act === "advanced")
                page.toggleAdvanced();
        });
    }

    function pageKey(event) {
        if (!api.keys.isMenu(event))
            return false;
        options();
        return true;
    }
}
