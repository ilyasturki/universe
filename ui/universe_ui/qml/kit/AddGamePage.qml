import QtQuick
import "Forms.js" as Forms

// Add a game: a file on this machine, a store, or what Lutris already has. The look draws `content` in `rows`.
FocusScope {
    id: page

    objectName: "addGamePage"

    required property Item rows

    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var form: api.screens.add
    readonly property var currentRow: rows.currentRow
    readonly property var content: Forms.grouped(form.groups, form.rows, function (src, i) {
        return Object.assign({}, src, {
            form: i
        });
    })

    Component.onCompleted: form.load()

    onArgsChanged: if (args.start)
        Qt.callLater(page.begin, args.start)

    // The first setup's choices come here: a file to pick, or the stores to choose among.
    function begin(start) {
        var i = content.findIndex(function (r) {
            return r.key === (start === "file" ? "pick_file" : "store");
        });
        if (i < 0)
            return;
        land(i);
        if (start === "file")
            activate(i, content[i]);
    }
    // The cursor on row `i` of `content`.
    function land(i) {
        rows.index = i;
    }

    function activate(index, row) {
        if (form.busy) {
            shell.play("edge");
        } else if (row.key === "pick_file") {
            shell.play("ok");
            shell.browse({
                title: "Game file",
                path: "",
                files: true
            }, function (path) {
                if (path !== null && form.setFile(path))
                    pickRunner();
            });
        } else if (row.key === "store") {
            shell.play("ok");
            if (row.available && row.loggedIn) {
                api.screens.sources.pick(row.source);
                shell.push("pages/InstallPage.qml", {});
            } else
                shell.push("pages/FormPage.qml", {
                    source: row.source
                });
        } else if (row.key === "lutris") {
            importLutris();
        } else if (row.key === "bring_back") {
            shell.play("ok");
            form.bringBack(row.game);
        }
    }

    function pickRunner() {
        var choices = form.runnerChoices;
        if (choices.length === 0) {
            form.cancel();
            shell.play("edge");
            shell.showToast("No runner set up: add one under " + shell.settingsName + " › Emulators & Proton");
            return;
        }
        shell.pick({
            title: "Runner",
            choices: choices,
            index: form.runnerIndex
        }, function (i) {
            if (i < 0) {
                form.cancel();
                return;
            }
            form.pickRunner(i);
            shell.prompt({
                title: "Title of the game",
                value: form.pendingTitle()
            }, function (title) {
                if (title === null)
                    form.cancel();
                else
                    shell.play(form.addGame(title) !== "" ? "ok" : "edge");
            });
        });
    }

    function importLutris() {
        if (form.lutrisError !== "") {
            shell.play("edge");
            shell.showToast("Lutris was not found: " + form.lutrisError);
            return;
        }
        if (!form.lutris) {
            shell.play("ok");
            form.previewLutris();
            return;
        }
        var n = form.lutris.imported.length;
        if (n === 0) {
            shell.play("edge");
            shell.showToast("Nothing new in Lutris");
            return;
        }
        shell.dialogAsk({
            message: "Import " + n + (n === 1 ? " game" : " games") + " from Lutris?",
            detail: "Their hours and artwork come along. Games already in the library are left as they are.",
            buttons: ["Cancel", "Import"]
        }, function (k) {
            if (k === 1)
                form.importLutris();
        });
    }

    Connections {
        target: page.form
        // A preview that just came back answers the press that asked for it.
        function onLutrisChanged() {
            if (page.form.lutris && !page.form.busy && page.currentRow && page.currentRow.key === "lutris" && page.rows.activeFocus)
                page.importLutris();
        }
    }
}
