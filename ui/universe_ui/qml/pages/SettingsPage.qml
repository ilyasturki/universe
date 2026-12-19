import QtQuick
import "../core"
import "../core/Format.js" as Format
import "../sound"
import "../ui"
import "../ui/Accessibility.js" as Accessibility
import "../ui/Controls.js" as Controls
import "../ui/Macros.js" as Macros
import "../ui/Sections.js" as Sections
import "../ui/Wifi.js" as Wifi

FocusScope {
    id: page

    objectName: "settingsPage"
    focus: true

    signal chromeRequested
    signal settingsRequested(var game)
    signal launchRequested(var game)
    signal detailRequested(var game)
    signal runnerRequested(string runner)
    signal moduleRequested(string module)
    signal sourceRequested(string source)
    signal updatesRequested
    signal setupRequested
    signal changelogRequested
    signal powerRequested
    signal artworkRequested(var game, string slot)
    signal dataRequested(var game)
    signal message(string text)

    readonly property var currentGame: null
    readonly property bool ownsBackdrop: false
    readonly property real backdropBlur: 30
    readonly property real scrimTop: 0.9
    readonly property real scrimMid: 0.94
    readonly property real scrimBottom: 0.98
    readonly property Item menuAnchor: null
    readonly property bool modal: editor.open || menu.open || dialog.open || testing || learning || walking

    readonly property var sections: Sections.shown(api.system)
    property int section: 0
    readonly property string sectionId: sections[Math.min(section, sections.length - 1)].id
    // The section picked, kept by id: a Network or Bluetooth entry coming or going moves the others.
    property string pickedId: ""

    onSectionsChanged: {
        var at = sectionIndex(pickedId);
        section = at >= 0 ? at : Math.min(section, sections.length - 1);
    }

    function sectionIndex(id) {
        var to = Sections.aliases[id] || id;
        return sections.findIndex(function (s) {
            return s.id === to;
        });
    }

    function land(name) {
        var index = sectionIndex(name);
        if (index < 0)
            return;
        section = index;
        focusMain();
    }

    function focusMain() {
        if (artShown)
            tester.forceActiveFocus();
        else if (sectionId === "artwork" && artwork.item)
            artwork.item.forceActiveFocus();
        else
            cards.forceActiveFocus();
    }

    // A hit of the tab bar's search on this tab: its section, the row revealed (the Advanced row opened when it sits behind it).
    function open(target) {
        var index = sectionIndex(target.page === "section" ? target.id : target.page);
        if (index >= 0) {
            section = index;
            var form = target.page === "launch" ? launch : target.page === "controller" ? controller : null;
            Qt.callLater(function () {
                var i = !target.key ? -1 : form ? form.reveal(target.key, "") : page.content.rows.findIndex(function (r) {
                    return r.key === target.key;
                });
                if (i >= 0)
                    cards.index = i;
                page.focusMain();
            });
        }
    }

    readonly property var modulesForm: api.screens.modules
    readonly property var sourceList: api.screens.sourceList
    readonly property var addons: api.screens.addons
    // The kind whose add-ons the menu lists while it is open, "" otherwise.
    property string addonsShown: ""
    readonly property var listForm: sectionId === "modules" ? modulesForm : sectionId === "sources" ? sourceList : null
    readonly property var launch: api.screens.launch
    readonly property var runners: api.screens.runners
    readonly property var components: api.screens.components
    readonly property var sources: api.screens.sources
    readonly property var controller: api.screens.controller
    readonly property bool componentsBar: components.job != null && (sectionId === "runners" || sources.job == null)

    readonly property bool controllerOpen: sectionId === "controller" && activeFocus
    readonly property bool learning: sectionId === "controller" && controller.learning !== ""
    readonly property bool testing: sectionId === "controller" && controller.testing
    readonly property bool walking: sectionId === "controller" && controller.walking
    // The art fills the section while the buttons are tested or walked through.
    readonly property bool artShown: testing || walking
    property string pendingSlot: ""
    property string unknownCode: ""
    property string pendingTrigger: ""
    property string openedRunner: ""
    property string openedModule: ""
    property string openedSource: ""

    readonly property var hints: editor.open ? editor.hints : menu.open ? menu.hints : dialog.open ? dialog.hints : artwork.item && artwork.item.activeFocus ? artwork.item.hints : testing ? [
        {
            glyph: "B",
            label: "Hold to finish"
        },
        {
            glyph: "Start+Select",
            label: "Finish"
        }
    ] : walking ? [] : learning ? [
        {
            glyph: "B",
            label: "Stop learning"
        }
    ] : side.activeFocus ? [
        {
            glyph: "A",
            label: "Open"
        },
        {
            glyph: "B",
            label: "Back"
        }
    ] : [
        {
            glyph: "A",
            label: acceptLabel !== "" ? acceptLabel : "Select",
            dim: acceptLabel === ""
        }
    ].concat(quickHints, [
        {
            glyph: "Start",
            label: "More",
            dim: moreItems.length === 0
        },
        {
            glyph: "B",
            label: "Back"
        }
    ])

    // Kept in step with the cards' Keys.onPressed, which tries Y's actions in this order.
    readonly property var quickHints: {
        var out = [];
        if (canRemove || canRefresh)
            out.push({
                glyph: "X",
                label: canRemove ? "Remove" : "Refresh"
            });
        var row = cards.currentRow;
        if (listForm !== null) {
            if (row && row.key === "module")
                out.push({
                    glyph: "Y",
                    label: row.value === true ? "Disable" : "Enable",
                    dim: row.warning !== "" && row.value !== true
                });
        } else if (sectionId === "launch" && launch.hasAdvanced)
            out.push({
                glyph: "Y",
                label: launch.showAdvanced ? "Hide advanced" : "Show advanced"
            });
        else if (componentsBar)
            out.push({
                glyph: "Y",
                label: "Hide progress"
            });
        return out;
    }

    // X and Y do these straight away; More lists them.
    readonly property var moreItems: {
        var out = [];
        var row = cards.currentRow;
        if (listForm !== null && row && row.key === "module" && !(row.warning !== "" && row.value !== true))
            out.push({
                icon: row.value === true ? "eye-off" : "check",
                label: row.value === true ? "Disable" : "Enable",
                action: "toggle"
            });
        if (canRemove)
            out.push({
                icon: "trash",
                label: "Remove",
                action: "refresh"
            });
        else if (canRefresh)
            out.push({
                icon: "refresh",
                label: "Refresh",
                action: "refresh"
            });
        if (sectionId === "launch" && launch.hasAdvanced)
            out.push({
                icon: "sliders",
                label: launch.showAdvanced ? "Hide advanced" : "Show advanced",
                action: "advanced"
            });
        if (componentsBar)
            out.push({
                icon: "eye-off",
                label: "Hide progress",
                action: "hide"
            });
        return out;
    }

    function openMenu() {
        if (side.activeFocus || artShown || sectionId === "artwork" || moreItems.length === 0) {
            Sound.edge();
            return;
        }
        Sound.panel();
        menu.show(moreItems, cards, cards.focusRect, "", function (action) {
            cards.forceActiveFocus();
            if (action === "toggle")
                page.toggleModule();
            else if (action === "refresh")
                page.refreshNow();
            else if (action === "advanced")
                page.toggleAdvanced();
            else if (action === "hide")
                page.hideJob();
        });
    }

    function hideJob() {
        Sound.panel();
        components.hideJob();
    }

    // X on the Launch section: a variable's row goes out of its map.
    readonly property bool canRemove: sectionId === "launch" && cards.currentRow !== null && cards.currentRow.entry !== undefined && launch.resettable(cards.currentRow)

    readonly property string acceptLabel: {
        var row = cards.currentRow;
        if (sectionId === "doctor" && row && row.component)
            return "Install";
        if (!row || row.type === "info" || row.type === "static")
            return "";
        if (row.type === "bool")
            return "Toggle";
        if (row.type === "action")
            return row.action !== undefined ? row.action : "Select";
        return "Change";
    }

    readonly property bool refreshable: sectionId === "install"
    readonly property bool canRefresh: refreshable || sectionId === "runners" || sectionId === "doctor" || sectionId === "controller" || sectionId === "sound" || sectionId === "system" || sectionId === "storage"

    readonly property real sideMargin: Theme.dp(80)
    readonly property real sideWidth: Theme.dp(324) * Math.min(Math.max(1, Theme.textScale), 1.4)
    readonly property real mainRoom: width - sideMargin * 2 - sideWidth - Theme.dp(56)
    readonly property real mainWidth: Math.min(mainRoom, Theme.dp(1280))
    readonly property real mainTop: Theme.dp(34)
    readonly property real mainX: sideMargin + sideWidth + Theme.dp(56) + (mainRoom - mainWidth) / 2

    readonly property var currentSource: sources.current
    readonly property string sourceName: currentSource ? currentSource.name : sources.source

    readonly property var content: {
        var rows = [], groups = [];
        if (sectionId === "artwork")
            return {
                rows: rows,
                groups: groups
            };
        if (listForm !== null)
            return {
                rows: listForm.rows,
                groups: listForm.groups
            };
        if (sectionId === "launch") {
            var at = launch.rows.length;
            return {
                rows: launch.rows.concat([
                    {
                        section: "Updates",
                        key: "game_updates",
                        label: "Game updates",
                        type: "action",
                        display: "",
                        detail: "The games with an update, and the ones Universe can't check.",
                        action: "Open"
                    }
                ]),
                groups: launch.groups.map(function (g) {
                    return g.title === "Updates" && !g.advanced ? Object.assign({}, g, {
                        rows: g.rows.concat([at])
                    }) : g;
                })
            };
        }
        if (sectionId === "runners")
            return {
                rows: runners.rows,
                groups: runners.groups
            };
        if (sectionId === "install") {
            var jobs = [], installed = [], owned = [], running = 0, paused = 0, onDisk = 0;
            var listed = sources.rows;
            for (var i = 0; i < listed.length; i++) {
                var g = listed[i];
                rows.push({
                    section: sourceName,
                    key: "game",
                    label: g.title,
                    type: "action",
                    display: g.partial ? "Paused · " + Format.bytes(g.partial_bytes) + " kept" : g.status,
                    choices: [],
                    detail: g.detail,
                    row: i,
                    storeId: g.id,
                    installed: g.installed,
                    busy: g.busy,
                    partial: g.partial,
                    pending: g.pending,
                    gameId: g.game_id,
                    image: g.image,
                    banner: g.banner,
                    action: "Options",
                    size: g.sizeText,
                    accent: g.busy || g.pending,
                    progress: g.partial && g.disk_size > 0 ? g.partial_bytes / g.disk_size : 0
                });
                if (g.busy || g.partial) {
                    jobs.push(rows.length - 1);
                    g.busy ? running++ : paused++;
                } else
                    (g.installed ? installed : owned).push(rows.length - 1);
                if (g.installed)
                    onDisk += g.disk_size;
            }
            var busy = sources.busy ? (listed.length > 0 ? " · refreshing…" : "loading…") : "";
            var stale = sources.error !== "" ? sourceName + " could not be reached" + (sources.libraryAge ? " · listing from " + sources.libraryAge : "") : "";
            if (sources.stores.length > 1) {
                rows.push({
                    section: sourceName,
                    key: "store",
                    label: "Store",
                    type: "action",
                    display: sourceName,
                    detail: "",
                    action: "Change"
                });
                groups.push({
                    title: "Store",
                    rows: [rows.length - 1]
                });
            }
            if (jobs.length > 0)
                groups.push({
                    title: "Installing",
                    meta: [running > 0 ? running + " running" : "", paused > 0 ? paused + " paused" : ""].filter(Boolean).join(" · "),
                    rows: jobs
                });
            var pending = sources.updates.length;
            if (pending > 0) {
                rows.push({
                    section: sourceName,
                    key: "all",
                    label: "Update everything",
                    type: "action",
                    display: Format.plural(pending, "update", "updates"),
                    detail: "",
                    action: "Update"
                });
                groups.push({
                    title: "Updates",
                    rows: [rows.length - 1]
                });
            }
            var where = sources.folders.length > 0 ? " · in " + sources.folders.join(", ") : "";
            var sized = onDisk > 0 ? " · " + Format.bytes(onDisk) : "";
            groups.push({
                title: "On this PC",
                meta: (listed.length > 0 || !busy ? Format.plural(installed.length, "game", "games") + sized + where : "") + busy,
                rows: installed
            });
            groups.push({
                title: "Not installed",
                meta: Format.plural(owned.length, "game", "games") + " in your " + sourceName + " account" + (sources.libraryAge && !stale ? " · refreshed " + sources.libraryAge : ""),
                warning: stale,
                rows: owned
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "controller") {
            if (!learning)
                return {
                    rows: controller.rows,
                    groups: unknownCode === "" ? controller.groups : controller.groups.map(function (g, i) {
                        return i > 0 ? g : Object.assign({}, g, {
                            meta: unknownCode + " is not one of the pad's buttons yet: learn it from a row"
                        });
                    })
                };
            var bound = controller.rows;
            var listening = bound.map(function (r) {
                return r.slot !== controller.learning ? r : Object.assign({}, r, {
                    display: "Press the button on the pad…",
                    press: null,
                    hold: null
                });
            });
            return {
                rows: listening,
                groups: controller.groups
            };
        }
        if (sectionId === "themes") {
            rows.push({
                section: "Themes",
                key: "theme",
                label: "Theme",
                type: "enum",
                value: api.theme.name,
                display: api.theme.name,
                detail: ""
            });
            rows.push({
                section: "Themes",
                key: "boot_intro",
                label: "Startup animation",
                type: "bool",
                value: api.theme.bootIntro,
                detail: "The Universe mark when the launcher starts full screen; any button skips it."
            });
            rows.push({
                section: "Themes",
                key: "sound_dir",
                label: "Sound folder",
                type: "path",
                value: api.theme.soundsPath,
                display: api.theme.soundsPath ? api.theme.soundsPath.split("/").pop() + " · " + Object.keys(api.theme.soundFiles).length + " sounds" : "Bundled",
                detail: "WAVs named tick.wav, enter.wav, launch.wav… replace the bundled ones."
            });
            rows.push({
                section: "Themes",
                key: "more",
                addons: "theme",
                label: "Get more…",
                type: "action",
                display: "",
                action: "Open",
                icon: "plus",
                detail: "Add-ons: themes others made"
            });
            groups.push({
                title: "Look",
                rows: [0, 3]
            });
            groups.push({
                title: "Sounds",
                rows: [2]
            });
            groups.push({
                title: "Startup",
                rows: [1]
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "accessibility") {
            rows.push({
                section: "Accessibility",
                key: "text_size",
                label: "Text size",
                type: "enum",
                value: Accessibility.sizeLabel(api.theme.textSize),
                display: Accessibility.sizeLabel(api.theme.textSize),
                choices: Accessibility.labels(),
                detail: Accessibility.TEXT_DETAIL
            });
            rows.push({
                section: "Accessibility",
                key: "high_contrast",
                label: "High contrast",
                type: "bool",
                value: api.theme.highContrast,
                detail: Accessibility.CONTRAST_DETAIL
            });
            groups.push({
                title: "Display",
                rows: [0, 1]
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "sound") {
            var outs = api.home.outputs;
            for (var k = 0; k < outs.length; k++)
                rows.push({
                    section: "Sound",
                    key: "output",
                    label: outs[k].label,
                    type: "action",
                    display: outs[k].device,
                    accent: outs[k].current,
                    tag: outs[k].current ? "In use" : "",
                    detail: "Where every sound plays: the games, Universe and the desktop.",
                    action: outs[k].current ? "" : "Use",
                    output: outs[k].id
                });
            if (rows.length === 0)
                rows.push({
                    section: "Sound",
                    key: "",
                    label: "No output found",
                    type: "info",
                    value: false,
                    detail: "PipeWire lists none"
                });
            groups.push({
                title: "Output",
                rows: rows.map(function (r, i) {
                    return i;
                })
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "network") {
            var wifi = api.screens.network;
            rows.push({
                section: "Network",
                key: "status",
                label: "Connection",
                type: "static",
                display: Wifi.link(wifi),
                detail: Wifi.connectivity(wifi.connectivity),
                icon: wifi.link === "wired" ? "screen" : "wifi"
            });
            rows.push({
                section: "Network",
                key: "check",
                label: "Test connection",
                type: "action",
                display: wifi.checking ? "Testing…" : "",
                detail: "Asks NetworkManager whether the internet answers.",
                action: wifi.checking ? "" : "Test"
            });
            rows.push({
                section: "Network",
                key: "wifi",
                label: "Wi-Fi",
                type: "bool",
                value: wifi.enabled,
                detail: "A cable needs nothing set up: plug it in."
            });
            groups.push({
                title: "Status",
                rows: [0, 1]
            });
            groups.push({
                title: "Wi-Fi",
                rows: [2]
            });
            var nets = wifi.networks;
            for (var w = 0; w < nets.length; w++)
                rows.push(Wifi.row(nets[w], wifi.connecting));
            if (wifi.enabled && nets.length === 0)
                rows.push({
                    section: "Network",
                    key: "searching",
                    label: "Looking for networks…",
                    type: "info",
                    value: false,
                    detail: ""
                });
            if (rows.length > 3)
                groups.push({
                    title: "Networks",
                    meta: nets.length > 0 ? Format.plural(nets.length, "network", "networks") + " in range" : "",
                    rows: rows.slice(3).map(function (r, i) {
                        return i + 3;
                    })
                });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "bluetooth") {
            var bt = api.screens.bluetooth;
            rows.push({
                section: "Bluetooth",
                key: "power",
                label: "Bluetooth",
                type: "bool",
                value: bt.powered,
                detail: "Plug a controller in by USB to use it at once; pair it here to go without the cable."
            });
            groups.push({
                title: "Bluetooth",
                rows: [0]
            });
            var lists = [
                {
                    title: "Paired",
                    devices: bt.paired
                },
                {
                    title: "Found",
                    devices: bt.found
                }
            ];
            lists.forEach(function (list) {
                var start = rows.length;
                list.devices.forEach(function (d) {
                    rows.push(page.deviceRow(d, bt.pairing));
                });
                if (list.title === "Found" && list.devices.length === 0 && bt.discovering)
                    rows.push({
                        section: "Bluetooth",
                        key: "searching",
                        label: "Searching…",
                        type: "info",
                        value: false,
                        wraps: true,
                        detail: "Put the device in pairing mode: hold its pairing button until its light blinks."
                    });
                if (rows.length > start)
                    groups.push({
                        title: list.title,
                        meta: list.title === "Found" && bt.discovering ? "Searching" : "",
                        rows: rows.slice(start).map(function (r, i) {
                            return start + i;
                        })
                    });
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "storage") {
            var storage = api.screens.storage;
            if (storage.error !== "")
                rows.push({
                    section: "Storage",
                    key: "retry",
                    label: "Measure again",
                    type: "action",
                    display: "",
                    detail: storage.error,
                    action: "Retry"
                });
            else if (storage.loading && storage.count === 0)
                rows.push({
                    section: "Storage",
                    key: "measuring",
                    label: "Measuring every folder…",
                    type: "static",
                    display: "",
                    detail: ""
                });
            if (rows.length)
                groups.push({
                    title: "",
                    rows: [0]
                });
            storage.rows.forEach(function (r) {
                if (r.heading) {
                    groups.push({
                        title: r.label,
                        meta: r.display,
                        rows: []
                    });
                    return;
                }
                rows.push(Object.assign({}, r, {
                    section: "Storage"
                }));
                groups[groups.length - 1].rows.push(rows.length - 1);
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "system") {
            var controls = api.system.controls;
            for (var c = 0; c < controls.length; c++) {
                var control = controls[c];
                var toggle = control.kind === "toggle";
                rows.push({
                    section: "System",
                    key: control.id,
                    label: control.label,
                    type: toggle ? "bool" : "enum",
                    value: toggle ? control.value === "on" : Controls.label(control),
                    display: Controls.label(control),
                    choices: toggle ? [] : Controls.labels(control),
                    detail: control.detail,
                    icon: Controls.icon(control),
                    control: control
                });
            }
            groups.push({
                title: "Performance and display",
                meta: api.system.deck ? (api.system.deck === "oled" ? "Steam Deck OLED" : "Steam Deck") : "",
                rows: rows.map(function (r, i) {
                    return i;
                })
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "security") {
            rows.push({
                section: "Security",
                key: "pin",
                label: api.lock.pinSet ? "Change PIN" : "Set PIN",
                type: "action",
                display: "",
                detail: "Six digits asked when the Universe session starts, after sleep, and from the power menu's Lock.",
                icon: "lock",
                action: api.lock.pinSet ? "Change" : "Set"
            });
            if (api.lock.pinSet)
                rows.push({
                    section: "Security",
                    key: "remove_pin",
                    label: "Remove PIN",
                    type: "action",
                    display: "",
                    detail: "",
                    action: "Remove"
                });
            groups.push({
                title: "Lock",
                rows: rows.map(function (r, i) {
                    return i;
                })
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        if (sectionId === "about") {
            var notes = api.screens.changelog;
            rows.push({
                section: "About",
                key: "version",
                label: "Version",
                type: "action",
                display: api.universe.version() || "development build",
                detail: "",
                action: "What's new"
            });
            rows.push({
                section: "About",
                key: "changelog",
                label: "What's new",
                type: "action",
                display: notes.releases.length > 0 ? notes.releases[0].version : "",
                detail: "What changed in each version, newest first.",
                action: "Open"
            });
            rows.push({
                section: "About",
                key: "whats_new",
                label: "Show what's new after an update",
                type: "bool",
                value: notes.opensAfterUpdate,
                detail: "Opens once, on the first start after an update."
            });
            rows.push({
                section: "About",
                key: "setup",
                label: "First-run setup",
                type: "action",
                display: "",
                detail: "What other launchers hold, your stores, a few choices.",
                action: "Run again"
            });
            rows.push({
                section: "About",
                key: "power",
                label: "Power",
                type: "action",
                display: "",
                detail: (api.system.session ? "Log out" : "Quit Universe") + ", suspend, reboot or power off.",
                icon: "power",
                action: "Open"
            });
            groups.push({
                title: "Universe",
                rows: [0, 1, 2, 3, 4]
            });
            return {
                rows: rows,
                groups: groups
            };
        }
        return {
            rows: modulesForm.doctor,
            groups: modulesForm.doctorGroups
        };
    }

    readonly property int checksPassed: {
        var checks = modulesForm.doctor;
        return checks.filter(function (d) {
            return d.value;
        }).length;
    }

    readonly property var deviceIcons: ({
            pad: "gamepad",
            audio: "headphones",
            keyboard: "keyboard",
            mouse: "cursor"
        })

    function deviceRow(d, pairing) {
        return {
            section: "Bluetooth",
            key: "device",
            label: d.name,
            type: "action",
            display: pairing === d.address ? "Pairing…" : d.connected ? "Connected" : d.paired ? "Not connected" : "",
            detail: d.battery !== null && d.battery !== undefined ? "Battery " + d.battery + "%" : "",
            icon: deviceIcons[d.kind] || "bluetooth",
            accent: d.connected,
            action: d.paired ? "Options" : "Pair",
            address: d.address,
            paired: d.paired,
            connected: d.connected,
            kind: d.kind,
            battery: d.battery
        };
    }

    // The network this page asked to join, forget or test: its outcome is told here, not by every page that lists networks.
    property string joining: ""
    property string forgetting: ""
    property bool checking: false

    function askPassword(ssid) {
        Sound.panel();
        prompts.prompt(Wifi.passwordTitle(ssid), "", function (password) {
            if (password === "")
                return;
            page.joining = ssid;
            api.screens.network.join(ssid, password);
        }, "secret");
    }

    function networkAction(row) {
        var wifi = api.screens.network;
        if (row.key === "wifi") {
            Sound.favourite(!row.value);
            wifi.setEnabled(!row.value);
        } else if (row.key === "check") {
            checking = wifi.check();
            checking ? Sound.enter() : Sound.edge();
        } else if (row.key !== "network") {
            Sound.edge();
        } else if (Wifi.step(wifi, row) === "refuse") {
            Sound.edge();
            Notices.fail(Wifi.refusal(row));
        } else if (Wifi.step(wifi, row) === "forget") {
            Sound.panel();
            confirm.ask({
                message: "Forget " + row.ssid + "?",
                detail: "Universe stops joining it on its own; joining it again takes its password.",
                no: "Cancel",
                yes: "Forget"
            }, function (yes) {
                if (yes && wifi.forget(row.ssid))
                    page.forgetting = row.ssid;
            });
        } else if (Wifi.step(wifi, row) === "password") {
            askPassword(row.ssid);
        } else if (wifi.join(row.ssid, "")) {
            Sound.enter();
            joining = row.ssid;
        } else {
            Sound.edge();
        }
    }

    function deviceAction(row) {
        var bt = api.screens.bluetooth;
        if (row.key === "power") {
            Sound.favourite(!row.value);
            bt.setPowered(!row.value);
        } else if (row.key !== "device") {
            Sound.edge();
        } else if (!row.paired) {
            bt.pair(row.address) ? Sound.enter() : Sound.edge();
        } else {
            Sound.panel();
            confirm.choose(row.label, row.detail, [
                {
                    icon: row.connected ? "close" : "bluetooth",
                    label: row.connected ? "Disconnect" : "Connect",
                    action: "link"
                },
                {
                    icon: "trash",
                    label: "Forget",
                    action: "forget",
                    danger: true
                }
            ], function (action) {
                if (action === "link")
                    row.connected ? bt.disconnectDevice(row.address) : bt.connectDevice(row.address);
                else if (action === "forget")
                    bt.forget(row.address);
            });
        }
    }

    readonly property string searching: visible && (sectionId === "network" || sectionId === "bluetooth") ? sectionId : ""
    property string searched: ""

    function followSearch() {
        if (searched === searching)
            return;
        if (searched !== "")
            api.screens[searched].close();
        searched = searching;
        if (searched !== "")
            api.screens[searched].open();
        // The password sheet built ahead of the A that asks for it.
        if (searched === "network")
            prompts.sheetsOf();
    }

    onSearchingChanged: followSearch()

    // A look switch tears the page down with a call still queued; the call finds this false.
    property bool alive: true
    Component.onDestruction: {
        alive = false;
        if (searched !== "")
            api.screens[searched].close();
    }

    Connections {
        target: api.screens.network
        function onForgot(ssid) {
            if (ssid === page.forgetting)
                page.forgetting = "";
        }
        function onJoined(ssid, connectivity) {
            if (ssid !== page.joining)
                return;
            page.joining = "";
            Notices.show(Wifi.joined(ssid, connectivity));
        }
        function onFailed(ssid, reason, message) {
            if (ssid === page.forgetting) {
                page.forgetting = "";
                Notices.fail(message);
                return;
            }
            if (ssid !== page.joining)
                return;
            page.joining = "";
            // A pairing question on the dialog keeps it: the refusal goes to a notice instead.
            if (reason !== "password" || confirm.open) {
                Notices.fail(reason === "password" ? ssid + " did not take that password" : message);
                return;
            }
            confirm.ask({
                message: ssid + " did not take that password",
                detail: "",
                no: "Cancel",
                yes: "Try Again"
            }, function (yes) {
                if (yes)
                    page.askPassword(ssid);
            });
        }
        function onChecked(connectivity) {
            if (!page.checking)
                return;
            page.checking = false;
            if (connectivity === "unknown")
                Notices.fail("The connection could not be tested");
            else
                Notices.show(Wifi.connectivity(connectivity));
        }
    }

    Connections {
        target: api.screens.bluetooth
        function onFailed(action, address, reason, message) {
            if (page.sectionId === "bluetooth" && reason !== "canceled")
                Notices.fail(message);
        }
    }

    function themeItems() {
        return api.theme.themes.map(function (t) {
            return {
                label: t.name,
                image: t.screenshot,
                detail: t.unavailable ? "Can't be used" : t.installed ? "Add-on" : "",
                active: t.id === api.theme.current,
                action: t.unavailable ? "" : t.id
            };
        });
    }

    function leave() {
        editor.hide();
        if (menu.open)
            menu.hide();
    }

    // `id`: the section to load, the one shown when none is given.
    function refresh(id) {
        var s = id || sectionId;
        if (s === "modules")
            modulesForm.load();
        else if (s === "sources")
            sourceList.load();
        else if (s === "launch")
            launch.load();
        else if (s === "runners")
            runners.load();
        else if (s === "install")
            sources.load();
        else if (s === "controller")
            controller.load();
        else if (s === "artwork") {
            if (artwork.item)
                artwork.item.load();
        } else if (s === "doctor")
            modulesForm.loadDoctor();
        else if (s === "sound")
            api.home.loadOutputs();
        else if (s === "system")
            api.system.reload();
        else if (s === "storage")
            api.screens.storage.load();
        else if (s === "themes") {
            api.theme.rescan();
            addons.load();
        }
    }

    // The cursor's row and the rows below it, as of the last settled move: a swap that already happened can't rewrite it.
    property var storageCursor: []
    function rememberStorageCursor() {
        if (!page.alive || sectionId !== "storage" || !cards.currentRow)
            return;
        var rows = page.content.rows;
        storageCursor = rows.slice(Math.max(0, cards.index)).map(function (r) {
            return r.key;
        });
    }
    Connections {
        target: cards
        function onCurrentRowChanged() {
            Qt.callLater(page.rememberStorageCursor);
        }
    }

    // Measure again leaves with its error from above the cursor: the cursor keeps its row, or the next one left.
    function keepStorageCursor(keys) {
        if (!page.alive || sectionId !== "storage")
            return;
        var rows = page.content.rows;
        for (var k = 0; k < keys.length; k++) {
            var at = rows.findIndex(function (r) {
                return r.key === keys[k];
            });
            if (at >= 0) {
                cards.index = at;
                return;
            }
        }
    }

    function refreshNow() {
        if (canRemove) {
            launch.reset(cards.index) ? Sound.enter() : Sound.edge();
            return;
        }
        if (!canRefresh) {
            Sound.edge();
            return;
        }
        Sound.enter();
        if (refreshable)
            sources.refresh();
        else if (sectionId === "runners")
            runners.refresh();
        else
            refresh();
    }

    function componentMenu(ident, items, title) {
        if (items.length === 0) {
            Sound.edge();
            return;
        }
        menu.show(items, cards, cards.focusRect, title, function (action) {
            page.componentAction(ident, action);
        });
    }

    function componentAction(ident, action) {
        if (action === "versions") {
            Sound.panel();
            componentMenu(ident, components.versionActions(ident), "Another version");
            return;
        }
        var ask = components.confirm(ident, action);
        if (ask) {
            dialog.ask(ask, function (yes) {
                if (yes)
                    components.act(ident, action) ? Sound.enter() : Sound.edge();
                cards.forceActiveFocus();
            });
            return;
        }
        components.act(ident, action) ? Sound.enter() : Sound.edge();
        cards.forceActiveFocus();
    }

    function toggleAdvanced() {
        if (sectionId !== "launch" || !launch.hasAdvanced) {
            Sound.edge();
            return;
        }
        Sound.panel();
        launch.showAdvanced = !launch.showAdvanced;
    }

    function toggleModule() {
        var row = cards.currentRow;
        if (listForm === null || !row || row.key !== "module" || (row.warning !== "" && row.value !== true)) {
            Sound.edge();
            return;
        }
        Sound.favourite(!row.value);
        toggled = row.module;
        listForm.toggle(cards.index);
    }

    // The entry Y just turned on or off: it moves to the other card, and the cursor goes with it.
    property string toggled: ""

    Connections {
        target: page.listForm
        ignoreUnknownSignals: true
        function onRowsChanged() {
            var at = page.toggled !== "" ? page.listForm.indexOf(page.toggled) : -1;
            page.toggled = "";
            // After the cards' own layout pass, which puts the cursor back on the first card.
            if (at >= 0)
                Qt.callLater(function () {
                    cards.index = at;
                });
        }
    }

    function addonsMenu(kind) {
        Sound.panel();
        addonsShown = kind;
        menu.show(addons.items(kind), cards, cards.focusRect, "Add-ons", function (ident) {
            addonsShown = "";
            if (ident === "") {
                cards.forceActiveFocus();
                return;
            }
            var actions = addons.actions(ident);
            if (actions.length === 0) {
                Sound.edge();
                cards.forceActiveFocus();
            } else if (actions.length === 1) {
                page.addonAction(ident, actions[0].action);
            } else {
                menu.show(actions, cards, cards.focusRect, "", function (action) {
                    page.addonAction(ident, action);
                });
            }
        });
    }

    function addonAction(ident, action) {
        var ask = addons.confirm(ident, action);
        if (!ask) {
            Sound.edge();
            return;
        }
        dialog.ask(ask, function (yes) {
            if (yes)
                addons.act(ident, action) ? Sound.enter() : Sound.edge();
            cards.forceActiveFocus();
        });
    }

    function activate(index, row) {
        if (row.key === "advanced" && sectionId === "controller") {
            Sound.panel();
            controller.showAdvanced = !controller.showAdvanced;
            if (controller.showAdvanced)
                Qt.callLater(cards.stepInto);
            return;
        }
        if (row.key === "more" && row.addons) {
            addonsMenu(row.addons);
        } else if (sectionId === "modules") {
            cards.forceActiveFocus();
            openedModule = row.module;
            page.moduleRequested(row.module);
        } else if (sectionId === "sources") {
            cards.forceActiveFocus();
            openedSource = row.module;
            page.sourceRequested(row.module);
        } else if (sectionId === "launch" && row.key === "game_updates") {
            cards.forceActiveFocus();
            page.updatesRequested();
        } else if (sectionId === "launch") {
            if (row.type === "bool") {
                launch.toggle(index);
                Sound.favourite(!row.value);
            } else if (row.map === true) {
                Sound.panel();
                editor.promptPair(row.label.replace(/…$/, ""), row.fields, "", "", function (name, value) {
                    launch.setMapEntry(index, name, value) ? Sound.enter() : Sound.edge();
                });
            } else {
                Sound.panel();
                editor.edit(row, function (value) {
                    launch.setValue(index, value);
                });
            }
        } else if (sectionId === "runners" && row.runner) {
            cards.forceActiveFocus();
            openedRunner = row.runner;
            page.runnerRequested(row.runner);
        } else if (sectionId === "runners") {
            Sound.panel();
            componentMenu(row.component, components.actions(row.component), row.label);
        } else if (sectionId === "doctor" && row.component) {
            Sound.panel();
            dialog.ask(components.question(row.component) || {
                message: "Install " + row.label + "?",
                detail: "",
                yes: "Install",
                no: "Not now"
            }, function (yes) {
                if (yes)
                    components.installById(row.component) ? Sound.enter() : Sound.edge();
                cards.forceActiveFocus();
            });
        } else if (sectionId === "install" && row.key === "all") {
            Sound.enter();
            sources.updateAll();
        } else if (sectionId === "install" && row.key === "store") {
            Sound.panel();
            menu.show(sources.stores.map(function (s) {
                return {
                    icon: "download",
                    label: s.name,
                    action: s.id,
                    active: s.id === sources.source
                };
            }), cards, cards.focusRect, "", function (id) {
                sources.pick(id);
                cards.forceActiveFocus();
            });
        } else if (sectionId === "install") {
            Sound.panel();
            menu.show(page.gameActions(row), cards, cards.focusRect, "", function (action) {
                page.gameAction(row, action);
            });
        } else if (sectionId === "themes" && row.key === "boot_intro") {
            Sound.favourite(!row.value);
            api.theme.bootIntro = !row.value;
        } else if (sectionId === "accessibility" && row.key === "high_contrast") {
            Sound.favourite(!row.value);
            api.theme.highContrast = !row.value;
        } else if (sectionId === "accessibility") {
            Sound.panel();
            editor.edit(row, function (label) {
                api.theme.textSize = Accessibility.sizeId(label);
            });
        } else if (sectionId === "themes" && row.key === "sound_dir") {
            Sound.panel();
            editor.edit(row, function (path) {
                api.theme.soundsPath = path;
            });
        } else if (sectionId === "themes") {
            Sound.panel();
            menu.show(page.themeItems(), cards, cards.focusRect, "Theme", function (id) {
                if (id === "" || id === api.theme.current) {
                    if (id === "")
                        Sound.edge();
                    cards.forceActiveFocus();
                    return;
                }
                // The switch rebuilds this tree; let the menu finish closing first.
                Qt.callLater(function () {
                    api.theme.set(id);
                });
            });
        } else if (sectionId === "sound") {
            if (row.output && row.action !== "") {
                Sound.enter();
                api.home.setOutput(row.output);
            } else
                Sound.edge();
        } else if (sectionId === "system") {
            if (row.type === "bool") {
                Sound.favourite(!row.value);
                api.system.set(row.key, row.value ? "off" : "on");
            } else {
                Sound.panel();
                editor.edit(row, function (label) {
                    var at = row.choices.indexOf(label);
                    if (at >= 0)
                        api.system.set(row.key, Controls.values(row.control)[at]);
                });
            }
        } else if (sectionId === "network") {
            page.networkAction(row);
        } else if (sectionId === "bluetooth") {
            page.deviceAction(row);
        } else if (sectionId === "storage" && row.key === "retry") {
            Sound.enter();
            api.screens.storage.load();
        } else if (sectionId === "storage" && row.gameId) {
            var game = api.allGames.byId(row.gameId);
            if (game)
                page.dataRequested(game);
            else
                Sound.edge();
        } else if (sectionId === "storage" && row.target) {
            dialog.ask({
                message: api.screens.storage.question(row.key).title,
                detail: row.target,
                yes: api.screens.storage.question(row.key).confirm,
                index: 0
            }, function (yes) {
                if (yes)
                    api.screens.storage.act(row.key);
                cards.forceActiveFocus();
            });
        } else if (sectionId === "about" && (row.key === "changelog" || row.key === "version")) {
            page.changelogRequested();
        } else if (sectionId === "about" && row.key === "whats_new") {
            Sound.favourite(!row.value);
            api.screens.changelog.opensAfterUpdate = !row.value;
        } else if (sectionId === "about" && row.key === "setup") {
            Sound.enter();
            page.setupRequested();
        } else if (sectionId === "about" && row.key === "power") {
            page.powerRequested();
        } else if (sectionId === "about") {
            Sound.edge();
        } else if (sectionId === "security") {
            Sound.enter();
            api.lock.ask(row.label, row.key === "remove_pin" ? "remove" : api.lock.pinSet ? "change" : "set");
        } else if (sectionId === "controller") {
            if (row.key === "test") {
                if (controller.setTesting(true))
                    Sound.enter();
            } else if (row.key === "walk") {
                if (controller.startWalk())
                    Sound.enter();
                else
                    Sound.edge();
            } else if (row.key === "rumble") {
                if (controller.rumble())
                    Sound.enter();
                else
                    Sound.edge();
            } else if (row.type === "enum" || row.type === "int") {
                Sound.panel();
                editor.edit(row, function (value) {
                    controller.setValue(index, value);
                });
            } else if (row.type === "bool") {
                Sound.favourite(!row.value);
                controller.toggle(index);
            } else if (row.type === "action") {
                Sound.panel();
                menu.show(page.slotActions(row), cards, cards.focusRect, row.label, function (action) {
                    page.slotAction(row, action);
                });
            } else {
                Sound.edge();
            }
        }
    }

    function slotActions(row) {
        var out = [];
        if (!row.bound)
            out.push({
                icon: "keyboard",
                label: "Learn the button",
                action: "learn"
            });
        if (row.home)
            return row.bound ? [
                {
                    icon: "keyboard",
                    label: "Learn the button again",
                    action: "learn"
                }
            ] : out;
        out.push({
            icon: "play",
            label: "On press…",
            action: "press"
        });
        out.push({
            icon: "stop",
            label: "On hold…",
            action: "hold"
        });
        if (row.press)
            out.push({
                icon: "trash",
                label: "Clear press",
                action: "clear-press",
                danger: true
            });
        if (row.hold)
            out.push({
                icon: "trash",
                label: "Clear hold",
                action: "clear-hold",
                danger: true
            });
        if (row.bound)
            out.push({
                icon: "keyboard",
                label: "Learn the button again",
                action: "learn"
            });
        return out;
    }

    function presetActions(trigger) {
        var out = [];
        var presets = controller.presets;
        for (var i = 0; i < presets.length; i++) {
            var p = presets[i];
            if (p.hold_only && trigger !== "hold")
                continue;
            if (p.id === "keys" || p.id === "command")
                continue;
            out.push({
                icon: Macros.icon(p.id),
                label: p.label,
                action: "preset:" + p.id
            });
        }
        out.push({
            icon: Macros.icon("keys"),
            label: "Key combo…",
            action: "keys"
        });
        out.push({
            icon: Macros.icon("command"),
            label: "Command…",
            action: "command"
        });
        return out;
    }

    function slotAction(row, action) {
        if (action === "learn") {
            if (controller.learn(row.key))
                Sound.enter();
        } else if (action === "press" || action === "hold") {
            Sound.panel();
            pendingSlot = row.key;
            pendingTrigger = action;
            menu.show(page.presetActions(action), cards, cards.focusRect, row.label + " · " + (action === "press" ? "On press" : "On hold"), function (next) {
                page.slotAction(row, next);
            });
            return;
        } else if (action.indexOf("preset:") === 0) {
            Sound.enter();
            controller.bind(pendingSlot, pendingTrigger, action.substring(7), "", "");
        } else if (action === "keys" || action === "command") {
            Sound.panel();
            var current = pendingTrigger === "hold" ? row.hold : row.press;
            var value = current && current.action === action ? current[action] : "";
            editor.prompt((action === "keys" ? "Key combo for " : "Command for ") + row.label, value, function (typed) {
                if (typed !== "")
                    controller.bind(pendingSlot, pendingTrigger, action, action === "keys" ? typed : "", action === "command" ? typed : "");
            });
            return;
        } else if (action === "clear-press") {
            Sound.cancel();
            controller.unbind(row.key, "press");
        } else if (action === "clear-hold") {
            Sound.cancel();
            controller.unbind(row.key, "hold");
        }
        cards.forceActiveFocus();
    }

    onActiveFocusChanged: {
        if (!activeFocus)
            return;
        var store = openedRunner !== "" ? runners : openedModule !== "" ? modulesForm : openedSource !== "" ? sourceList : null;
        if (!store)
            return;
        var name = openedRunner || openedModule || openedSource;
        openedRunner = openedModule = openedSource = "";
        store.load();
        var i = store.indexOf(name);
        if (i >= 0)
            cards.index = i;
    }

    onControllerOpenChanged: {
        if (controllerOpen)
            controller.suspend();
        else
            controller.resume();
    }

    onTestingChanged: artToggled("test")
    onWalkingChanged: artToggled("walk")

    // `artShown` is a binding on the property that just changed: read here it lags one step behind, so the parts are read instead.
    function artToggled(key) {
        if (art.item)
            art.item.clear();
        holdOut.stop();
        if (testing || walking) {
            Qt.callLater(tester.forceActiveFocus);
            return;
        }
        var bound = controller.rows;
        var i = bound.findIndex(function (r) {
            return r.key === key;
        });
        if (i >= 0)
            cards.index = i;
        cards.forceActiveFocus();
    }

    onLearningChanged: unknownCode = ""
    onSectionIdChanged: unknownCode = ""

    Timer {
        id: unknownOut
        interval: 4000
        onTriggered: page.unknownCode = ""
    }

    Timer {
        id: holdOut
        interval: 1000
        onTriggered: {
            Sound.cancel();
            page.controller.setTesting(false);
        }
    }

    function gameActions(row) {
        var out = [];
        if (row.busy)
            return [
                {
                    icon: "stop",
                    label: "Cancel " + (row.pending ? "update" : "install"),
                    action: "cancel",
                    danger: true
                }
            ];
        if (!row.installed) {
            out.push({
                icon: "download",
                label: row.partial ? "Resume" : "Install",
                action: row.partial ? "resume" : "install"
            });
            if (row.partial && !row.gameId)
                out.push({
                    icon: "trash",
                    label: "Delete download…",
                    action: "trash",
                    danger: true
                });
            return out;
        }
        if (row.pending)
            out.push({
                icon: "refresh",
                label: "Update",
                action: "update"
            });
        if (!row.gameId)
            out.push({
                icon: "plus",
                label: "Add to library",
                action: "adopt"
            }, {
                icon: "trash",
                label: "Delete files…",
                action: "trash",
                danger: true
            });
        if (row.gameId && api.allGames.byId(row.gameId))
            out.push({
                icon: "play",
                label: "Play",
                action: "play"
            }, {
                icon: "info",
                label: "Details",
                action: "details"
            }, {
                icon: "sliders",
                label: "Game settings",
                action: "settings"
            });
        if (row.gameId) {
            if (!api.universe.isPlaying(row.gameId))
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
        }
        return out;
    }

    function gameAction(row, action) {
        if (action === "install") {
            var g = sources.rows[row.row], parts = [];
            if (g.download_size > 0)
                parts.push(Format.bytes(g.download_size) + " to download");
            if (g.disk_size > 0)
                parts.push(Format.bytes(g.disk_size) + " on disk");
            var where = currentSource && currentSource.games_dir ? currentSource.games_dir : "";
            var free = sources.freeSpace > 0 ? Format.bytes(sources.freeSpace) + " free" + (where ? " in " + where : "") : where ? "Into " + where : "";
            dialog.ask({
                message: "Install " + row.label + "?",
                detail: [parts.length > 0 ? parts.join(" · ") : "Size not known yet", free].filter(Boolean).join("\n"),
                yes: "Install",
                no: "Not now"
            }, function (yes) {
                if (yes)
                    sources.install(row.row) !== "" ? Sound.enter() : Sound.edge();
                cards.forceActiveFocus();
            });
            return;
        } else if (action === "resume" || action === "update") {
            sources.install(row.row) !== "" ? Sound.enter() : Sound.edge();
        } else if (action === "adopt") {
            sources.adopt(row.row) !== "" ? Sound.enter() : Sound.edge();
        } else if (action === "cancel") {
            sources.cancel() ? Sound.cancel() : Sound.edge();
        } else if (action === "play") {
            cards.forceActiveFocus();
            page.launchRequested(api.allGames.byId(row.gameId));
            return;
        } else if (action === "details") {
            cards.forceActiveFocus();
            page.detailRequested(api.allGames.byId(row.gameId));
            return;
        } else if (action === "settings") {
            cards.forceActiveFocus();
            page.settingsRequested(api.allGames.byId(row.gameId));
            return;
        } else if (action === "uninstall") {
            Sound.panel();
            var via = api.universe.uninstallVia(row.gameId);
            menu.confirm("Keep it", "trash", via ? "Uninstall through " + via : "Trash the install folder", "Uninstall " + row.label + "?", cards, cards.focusRect, function () {
                Sound.enter();
                sources.uninstall(row.gameId);
            });
            return;
        } else if (action === "trash") {
            Sound.panel();
            var trashed = row.partial ? (sources.discardVia ? "Delete through " + sources.discardVia : "Move the download to the trash") : sources.uninstalls ? "Uninstall through " + sourceName : "Move the folder to the trash";
            menu.confirm("Keep them", "trash", trashed, "Delete " + row.label + (row.partial ? "'s download?" : "'s files?"), cards, cards.focusRect, function () {
                Sound.enter();
                sources.trash(row.storeId);
            });
            return;
        } else if (action === "remove") {
            Sound.panel();
            menu.confirm("Keep it", "eye-off", "Remove from the library", "Remove " + row.label + "?", cards, cards.focusRect, function () {
                Sound.enter();
                sources.remove(row.gameId);
            });
            return;
        }
        cards.forceActiveFocus();
    }

    Component.onCompleted: {
        modulesForm.load();
        sourceList.load();
        runners.load();
        sources.load();
        if (api.theme.takeLanding() === "themes")
            section = sectionIndex("themes");
        else
            refresh();
        pickedId = sectionId;
        followSearch();
    }

    // The cards' rows rebind on the same signal; the cursor resets once they have. A section opens with its Advanced row closed.
    onSectionChanged: {
        pickedId = sections[section].id;
        var mainHad = !side.activeFocus;
        // No row lit until the new rows and groups are both in.
        cards.swapping = true;
        cards.index = -1;
        launch.showAdvanced = false;
        controller.showAdvanced = false;
        // `sectionId` still names the section left.
        refresh(sections[section].id);
        Qt.callLater(function () {
            if (!page.alive)
                return;
            cards.swapping = false;
            cards.reset();
            if (mainHad)
                page.focusMain();
        });
    }

    // Measure again is the first card: a failed measure over the rows held puts the cursor there, where the reason shows.
    readonly property string storageError: api.screens.storage.error
    onStorageErrorChanged: {
        if (sectionId !== "storage")
            return;
        if (storageError !== "") {
            Qt.callLater(cards.reset);
            return;
        }
        var keys = storageCursor;
        Qt.callLater(function () {
            page.keepStorageCursor(keys);
        });
    }

    function stepSection(d) {
        var n = sections.length;
        section = (section + d + n) % n;
        Sound.tick();
    }

    Connections {
        target: page.sources
        function onMessage(text) {
            page.message(text);
        }
    }

    Connections {
        target: page.addons
        function onMessage(text) {
            page.message(text);
        }
        function onListingChanged() {
            if (page.addonsShown !== "" && menu.open)
                menu.refresh(page.addons.items(page.addonsShown));
        }
    }

    Connections {
        target: page.modulesForm
        function onDoctorChanged() {
            if (page.sectionId === "doctor")
                Qt.callLater(cards.reset);
        }
    }

    Connections {
        target: page.controller
        function onButtonPressed(id, slot, pressed) {
            if (!page.testing || id !== page.controller.current || !art.item)
                return;
            art.item.press(slot, pressed);
            if (slot === "east")
                pressed ? holdOut.restart() : holdOut.stop();
            var held = art.item.pressed;
            if (pressed && held.start && held.select) {
                Sound.cancel();
                page.controller.setTesting(false);
            }
        }
        function onAxisMoved(id, axis, value) {
            if (page.testing && id === page.controller.current && art.item)
                art.item.axis(axis, value);
        }
        function onUnknownPressed(id, code) {
            if (page.sectionId !== "controller" || page.learning || id !== page.controller.current)
                return;
            page.unknownCode = code;
            unknownOut.restart();
        }
        function onLearned(family, slot, code) {
            var bound = page.controller.rows;
            var r = bound.find(function (r) {
                return r.slot === slot;
            });
            page.message((r ? r.label : slot) + " is now " + code);
        }
        function onMessage(text) {
            page.message(text);
        }
    }

    SectionList {
        id: side

        objectName: "settingsSections"
        x: page.sideMargin
        y: page.mainTop
        width: page.sideWidth
        room: page.height - y
        focus: true
        sections: page.sections
        badges: page.sections.map(function (s, i) {
            if (i === page.sectionIndex("runners"))
                return page.components.pending > 0 ? page.components.pending.toString() : "";
            return i === page.sectionIndex("install") && page.sources.updates.length > 0 ? page.sources.updates.length.toString() : "";
        })
        current: page.section
        opacity: page.artShown ? 0.35 : 1.0

        Behavior on opacity {
            Ease {
                duration: Theme.durView
            }
        }

        onRequested: function (index) {
            page.section = index;
        }
        onEntered: page.focusMain()
        onEscapedUp: page.chromeRequested()
        onCancelled: page.chromeRequested()
    }

    Loader {
        id: artwork

        x: page.mainX
        y: cards.y
        width: page.mainWidth
        height: page.height - y
        active: page.sectionId === "artwork"
        source: "ArtworkOverview.qml"
        visible: active

        onLoaded: item.load()

        Connections {
            target: artwork.item
            ignoreUnknownSignals: true
            function onOpenRequested(game, slot) {
                page.artworkRequested(game, slot);
            }
            function onFetchRequested(games) {
                dialog.ask({
                    message: "Fetch the missing art of " + games + (games === 1 ? " game" : " games") + "?",
                    detail: "From the stores, GOG GamesDB and libretro (and SteamGridDB with your key), into each game's media folder; your picks stay on top. Stop any time from the same button.",
                    yes: "Fetch",
                    no: "Not now"
                }, function (yes) {
                    if (yes)
                        artwork.item.store.refreshAll();
                    artwork.item.forceActiveFocus();
                });
            }
            function onEscapedLeft() {
                Sound.panel();
                side.forceActiveFocus();
            }
            function onEscapedUp() {
                page.chromeRequested();
            }
            function onMessage(text) {
                page.message(text);
            }
        }
    }

    Column {
        id: above

        x: page.mainX
        y: page.mainTop
        width: page.mainWidth
        spacing: Theme.dp(32)

        Rectangle {
            id: jobBar

            width: parent.width
            height: Theme.dp(64)
            radius: Theme.dp(14)
            color: Theme.surface
            visible: job != null

            readonly property var job: page.componentsBar ? page.components.job : page.sources.job
            readonly property real fraction: job && job.total > 0 ? job.done / job.total : 0

            Text {
                anchors.left: parent.left
                anchors.leftMargin: Theme.dp(22)
                anchors.right: hideButton.visible ? hideButton.left : parent.right
                anchors.rightMargin: hideButton.visible ? Theme.dp(8) : Theme.dp(22)
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: -Theme.dp(6)
                text: jobBar.job ? jobBar.job.message + (jobBar.job.ok === true ? " ✓" : jobBar.job.ok === false && !jobBar.job.cancelled ? " ✗" : "") : ""
                color: Theme.text
                font.family: Theme.sans
                font.weight: Font.Medium
                font.pixelSize: Theme.sp(21)
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
            }

            Item {
                id: hideButton
                objectName: "hideJob"

                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(12)
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: -Theme.dp(6)
                width: Theme.dp(40)
                height: width
                visible: page.componentsBar

                MenuGlyph {
                    anchors.centerIn: parent
                    width: Theme.dp(22)
                    height: width
                    kind: "close"
                    tint: Theme.text
                }

                Pointer {
                    direct: true
                    accept: false
                    radius: width / 2
                    onPicked: page.hideJob()
                }
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Theme.dp(10)
                height: Theme.dp(5)
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.15)

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: parent.width * (jobBar.job && jobBar.job.ok != null ? 1 : jobBar.fraction)
                    radius: height / 2
                    color: Theme.text

                    Behavior on width {
                        Ease {
                            duration: Theme.durQuick
                        }
                    }
                }
            }
        }

        Row {
            id: tally

            visible: page.sectionId === "doctor" && page.modulesForm.doctor.length > 0
            height: Theme.dp(30)
            spacing: Theme.dp(28)

            Repeater {
                model: {
                    var passed = page.checksPassed, failed = page.modulesForm.doctor.length - passed;
                    return [
                        {
                            count: passed,
                            text: Format.plural(passed, "check passes", "checks pass"),
                            color: "#5fd48a"
                        },
                        {
                            count: failed,
                            text: Format.plural(failed, "needs attention", "need attention"),
                            color: "#e0655a"
                        }
                    ];
                }

                Row {
                    visible: modelData.count > 0
                    spacing: Theme.dp(12)
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(14)
                        height: width
                        radius: width / 2
                        color: modelData.color
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.text
                        color: Theme.text
                        font.family: Theme.sans
                        font.weight: Font.Medium
                        font.pixelSize: Theme.sp(22)
                    }
                }
            }
        }
    }

    SettingsCards {
        id: cards

        x: page.mainX
        y: above.y + above.height + (above.height > 0 ? Theme.dp(32) : 0)
        width: page.mainWidth
        height: page.height - y
        columns: 1
        rows: page.content.rows
        groups: page.content.groups
        dimmed: editor.open || prompts.open
        opacity: page.artShown || page.sectionId === "artwork" ? 0.0 : 1.0
        visible: opacity > 0.01

        Behavior on opacity {
            Ease {
                duration: Theme.durView
            }
        }

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedUp: page.chromeRequested()
        onEscapedDown: Sound.edge()
        onEscapedLeft: {
            Sound.panel();
            side.forceActiveFocus();
        }

        Keys.onPressed: function (event) {
            if (event.isAutoRepeat)
                return;
            if (api.keys.isCancel(event)) {
                event.accepted = true;
                Sound.cancel();
                page.learning ? page.controller.cancelLearn() : side.forceActiveFocus();
            } else if (api.keys.isDetails(event)) {
                event.accepted = true;
                page.refreshNow();
            } else if (api.keys.isFilters(event) && page.listForm !== null) {
                event.accepted = true;
                page.toggleModule();
            } else if (api.keys.isFilters(event) && page.sectionId === "launch") {
                event.accepted = true;
                page.toggleAdvanced();
            } else if (api.keys.isFilters(event) && page.componentsBar) {
                event.accepted = true;
                page.hideJob();
            }
        }
    }

    Loader {
        id: art

        x: page.mainX
        y: cards.y
        width: page.mainWidth
        height: cards.height
        active: page.artShown || opacity > 0.01
        visible: opacity > 0.01
        opacity: page.artShown ? 1.0 : 0.0

        Behavior on opacity {
            Ease {
                duration: Theme.durView
            }
        }

        sourceComponent: ControllerArt {
            family: page.controller.family
            connected: page.controller.connected
            rows: page.controller.rows
            unbound: page.controller.unboundSlots
            learningSlot: page.walking ? page.controller.learning : ""
            step: page.walking ? page.controller.walkStep : null
            onCancelRequested: {
                Sound.cancel();
                page.controller.cancelWalk();
            }
            onFinishRequested: {
                Sound.enter();
                page.controller.finishWalk();
            }
            onBackRequested: page.controller.backStep() ? Sound.tick() : Sound.edge()
        }
    }

    FocusScope {
        id: tester

        anchors.fill: cards

        Keys.onPressed: function (event) {
            event.accepted = true;
            if (event.isAutoRepeat)
                return;
            if (api.keys.isCancel(event)) {
                Sound.cancel();
                if (page.walking)
                    page.controller.cancelWalk();
                else
                    page.controller.setTesting(false);
            } else if (api.keys.isAccept(event) && page.walking) {
                Sound.enter();
                page.controller.finishWalk();
            } else if (event.key === Qt.Key_Left && page.walking) {
                page.controller.backStep() ? Sound.tick() : Sound.edge();
            }
        }
        Keys.onReleased: function (event) {
            event.accepted = true;
        }
    }

    ValueEditor {
        id: editor

        objectName: "valueEditor"
        anchors.fill: parent
        cards: cards
        z: 3

        onClosed: cards.forceActiveFocus()
    }

    ActionMenu {
        id: menu

        objectName: "settingsMenu"
        anchors.fill: parent
        z: 4

        onDismissed: {
            page.addonsShown = "";
            cards.forceActiveFocus();
        }
    }

    ConfirmDialog {
        id: dialog
        objectName: "dialog"

        anchors.fill: parent
        z: 4
    }

    // The cursor on a game without a size: ask the store for it, one at a time.
    Connections {
        target: cards
        function onIndexChanged() {
            var row = cards.currentRow;
            if (page.sectionId === "install" && row)
                page.sources.peek(row.row);
        }
    }

    Keys.onPressed: function (event) {
        if (api.keys.isPageUp(event) || api.keys.isPageDown(event))
            event.accepted = true;
    }

    Keys.onReleased: function (event) {
        if (event.isAutoRepeat || editor.open || menu.open || artShown)
            return;
        var d = api.keys.isPageUp(event) ? -1 : api.keys.isPageDown(event) ? 1 : 0;
        if (!d)
            return;
        event.accepted = true;
        page.stepSection(d);
    }
}
