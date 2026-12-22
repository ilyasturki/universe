import QtQuick
import "Details.js" as Details
import "Forms.js" as Forms

// A runner's, a module's or a source's settings. The look draws the two columns, `info`'s name, meta, warning and description,
// and the sign-in card of a source.
FormColumns {
    id: page

    objectName: "formPage"

    readonly property bool runner: args.runner !== undefined
    readonly property bool source: args.source !== undefined
    // The add-ons to browse (`args.addons`, the kind to open on) and one add-on's own page (`args.addon`).
    readonly property bool store: args.addons !== undefined
    readonly property bool addon: args.addon !== undefined
    readonly property var info: form.info
    // What an add-on's page hands its `LoginCard`.
    readonly property var link: addon && info.name !== undefined ? {
        url: info.link || "",
        picture: info.picture || ""
    } : null
    readonly property var login: api.screens.login
    readonly property string kind: runner ? "Runner" : source ? "Source" : store ? "Get more" : addon ? "Add-on" : "Module"

    form: runner ? api.screens.runner : source ? api.screens.source : store ? api.screens.store : addon ? api.screens.addon : api.screens.module
    resets: runner
    backCloses: addon

    Binding {
        target: page.rows
        when: page.rows.wholeRows !== undefined
        property: "wholeRows"
        value: page.addon
    }

    // `info`'s meta and warning on one line, for a StyledText.
    function metaLine(danger) {
        return Details.metaLine(info, danger);
    }

    Component.onDestruction: {
        if (page.runner)
            api.screens.runner.load("");
        else if (page.store || page.addon)
            page.form.close();
        else if (page.kind === "Module")
            api.screens.module.leave();
    }

    // Read off `args`: the bindings above are still the page's previous ones while its arguments change.
    function load() {
        if (args.addons !== undefined)
            api.screens.store.load(args.addons);
        else
            (args.runner ? api.screens.runner : args.source ? api.screens.source : args.addon ? api.screens.addon : api.screens.module).load(args.runner || args.source || args.addon || args.module);
    }

    function firstSection() {
        return args.addons !== undefined ? api.screens.store.section(args.addons) : 0;
    }

    function opensRows() {
        return args.addons !== undefined || args.addon !== undefined;
    }

    function addonAct(row) {
        var addons = api.screens.addons;
        var ask = addons.confirm(row.addon, row["do"]);
        if (!ask) {
            shell.play(addons.act(row.addon, row["do"]) ? "ok" : "edge");
            return;
        }
        shell.dialogAsk({
            message: ask.message,
            detail: ask.detail,
            buttons: [ask.no, ask.yes],
            index: 0,
            danger: ask.danger === true ? 1 : -1
        }, function (i) {
            if (i === 1)
                shell.play(addons.act(row.addon, row["do"]) ? "ok" : "edge");
        });
    }

    function row(i) {
        var src = form.rows[i];
        var r = Object.assign({}, runner ? src : Details.withDetail(src, src.module), {
            form: i
        });
        if (runner && src.key === "exe")
            r.detail = "";
        else if (src.key === "component")
            r.display = src.tag && src.tag !== "Updated" ? src.tag : src.display;
        else if (src.key === "game")
            r.icon = src.image, r.iconSlot = true;
        else if (src.key === "enabled")
            r.detail = info.warning ? "Cannot be enabled: " + info.warning.replace(/^unavailable:?\s*/, "") : Details.enabledSentence(info.name, info.source === true);
        else if (src.key === "logged_in") {
            r.display = src.detail;
            r.detail = "";
        } else if (src.key === "link")
            r.display = login.source === args.source && login.url ? "Ready" : "";
        return r;
    }

    function gameMenu(row) {
        var items = [], gameId = row.gameId, title = row.label;
        if (api.allGames.byId(gameId))
            items.push({
                label: "Game Settings",
                glyph: "sliders",
                act: "settings"
            });
        if (row.installed && !api.universe.isPlaying(gameId))
            items.push({
                label: "Uninstall…",
                glyph: "trash",
                act: "uninstall"
            });
        items.push({
            label: shell.titled ? "Remove from Library…" : "Remove from library…",
            glyph: "eye-off",
            act: "remove",
            gap: items.length > 0
        });
        shell.menu(title, items, function (a) {
            if (a === "settings") {
                shell.play("ok");
                shell.push("pages/GameSettingsPage.qml", {
                    gameId: gameId
                });
            } else if (a === "uninstall") {
                var via = api.universe.uninstallVia(gameId);
                shell.dialogAsk({
                    message: "Uninstall " + title + "?",
                    detail: (via ? via + " removes the files" : "The install folder goes to the trash") + "; the hours and the journal stay.",
                    buttons: ["Cancel", "Uninstall"],
                    danger: 1
                }, function (k) {
                    if (k === 1)
                        form.uninstall(gameId);
                });
            } else if (a === "remove") {
                shell.dialogAsk({
                    message: "Remove " + title + " from the library?",
                    detail: "The entry is archived; the files are left where they are.",
                    buttons: ["Cancel", "Remove"],
                    danger: 1
                }, function (k) {
                    if (k === 1)
                        form.remove(gameId);
                });
            }
        });
    }

    function activate(index, row) {
        if (row.addon !== undefined && row["do"] !== undefined) {
            addonAct(row);
        } else if (row.addon !== undefined) {
            shell.play("ok");
            shell.push("pages/FormPage.qml", {
                addon: row.addon
            });
        } else if (row.key === "retry") {
            shell.play("ok");
            form.retry();
        } else if (row.map === true) {
            shell.play("ok");
            Forms.addEntry(shell, row, function (name, value) {
                form.setMapEntry(row.form, name, value);
            });
        } else if (row.type === "bool") {
            toggleRow(row);
        } else if (row.verb === true && kind === "Module") {
            shell.play(form.press(row.form) ? "ok" : "edge");
        } else if (row.key === "link" && source) {
            shell.play("ok");
            login.begin(args.source);
        } else if (row.key === "code" && source) {
            shell.prompt({
                title: row.prompt,
                value: ""
            }, function (value) {
                if (value !== null && value !== "")
                    login.submit(value);
            });
        } else if (row.key === "game") {
            shell.play("ok");
            gameMenu(row);
        } else if (row.key === "component") {
            shell.componentOptions(row.component, row.label);
        } else if (row.key === "add_file") {
            shell.play("ok");
            shell.browse({
                title: "Game file for " + info.name,
                path: "",
                files: true
            }, function (path) {
                if (path === null || !form.setValue(row.form, path))
                    return;
                shell.prompt({
                    title: "Title of the game",
                    value: form.pendingTitle()
                }, function (title) {
                    if (title !== null)
                        shell.play(form.addGame(title) !== "" ? "ok" : "edge");
                });
            });
        } else {
            rows.edit(row, function (value) {
                form.setValue(row.form, value);
            });
        }
    }

    Connections {
        target: page.login
        function onFinished(ok, text) {
            page.shell.showToast(text);
        }
    }
}
