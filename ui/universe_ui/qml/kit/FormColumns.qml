import QtQuick
import "Forms.js" as Forms

// A settings form on two columns, its cards at the left (`list`), the rows of the one picked at the right (`rows`): what
// FormPage and GameSettingsPage share. The look draws both columns.
FocusScope {
    id: page

    required property Item list
    required property Item rows
    required property var form
    // X puts a row back to its default.
    property bool resets: true

    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    // The form's cards as sections; Advanced (Y) only adds rows inside them, each folded card under a heading of its own.
    readonly property var groups: form.groups
    readonly property var sections: groups.map(function (g) {
        return {
            label: g.title,
            detail: g.meta || "",
            group: page.family(g),
            changed: g.changed === true
        };
    })
    property int section: 0
    // Off for a look whose hints give LT and RT nothing to do.
    property bool paged: true
    property string zone: "list"
    readonly property var currentRow: rows.currentRow
    readonly property var pickedRow: zone === "rows" && currentRow !== null && !currentRow.heading ? currentRow : null
    readonly property bool canReset: resets && pickedRow !== null && form.resettable(pickedRow)

    readonly property var hints: {
        var row = pickedRow;
        var out = [];
        if (form.hasAdvanced)
            out.push({
                glyph: "Y",
                label: form.showAdvanced ? "Hide advanced" : "Show advanced"
            });
        if (resets && row)
            out.push({
                glyph: "X",
                label: row.entry ? "Remove" : "Reset",
                dim: !form.resettable(row)
            });
        return out.concat(row ? moreHints() : [], [
            {
                glyph: "B",
                label: "Back"
            },
            {
                glyph: "A",
                label: !row || row.disabled || row.type === "info" ? "OK" : row.type === "bool" ? "Toggle" : row.type === "action" ? "Select" : "Change"
            }
        ]);
    }

    // The number of the block a card's section goes in.
    function family(card) {
        return 0;
    }
    function moreHints() {
        return [];
    }
    function load() {
    }
    function row(i) {
        return Object.assign({}, form.rows[i], {
            form: i
        });
    }
    function activate(index, row) {
    }
    // A key the form's own do not take: whether it was one of the page's.
    function pageKey(event) {
        return false;
    }
    // The section the page opens on, and whether the cursor starts on its rows.
    function firstSection() {
        return 0;
    }
    function opensRows() {
        return false;
    }
    // B on the rows leaves the page instead of going back to a one-section list.
    property bool backCloses: false

    // `args.key` lands the cursor on that row, Advanced turned on if it sits behind it; a source's rows come back from a thread.
    property string landKey: ""
    property string landModule: ""

    onArgsChanged: {
        landKey = args && args.key ? args.key : "";
        landModule = args && args.settingModule ? args.settingModule : "";
        section = firstSection();
        list.index = section;
        zone = opensRows() ? "rows" : "list";
        load();
        Qt.callLater(landNow);
    }

    function landNow() {
        if (landKey === "")
            return;
        var i = form.reveal(landKey, landModule);
        if (i < 0)
            return;
        landKey = "";
        var k = form.groups.findIndex(function (g) {
            return g.rows.indexOf(i) >= 0;
        });
        section = k >= 0 ? k : 0;
        list.index = section;
        toRows();
        Qt.callLater(function () {
            var at = Forms.rowOf(content, i);
            if (at >= 0)
                rows.index = at;
        });
    }

    readonly property var content: {
        var g = groups[section];
        if (!g)
            return [];
        return Forms.grouped([Object.assign({}, g, {
                title: ""
            })], form.rows, function (src, i) {
            return page.row(i);
        });
    }

    onSectionChanged: Qt.callLater(rows.reset)

    function toRows() {
        zone = "rows";
        rows.forceActiveFocus();
    }
    function toList() {
        zone = "list";
        list.forceActiveFocus();
    }

    // A row's own value goes back to what it stands on; a variable goes out of its map.
    function resetRow() {
        shell.play(canReset && form.reset(pickedRow.form) ? "select" : "edge");
    }

    function toggleAdvanced() {
        if (!form.hasAdvanced) {
            shell.play("edge");
            return;
        }
        shell.play("select");
        form.showAdvanced = !form.showAdvanced;
    }

    function toggleRow(row) {
        shell.play(row.value ? "deselect" : "select");
        form.toggle(row.form);
    }

    function stepSection(d) {
        var next = Math.max(0, Math.min(sections.length - 1, section + d));
        if (next === section) {
            shell.play("edge");
            return;
        }
        shell.play("tick");
        section = next;
        list.index = next;
    }

    Connections {
        target: page.form
        ignoreUnknownSignals: true
        function onMessage(text) {
            page.shell.showToast(text);
        }
        function onRowsChanged() {
            page.landNow();
        }
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        event.accepted = true;
        if (api.keys.isCancel(event) && page.zone === "rows" && !page.backCloses) {
            page.shell.play("back");
            page.toList();
        } else if (api.keys.isFilters(event))
            page.toggleAdvanced();
        else if (api.keys.isDetails(event) && page.resets)
            page.resetRow();
        else if (page.paged && (api.keys.isPageUp(event) || api.keys.isPageDown(event)))
            page.stepSection(api.keys.isPageUp(event) ? -1 : 1);
        else
            event.accepted = page.pageKey(event);
    }
}
