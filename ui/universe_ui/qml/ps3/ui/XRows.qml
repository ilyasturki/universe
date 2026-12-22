import QtQuick
import "../core"
import "../sound"
import "../../kit/Forms.js" as Forms

// A form's rows as a column of the cross: each value at the right of its row, its choices in the options panel.
XColumn {
    id: rows

    objectName: "settingsRows"

    property var model: []
    property var shell: null
    property bool cursorShown: activeFocus
    readonly property var currentRow: index >= 0 && index < model.length ? model[index] : null
    // The wrench or the glyph a row shows without one of its own.
    property string mark: "wrench"

    signal activatedRow(int index, var row)
    signal escapedDown

    anchorX: Theme.dp(565)
    restIcon: 22
    onIcon: 44
    titleGap: 60
    aboveY: Theme.dp(330)
    valueRight: width - Theme.dp(620)
    menuKeys: false
    empty: "Nothing here yet."

    function entryOf(r) {
        if (r.heading)
            return {
                heading: true,
                title: r.label
            };
        var file = r.icon !== undefined && r.icon !== null && String(r.icon).indexOf("/") >= 0;
        var detail = [r.detail || (r.addon !== undefined && r.secondary) || "", r.fix || ""].filter(function (t) {
            return t !== "";
        }).join("\n");
        return {
            title: r.label,
            desc: detail,
            value: r.type === "bool" ? (r.value ? "On" : "Off") : r.type === "radio" ? "" : String(r.display !== undefined ? r.display : ""),
            icon: r.type === "radio" ? (r.value === true ? "check" : "") : file ? "" : r.icon || rows.mark,
            picture: file ? r.icon : r.swatchImage || "",
            logo: file,
            dim: r.disabled === true,
            faded: r.dim === true
        };
    }

    entries: model.map(entryOf)

    function stops() {
        return model.map(function (r, i) {
            return i;
        }).filter(function (i) {
            return !model[i].heading;
        });
    }

    function reset() {
        var s = stops();
        jumpTo(s.length > 0 ? s[0] : 0);
    }

    // `lead`: a row that takes the cursor as it comes in, as a failure's retry. Any other swap keeps the cursor on its row.
    function swap(next, lead) {
        var has = function (list) {
            return list.some(function (r) {
                return r.key === lead;
            });
        };
        var at = has(next) && !has(model) ? lead : currentRow ? currentRow.key : "";
        model = next;
        var i = model.findIndex(function (r) {
            return !r.heading && r.key === at;
        });
        if (i >= 0)
            index = i;
    }

    // The cursor's row just went: the row above it takes the cursor, the first when there is none.
    function land() {
        var above = stops().filter(function (i) {
            return i < index;
        });
        if (above.length > 0)
            index = above[above.length - 1];
        else
            reset();
    }

    // Where a row's choices open: the options panel, at the right edge whatever the row.
    function anchorFor(i) {
        return null;
    }

    // `all` ({ apply, label }), on a game's row that reaches other games: △ in the choices gives the value to all of them.
    function edit(row, apply, all) {
        Forms.edit(shell, row, apply, all, {
            at: null
        });
    }

    onModelChanged: {
        var row = model[index];
        if (model.length > 0 && (!row || row.heading))
            land();
    }

    onActivated: (i, entry) => {
        var r = model[i];
        if (!r || r.heading || r.type === "info" || r.type === "static" || r.disabled) {
            Sound.play("edge");
            return;
        }
        if (r.type !== "bool") {
            activatedRow(i, r);
            return;
        }
        Sound.play("ok");
        shell.pick({
            title: r.label,
            choices: ["On", "Off"],
            index: r.value ? 0 : 1
        }, function (k) {
            if (k >= 0 && (k === 0) !== (r.value === true))
                rows.activatedRow(i, r);
        });
    }
    onEscapedRight: Sound.play("edge")
}
