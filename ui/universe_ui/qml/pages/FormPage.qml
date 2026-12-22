import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../kit/Details.js" as Details

FocusScope {
    id: page

    objectName: "formPage"
    focus: true

    // { runner } | { module } | { source } | { updates }: one runner's, one module's or one source's settings (a game's is
    // GameSettingsPage), or the games with an update; { addons: kind } the add-ons to browse, { addon: id } one's own page;
    // `key` (and a module setting's `settingModule`) lands the cursor on that row, Advanced turned on if it sits behind it;
    // `returnGame` on the row of that game, back from its settings.
    property var args: ({})
    readonly property string runner: args.runner || ""
    readonly property string module: args.module || ""
    readonly property string source: args.source || ""
    readonly property bool updates: args.updates === true
    readonly property bool store: args.addons !== undefined
    readonly property string addon: args.addon || ""
    readonly property var form: formOf(args)
    readonly property var info: form.info === undefined ? null : form.info
    readonly property var login: api.screens.login
    property string landKey: ""
    property string landModule: ""

    function formOf(a) {
        return a.runner ? api.screens.runner : a.source ? api.screens.source : a.updates ? api.screens.updates : a.addons !== undefined ? api.screens.store : a.addon ? api.screens.addon : api.screens.module;
    }

    signal closeRequested
    signal settingsRequested(var game)
    signal message(string text)
    signal addonRequested(string id)

    // One sidebar entry per card; Advanced only adds rows inside them.
    readonly property var groups: form.groups
    readonly property var sections: groups.map(function (g) {
        return {
            name: g.title,
            icon: page.icons[g.title] || "sliders",
            changed: g.changed === true
        };
    })
    readonly property var icons: ({
            "Runner": "play",
            "Builds": "download",
            "Options": "sliders",
            "Games": "library",
            "Settings": "sliders",
            "Sign-in": "user",
            "Asking": "ask",
            "Updates available": "download",
            "Can't tell": "info",
            "Features": "sliders",
            "Stores": "download",
            "Looks": "eye",
            "All add-ons": "library"
        })

    readonly property var row: body.currentRow
    readonly property bool inRows: body.inRows
    readonly property string rowAction: row && row.entry ? "Remove" : "Reset"
    readonly property bool canReset: inRows && row !== null && form.resettable(row)

    readonly property var hints: editor.open ? editor.hints : menu.open ? menu.hints : dialog.open ? dialog.hints : [
        {
            glyph: "A",
            label: !inRows ? "Open" : row && row.type === "bool" ? "Toggle" : row && row.key === "add_file" ? "Pick a file" : row && row.type === "action" ? row.action || "Select" : "Change",
            dim: inRows && (!row || row.disabled === true || row.type === "info")
        }
    ].concat(inRows ? [
        {
            glyph: "Start",
            label: "More",
            dim: moreItems.length === 0
        }
    ] : []).concat([
        {
            glyph: "B",
            label: "Back"
        }
    ])

    // X and Y do these straight away; More lists them.
    readonly property var moreItems: (canReset && page.runner !== "" ? [
            {
                icon: "refresh",
                label: rowAction,
                action: "reset"
            }
        ] : []).concat(form.hasAdvanced ? [
        {
            icon: "sliders",
            label: form.showAdvanced ? "Hide advanced" : "Show advanced",
            action: "advanced"
        }
    ] : [])

    function openMenu() {
        if (!inRows || moreItems.length === 0) {
            Sound.edge();
            return;
        }
        Sound.panel();
        menu.show(moreItems, body.cards, body.cards.focusRect, "", function (action) {
            body.cards.forceActiveFocus();
            if (action === "reset")
                page.resetRow();
            else if (action === "advanced")
                page.toggleAdvanced();
        });
    }

    readonly property real sideMargin: Theme.dp(90)
    readonly property bool hasLogo: info !== null && info.icon !== undefined && String(info.icon) !== "" && logo.status === Image.Ready

    // A runner's form reloads on every library change; unloaded once its page is gone.
    Component.onDestruction: {
        if (page.runner !== "")
            api.screens.runner.load("");
        if (page.updates)
            api.screens.updates.close();
        if (page.store || page.addon !== "")
            page.form.close();
        if (page.module !== "")
            api.screens.module.leave();
    }

    // The derived runner/module/source are still stale here: read the args themselves. The cursor settles once the page is
    // laid out: the row a game's settings were opened from comes back, a search hit lands, anything else starts on the sidebar.
    onArgsChanged: {
        var id = args.runner || args.module || args.source || args.addon || args.addons || "";
        // The next page's args, handed over as this one goes.
        if (id === "" && args.updates !== true && args.addons === undefined)
            return;
        landKey = args.returnGame ? "" : args.key || "";
        landModule = args.settingModule || "";
        var browsing = args.addons !== undefined || args.addon !== undefined;
        body.section = args.addons !== undefined ? api.screens.store.section(args.addons) : 0;
        body.zone = browsing ? "rows" : "side";
        formOf(args).load(id);
        settling.restart();
    }

    // Owned by the page, unlike a Qt.callLater: it dies with it.
    Timer {
        id: settling
        interval: 0
        onTriggered: page.settle()
    }

    function settle() {
        if (!landBack() && !landNow())
            body.reset();
    }

    function addonAct(row) {
        var addons = api.screens.addons;
        var ask = addons.confirm(row.addon, row["do"]);
        if (!ask) {
            addons.act(row.addon, row["do"]) ? Sound.enter() : Sound.edge();
            return;
        }
        dialog.ask(Object.assign({
            index: 0
        }, ask), function (yes) {
            if (yes)
                addons.act(row.addon, row["do"]) ? Sound.enter() : Sound.edge();
            body.cards.forceActiveFocus();
        });
    }

    function landBack() {
        var id = args.returnGame || "";
        var i = id === "" ? -1 : form.rows.findIndex(function (r) {
            return r.key === "game" && r.gameId === id;
        });
        if (i >= 0)
            body.landOn(i);
        return i >= 0;
    }

    // A search hit: the card holding the row, the cursor on it; a source's rows come back from a thread, so it lands once they are there.
    function landNow() {
        if (landKey === "")
            return false;
        var i = form.reveal(landKey, landModule);
        if (i < 0)
            return false;
        landKey = "";
        body.landOn(i);
        return true;
    }

    function toggleAdvanced() {
        Sound.panel();
        form.showAdvanced = !form.showAdvanced;
    }

    function resetRow() {
        if (!canReset) {
            Sound.edge();
            return;
        }
        form.reset(body.cards.index) ? Sound.enter() : Sound.edge();
    }

    function gameActions(row) {
        var out = [];
        if (api.allGames.byId(row.gameId))
            out.push({
                icon: "sliders",
                label: "Game settings",
                action: "settings"
            });
        if (row.installed && !api.universe.isPlaying(row.gameId))
            out.push({
                icon: "trash",
                label: "Uninstall…",
                action: "uninstall",
                danger: true
            });
        out.push({
            icon: "eye-off",
            label: "Remove from library…",
            action: "remove",
            danger: true
        });
        return out;
    }

    function gameAction(row, action) {
        var cards = body.cards;
        if (action === "settings") {
            cards.forceActiveFocus();
            page.settingsRequested(api.allGames.byId(row.gameId));
        } else if (action === "uninstall") {
            Sound.panel();
            var via = api.universe.uninstallVia(row.gameId);
            menu.confirm("Keep it", "trash", via ? "Uninstall through " + via : "Trash the install folder", "Uninstall " + row.label + "?", cards, cards.focusRect, function () {
                Sound.enter();
                form.uninstall(row.gameId);
            });
        } else if (action === "remove") {
            Sound.panel();
            menu.confirm("Keep it", "eye-off", "Remove from the library", "Remove " + row.label + "?", cards, cards.focusRect, function () {
                Sound.enter();
                form.remove(row.gameId);
            });
        } else {
            cards.forceActiveFocus();
        }
    }

    function componentMenu(ident, items, title) {
        if (items.length === 0) {
            Sound.edge();
            return;
        }
        Sound.panel();
        menu.show(items, body.cards, body.cards.focusRect, title, function (action) {
            page.componentAction(ident, action);
        });
    }

    function componentAction(ident, action) {
        var components = api.screens.components;
        if (action === "versions") {
            componentMenu(ident, components.versionActions(ident), "Another version");
            return;
        }
        var ask = components.confirm(ident, action);
        if (ask) {
            dialog.ask(Object.assign({
                index: 0
            }, ask), function (yes) {
                if (yes)
                    components.act(ident, action) ? Sound.enter() : Sound.edge();
                body.cards.forceActiveFocus();
            });
            return;
        }
        components.act(ident, action) ? Sound.enter() : Sound.edge();
        body.cards.forceActiveFocus();
    }

    function activate(index, row) {
        var cards = body.cards;
        if (row.disabled === true || row.type === "info") {
            Sound.edge();
        } else if (row.addon !== undefined && row["do"] !== undefined) {
            addonAct(row);
        } else if (row.addon !== undefined) {
            page.addonRequested(row.addon);
        } else if (row.key === "retry") {
            Sound.enter();
            form.retry();
        } else if (row.map === true) {
            Sound.panel();
            editor.promptPair(row.label.replace(/…$/, ""), row.fields, "", "", function (name, value) {
                form.setMapEntry(index, name, value) ? Sound.enter() : Sound.edge();
            });
        } else if (row.key === "game") {
            Sound.panel();
            menu.show(gameActions(row), cards, cards.focusRect, row.label, function (action) {
                page.gameAction(row, action);
            });
        } else if (row.key === "update_game" && row.how === "mark") {
            Sound.panel();
            dialog.ask(row.confirm, function (yes) {
                if (yes)
                    api.updateGame(row.gameId);
                cards.forceActiveFocus();
            });
        } else if (row.key === "update_game") {
            Sound.enter();
            api.updateGame(row.gameId);
        } else if (row.key === "component") {
            componentMenu(row.component, api.screens.components.actions(row.component), row.label);
        } else if (row.type === "bool") {
            form.toggle(index);
            Sound.favourite(!row.value);
            // Switching a module on that cannot guess one of its settings: the cursor goes straight to it.
            if (row.key === "enabled" && !row.value && form.setupIndex !== undefined) {
                var setup = form.setupIndex();
                if (setup >= 0)
                    body.landOn(setup);
            }
        } else if (row.verb === true && module !== "") {
            form.press(index) ? Sound.enter() : Sound.edge();
        } else if (row.key === "link" && source !== "") {
            Sound.enter();
            login.begin(source);
        } else if (row.key === "code" && source !== "") {
            Sound.panel();
            editor.prompt(row.prompt, "", function (code) {
                login.submit(code);
            });
        } else if (row.key === "add_file") {
            Sound.panel();
            editor.edit({
                type: "path",
                key: "add_file",
                label: "Game file for " + info.name,
                value: ""
            }, function (path) {
                if (form.setValue(index, path))
                    editor.prompt("Title of the game", form.pendingTitle(), function (title) {
                        form.addGame(title) !== "" ? Sound.enter() : Sound.edge();
                    });
            });
        } else {
            Sound.panel();
            editor.edit(row, function (value) {
                form.setValue(index, value);
            });
        }
    }

    Connections {
        target: page.form
        ignoreUnknownSignals: true
        function onMessage(text) {
            page.message(text);
        }
        function onRowsChanged() {
            page.landNow();
        }
    }

    Connections {
        target: page.login
        function onFinished(ok, text) {
            page.message(text);
        }
    }

    Item {
        id: header

        anchors.top: parent.top
        anchors.topMargin: Theme.dp(36)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: page.sideMargin
        anchors.rightMargin: page.sideMargin
        height: Math.max(Theme.dp(88), head.height)

        Image {
            id: logo
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            height: parent.height
            width: height
            source: page.info && page.info.icon ? page.info.icon : ""
            asynchronous: true
            fillMode: Image.PreserveAspectFit
            sourceSize.height: 256
            smooth: true
            mipmap: true
            visible: page.hasLogo
        }

        Column {
            id: head
            anchors.left: parent.left
            anchors.leftMargin: page.hasLogo ? logo.width + Theme.dp(28) : 0
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(4)

            CapsLabel {
                text: page.runner !== "" ? "RUNNER" : page.source !== "" ? "SOURCE" : page.updates ? "GAME DEFAULTS" : page.store ? "GET MORE" : page.addon !== "" ? "ADD-ON" : "MODULE"
            }

            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: page.info ? page.info.name || "" : ""
                color: Theme.text
                font.family: Theme.sans
                font.weight: Font.Bold
                font.pixelSize: Theme.sp(42)
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
            }

            Text {
                width: parent.width
                visible: text !== ""
                text: page.info ? Details.metaLine(page.info, "#e0655a") : ""
                textFormat: Text.StyledText
                color: Theme.textMuted
                font.family: Theme.sans
                font.pixelSize: Theme.sp(21)
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
            }

            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: text !== ""
                text: page.info ? page.info.description || "" : ""
                color: Theme.textMuted
                font.family: Theme.sans
                font.pixelSize: Theme.sp(21)
                lineHeight: 1.2
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
            }
        }
    }

    CardSections {
        id: body

        anchors.fill: parent
        focus: true
        columnsTop: header.y + header.height + Theme.dp(32)
        floor: loginCard.visible ? loginCard.y - Theme.dp(24) : hintBar.y
        sideMargin: page.sideMargin
        rows: page.form.rows
        groups: page.groups
        sections: page.sections
        dimmed: editor.open || menu.open || dialog.open
        backCloses: page.addon !== ""

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onCancelled: page.closeRequested()
    }

    LoginCard {
        id: loginCard

        anchors.bottom: hintBar.top
        anchors.bottomMargin: Theme.dp(24)
        x: body.mainX
        width: body.mainWidth
        source: page.source
        link: page.addon !== "" && page.info ? {
            url: page.info.link || "",
            picture: page.info.picture || ""
        } : null
    }

    HintBar {
        id: hintBar
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        z: 3
        sideMargin: page.sideMargin
        hints: page.hints
    }

    ValueEditor {
        id: editor

        anchors.fill: parent
        cards: body.cards
        overhang: 0
        floor: hintBar.y
        z: 2

        onClosed: body.cards.forceActiveFocus()
    }

    ActionMenu {
        id: menu
        objectName: "menu"

        anchors.fill: parent
        z: 4

        onDismissed: body.cards.forceActiveFocus()
    }

    ConfirmDialog {
        id: dialog
        objectName: "dialog"

        anchors.fill: parent
        z: 4
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat || editor.open || menu.open || dialog.open)
            return;
        if (api.keys.isMenu(event)) {
            event.accepted = true;
            page.openMenu();
        } else if (api.keys.isFilters(event) && form.hasAdvanced) {
            event.accepted = true;
            page.toggleAdvanced();
        } else if (api.keys.isDetails(event) && page.runner !== "") {
            event.accepted = true;
            page.resetRow();
        }
    }
}
