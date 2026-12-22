import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../ui/Accessibility.js" as Accessibility
import "../../ui/Controls.js" as Controls
import "../../core/Format.js" as Format
import "../../kit/Details.js" as Details
import "../../kit/Forms.js" as Forms
import "../../kit/Radio.js" as Radio
import "Sections.js" as Sections
import "../ui/WaveSettings.js" as WaveSettings

// The console's Settings, entered from the cross: a section's sub-sections in a column, their rows in the next.
FocusScope {
    id: page

    objectName: "settingsPage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var modulesForm: api.screens.modules
    readonly property var sourceList: api.screens.sourceList
    readonly property var launch: api.screens.launch
    readonly property var runners: api.screens.runners
    readonly property var components: api.screens.components
    readonly property var sources: api.screens.sources
    readonly property var updates: api.screens.updates
    readonly property var listForm: sectionId === "modules" ? modulesForm : sectionId === "sources" ? sourceList : null
    readonly property bool componentsBar: sectionId !== "artwork" && components.job != null && (sectionId === "runners" || sources.job == null)
    // X on a section where it has no other use.
    readonly property bool canHideJob: componentsBar && listForm === null && sectionId !== "launch"

    readonly property var artworkOverview: api.screens.artworkOverview
    readonly property var artJob: artworkOverview.job
    readonly property bool artFetching: artJob !== null && artJob !== undefined && (artJob.ok === null || artJob.ok === undefined)

    readonly property var sections: Sections.shown(api.system).map(function (s) {
        var out = Object.assign({}, s);
        if (s.id === "updates")
            out.detail = sources.updates.length > 0 ? sources.updates.length + " pending" : "";
        else if (s.id === "runners")
            out.detail = components.pending > 0 ? components.pending + " to look at" : "";
        else if (s.id === "artwork")
            out.detail = artworkOverview.missingGames > 0 ? artworkOverview.missingGames + (artworkOverview.missingGames === 1 ? " game misses art" : " games miss art") : "";
        else if (s.id === "network")
            out.detail = Radio.statusText(wifi);
        return out;
    })
    readonly property var wifi: api.screens.network
    readonly property var bt: api.screens.bluetooth
    property bool pads: false
    function play(name) {
        Sound.play(name);
    }
    readonly property var scanning: level !== "section" ? null : sectionId === "network" ? wifi : sectionId === "bluetooth" ? bt : null
    property var scanned: null
    onScanningChanged: {
        if (scanned)
            scanned.close();
        scanned = scanning;
        if (scanned)
            scanned.open();
    }
    Component.onDestruction: {
        if (scanned)
            scanned.close();
        artworkOverview.unload();
        updates.close();
    }
    property int section: 1
    readonly property var current: sections[Math.max(0, Math.min(section, sections.length - 1))]
    readonly property string sectionId: current.id
    // Network and Accessories come and go with the radios: the cursor keeps to its section.
    property string kept: ""
    onSectionIdChanged: kept = sectionId
    onSectionsChanged: {
        var at = sections.findIndex(function (s) {
            return s.id === kept;
        });
        if (at >= 0 && at !== section)
            section = at;
    }
    // "root": the list of sections; "section": one open, its two columns.
    property string level: "root"
    property int part: 0
    property string zone: "parts"
    property var reopen: null

    readonly property bool strip: level === "section"

    readonly property var loaders: ({
            runners: function () {
                runners.load();
            },
            launch: function () {
                launch.load();
            },
            updates: function () {
                updates.load("");
            },
            themes: function () {
                api.theme.rescan();
                api.screens.addons.load();
            },
            modules: function () {
                modulesForm.load();
            },
            sources: function () {
                sourceList.load();
            },
            doctor: function () {
                modulesForm.loadDoctor();
                components.load();
            },
            sound: function () {
                api.home.loadOutputs();
            },
            performance: function () {
                api.system.reload();
            },
            artwork: function () {
                artworkOverview.load();
            }
        })
    readonly property var refreshers: ({
            runners: function () {
                runners.refresh();
            },
            artwork: function () {
                artworkOverview.load();
            },
            sound: function () {
                api.home.loadOutputs();
            },
            performance: function () {
                api.system.reload();
            },
            updates: function () {
                sources.refresh();
            },
            doctor: function () {
                modulesForm.loadDoctor();
            }
        })
    readonly property var loaded: ({})

    readonly property var hints: {
        if (level === "root")
            return [];
        var out = [];
        if (refreshers[sectionId])
            out.push({
                glyph: "Y",
                label: "Refresh"
            });
        if (sectionId === "launch" && launch.hasAdvanced)
            out.push({
                glyph: "Y",
                label: launch.showAdvanced ? "Hide advanced" : "Show advanced"
            });
        var row = rows.currentRow;
        if (listForm !== null && zone === "rows" && row && !row.heading && row.key !== "more")
            out.push({
                glyph: "X",
                label: row.value === true ? "Disable" : "Enable",
                dim: row.dim === true
            });
        else if (sectionId === "launch" && zone === "rows" && row && row.entry)
            out.push({
                glyph: "X",
                label: "Remove"
            });
        else if (canHideJob)
            out.push({
                glyph: "X",
                label: "Hide progress"
            });
        out.push({
            glyph: "B",
            label: "Back"
        });
        var label = zone !== "rows" ? "OK" : !row || row.heading || row.type === "info" || row.type === "static" || row.disabled ? "OK" : row.type === "bool" ? "Toggle" : row.type === "radio" ? "Select" : row.type === "action" ? (sectionId === "doctor" && row.component ? "Install" : sectionId === "runners" && !row.runner ? "Options" : listForm !== null ? "Open" : "Select") : "Change";
        out.push({
            glyph: "A",
            label: label
        });
        return out;
    }

    function sectionIndex(id) {
        return Math.max(0, sections.map(function (s) {
            return s.id;
        }).indexOf(Sections.aliases[id] || id));
    }

    readonly property var partList: view.list
    readonly property var rows: view.rows
    // Entered from the cross, which is what Back returns to.
    property bool fromCross: false
    readonly property bool single: parts.length === 1

    function openSection(i) {
        section = i;
        roots.index = i;
        if (sections[i].id === "search") {
            openSearch();
            return;
        }
        if (sections[i].page) {
            shell.push(sections[i].page, {});
            return;
        }
        part = 0;
        partList.index = 0;
        level = "section";
        Qt.callLater(rows.reset);
        if (single)
            enterRows();
        else
            toParts();
    }

    function toParts() {
        zone = "parts";
        partList.forceActiveFocus();
    }

    function enterRows() {
        zone = "rows";
        rows.forceActiveFocus();
    }

    function back() {
        Sound.play("back");
        if (zone === "rows" && !single)
            toParts();
        else
            closeSection();
    }

    function closeSection() {
        if (fromCross) {
            page.closeRequested();
            return;
        }
        level = "root";
        roots.forceActiveFocus();
    }

    // The sub-section holding the first row that passes, open, the cursor on that row.
    function focusWhere(test) {
        for (var p = 0; p < parts.length; p++) {
            var at = parts[p].rows.findIndex(test);
            if (at < 0)
                continue;
            part = p;
            partList.index = p;
            enterRows();
            Qt.callLater(function () {
                rows.jumpTo(at);
            });
            return true;
        }
        return false;
    }

    // A search hit on this page: its section, the row revealed (the Advanced row opened when it sits behind it).
    function land(target) {
        var id = target.page === "section" ? target.id : target.page === "controller" ? "controllers" : target.page;
        if (target.page === "controller" && target.key) {
            shell.push("pages/ControllersPage.qml", {
                key: target.key
            });
            return;
        }
        openSection(sectionIndex(id));
        if (sections[sectionIndex(id)].page)
            return;
        enterRows();
        if (target.page === "launch" && target.key) {
            var i = launch.reveal(target.key, "");
            Qt.callLater(function () {
                focusWhere(function (r) {
                    return r.form === i;
                });
            });
        } else if (target.page === "themes" && (target.id || target.key)) {
            Qt.callLater(function () {
                focusWhere(function (r) {
                    return target.id ? r.theme === target.id : r.key === target.key;
                });
            });
        }
    }

    function openSearch() {
        Sound.play("ok");
        shell.push("pages/SettingsSearchPage.qml", {});
    }

    // Read from `section`: the derived `sectionId` is still stale inside onSectionChanged.
    function loadSection() {
        var id = sections[section].id;
        if (loaded[id] || !loaders[id])
            return;
        loaded[id] = true;
        loaders[id]();
    }

    onArgsChanged: {
        pads = args && args.pads === true;
        if (args && args.section) {
            fromCross = true;
            section = sectionIndex(args.section);
            roots.index = section;
            if (args.section !== "search")
                openSection(section);
        }
    }

    Component.onCompleted: {
        api.screens.search.sections = Sections.forSearch(api.system);
        roots.index = section;
        sources.load();
        loadSection();
    }

    onActiveFocusChanged: {
        if (!activeFocus || !reopen)
            return;
        var back = reopen;
        reopen = null;
        back.form.load();
        focusWhere(function (r) {
            return r[back.field] === back.id;
        });
    }

    readonly property var content: {
        if (sectionId === "search")
            return [];
        if (sectionId === "runners")
            return Forms.grouped(runners.groups, runners.rows, function (run, i, g) {
                return {
                    label: run.label,
                    type: "action",
                    action: run.runner ? "runner" : "component",
                    runner: run.runner || "",
                    component: run.component,
                    icon: run.icon,
                    iconSlot: true,
                    display: run.tag && run.tag !== "Updated" ? run.tag : run.display,
                    detail: run.detail,
                    dim: g.unavailable === true
                };
            });
        if (sectionId === "launch")
            return Forms.grouped(launch.groups, launch.rows, function (r, i) {
                return Object.assign(Details.withDetail(r, ""), {
                    form: i
                });
            });
        if (listForm !== null)
            return Forms.grouped(listForm.groups, listForm.rows, function (m, i) {
                if (m.key === "more")
                    return {
                        label: m.label,
                        type: "action",
                        key: "more",
                        addons: m.addons,
                        detail: m.detail,
                        form: i
                    };
                return {
                    label: m.label,
                    type: "action",
                    action: "module",
                    module: m.module,
                    value: m.value,
                    display: m.display,
                    opens: true,
                    warning: m.warning,
                    detail: (m.tag && !m.warning ? m.tag + " · " : "") + m.detail,
                    form: i,
                    dim: m.warning !== "" && m.value !== true
                };
            });
        if (sectionId === "updates") {
            var n = sources.updates.length;
            var games = gameUpdateRows();
            if (n === 0)
                return (games.behind ? [] : [
                        {
                            label: sources.busy ? "Checking…" : "No update available",
                            type: "info",
                            value: true,
                            display: "",
                            detail: ""
                        }
                    ]).concat(games.rows);
            return [
                {
                    label: "Update everything",
                    type: "action",
                    display: n + " pending",
                    action: "update-all",
                    detail: ""
                }
            ].concat(sources.updates.map(function (u, i) {
                return {
                    label: u.title,
                    type: "action",
                    display: (u.version ? u.version + " · " : "") + (u.date || ""),
                    action: "update",
                    row: i,
                    detail: ""
                };
            })).concat(games.rows);
        }
        if (sectionId === "doctor") {
            var checks = Forms.grouped(modulesForm.doctorGroups, modulesForm.doctor, function (c) {
                var ok = c.value === true;
                var fixable = !ok && c.component !== "";
                return {
                    label: c.label,
                    path: c.path || "",
                    type: fixable ? "action" : "info",
                    component: fixable ? c.component : "",
                    value: ok,
                    display: fixable ? "Install" : ok ? c.detail || "" : "",
                    detail: ok ? "" : c.detail || "",
                    fix: ok ? "" : c.fix || ""
                };
            });
            return checks.length > 0 ? checks : [
                {
                    label: "No checks yet",
                    type: "info",
                    value: true,
                    display: "",
                    detail: ""
                }
            ];
        }
        if (sectionId === "artwork") {
            var job = artJob;
            var missing = artworkOverview.rows.filter(function (r) {
                return r.slots.some(function (sl) {
                    return sl.kind === "missing";
                });
            });
            return [
                {
                    label: artFetching ? (job.cancelled ? "Stopping…" : "Stop fetching") : "Fetch missing art",
                    type: "action",
                    action: "artwork-fetch",
                    icon: "download",
                    display: artFetching ? (job.total > 0 ? (job.done + 1) + " of " + job.total : "") : artworkOverview.missingGames === 0 ? "Nothing missing" : Format.plural(artworkOverview.missingGames, "game", "games"),
                    disabled: !artFetching && artworkOverview.missingGames === 0,
                    detail: "Asks the stores, GOG GamesDB and libretro (and SteamGridDB with your key) for every game's missing covers, banners, backgrounds and logos."
                }
            ].concat(missing.length > 0 ? [
                {
                    heading: true,
                    part: true,
                    label: "Missing Art",
                    display: ""
                }
            ] : [], missing.map(function (r) {
                return {
                    label: r.title,
                    type: "action",
                    action: "artwork-game",
                    gameId: r.id,
                    display: "Missing: " + r.slots.filter(function (sl) {
                        return sl.kind === "missing";
                    }).map(function (sl) {
                        return sl.label;
                    }).join(", "),
                    detail: ""
                };
            }), [
                {
                    heading: true,
                    part: true,
                    label: "Every Game",
                    display: ""
                }
            ], artworkOverview.rows.map(function (r) {
                var mine = r.slots.filter(function (sl) {
                    return sl.kind !== "missing";
                }).length;
                return {
                    label: r.title,
                    type: "action",
                    action: "artwork-game",
                    gameId: r.id,
                    display: mine + " of " + r.slots.length,
                    detail: ""
                };
            }));
        }
        if (sectionId === "performance")
            return api.system.controls.map(function (c) {
                var toggle = c.kind === "toggle";
                return {
                    key: c.id,
                    label: c.label,
                    type: toggle ? "bool" : "enum",
                    value: toggle ? c.value === "on" : Controls.label(c),
                    display: Controls.label(c),
                    choices: toggle ? [] : Controls.labels(c),
                    action: "system",
                    control: c,
                    detail: c.detail
                };
            });
        if (sectionId === "accessibility")
            return [
                {
                    label: "Text Size",
                    key: "text_size",
                    type: "enum",
                    value: Accessibility.sizeLabel(api.theme.textSize),
                    display: Accessibility.sizeLabel(api.theme.textSize),
                    choices: Accessibility.labels(),
                    action: "text-size",
                    detail: Accessibility.TEXT_DETAIL
                },
                {
                    label: "High Contrast",
                    key: "high_contrast",
                    type: "bool",
                    action: "contrast",
                    value: api.theme.highContrast,
                    display: "",
                    detail: Accessibility.CONTRAST_DETAIL
                }
            ];
        if (sectionId === "network")
            return Radio.networkContent(wifi);
        if (sectionId === "bluetooth")
            return Radio.deviceContent(bt, pads);
        if (sectionId === "sound") {
            var outs = api.home.outputs.map(function (o) {
                return {
                    label: o.label,
                    type: "radio",
                    value: o.current,
                    path: o.device,
                    action: "output",
                    output: o.id,
                    detail: ""
                };
            });
            return outs.length > 0 ? outs : [
                {
                    label: "No output found",
                    type: "info",
                    value: false,
                    display: "PipeWire lists none",
                    detail: ""
                }
            ];
        }
        var looks = api.theme.themes;
        if (sectionId === "themes")
            return looks.map(function (t) {
                return {
                    label: t.name,
                    type: "radio",
                    value: t.id === api.theme.current,
                    swatch: t.ground,
                    swatchAccent: t.screenshot ? "" : t.accent,
                    swatchImage: t.screenshot,
                    action: "theme",
                    theme: t.id,
                    dim: t.unavailable !== "",
                    detail: t.unavailable ? "Can't be used: " + t.unavailable : t.detail || ""
                };
            }).concat([
                {
                    label: "Get more…",
                    type: "action",
                    key: "more",
                    addons: "theme",
                    detail: "Add-ons: themes others made"
                },
                {
                    label: api.theme.affiliation,
                    key: "affiliation",
                    type: "info",
                    wraps: true,
                    display: "",
                    detail: api.theme.trademarks
                },
                {
                    heading: true,
                    part: true,
                    label: "Wave",
                    display: ""
                }
            ]).concat(WaveSettings.choices.map(function (c) {
                var shown = c.labels[Math.max(0, c.values.indexOf(Theme[c.prop]))];
                return {
                    label: c.label,
                    key: c.key,
                    type: "enum",
                    value: shown,
                    display: shown,
                    action: "wave",
                    wave: c,
                    detail: c.detail
                };
            }), WaveSettings.switches.map(function (c) {
                return {
                    label: c.label,
                    key: c.key,
                    type: "bool",
                    value: Theme[c.prop],
                    display: "",
                    action: "wave-switch",
                    wave: c,
                    detail: c.detail
                };
            }), [
                {
                    label: "Restore Original Wave",
                    key: "wave_original",
                    type: "action",
                    action: "wave-restore",
                    detail: ""
                },
                {
                    heading: true,
                    part: true,
                    label: "Font",
                    display: ""
                },
                {
                    label: "Light font file",
                    key: "font_file",
                    type: "path",
                    action: "font",
                    value: api.theme.fontPath,
                    display: api.theme.fontPath ? api.theme.fontPath.split("/").pop() : api.theme.boldFontPath ? "Same as bold" : "Bundled (Hind Light)",
                    detail: "A .ttf you own, such as the console's SST Light; applies at once."
                },
                {
                    label: "Bold font file",
                    key: "font_bold_file",
                    type: "path",
                    action: "font-bold",
                    value: api.theme.boldFontPath,
                    display: api.theme.boldFontPath ? api.theme.boldFontPath.split("/").pop() : api.theme.fontPath ? "Same as light" : "Bundled (Hind SemiBold)",
                    detail: "Its pair, such as SST Bold, for buttons, card titles and the current tab."
                },
                {
                    heading: true,
                    part: true,
                    label: "Sounds",
                    display: ""
                },
                {
                    label: "Sound folder",
                    key: "sound_dir",
                    type: "path",
                    action: "sounds",
                    value: api.theme.soundsPath,
                    display: api.theme.soundsPath ? api.theme.soundsPath.split("/").pop() + " · " + Object.keys(api.theme.soundFiles).length + " sounds" : "Bundled",
                    detail: "WAVs named ok.wav, tick.wav, boot.wav… replace the bundled ones."
                },
                {
                    label: "Home screen music",
                    key: "home_music",
                    type: "bool",
                    action: "home-music",
                    value: api.theme.homeMusic,
                    display: "",
                    detail: ""
                },
                {
                    heading: true,
                    part: true,
                    label: "Startup",
                    display: ""
                },
                {
                    label: "Startup animation",
                    key: "boot_intro",
                    type: "bool",
                    action: "boot",
                    value: api.theme.bootIntro,
                    display: "",
                    detail: "The Universe mark when the launcher starts full screen; any button skips it."
                }
            ]);
        if (sectionId === "security")
            return [
                {
                    label: api.lock.pinSet ? "Change PIN" : "Set PIN",
                    key: "pin",
                    type: "action",
                    action: api.lock.pinSet ? "Change" : "Set",
                    display: "",
                    detail: "Six digits asked when the Universe session starts, after sleep, and from the power menu's Lock."
                }
            ].concat(api.lock.pinSet ? [
                {
                    label: "Remove PIN",
                    key: "remove_pin",
                    type: "action",
                    action: "Remove",
                    display: "",
                    detail: ""
                }
            ] : []);
        if (sectionId === "about")
            return [
                {
                    label: "Universe",
                    key: "version",
                    type: "action",
                    action: "Open",
                    display: api.universe.version() || "development build",
                    detail: ""
                },
                {
                    label: "Look",
                    type: "static",
                    display: api.theme.name,
                    detail: ""
                },
                {
                    label: "Library",
                    type: "static",
                    display: api.allGames.count + (api.allGames.count === 1 ? " game" : " games"),
                    detail: ""
                },
                {
                    label: "What's New",
                    key: "changelog",
                    type: "action",
                    action: "Open",
                    display: api.screens.changelog.releases.length > 0 ? api.screens.changelog.releases[0].version : "",
                    detail: "What changed in each version, newest first."
                },
                {
                    label: "Show what's new after an update",
                    key: "whats_new",
                    type: "bool",
                    value: api.screens.changelog.opensAfterUpdate,
                    display: "",
                    detail: "Opens once, on the first start after an update."
                },
                {
                    heading: true,
                    part: true,
                    label: "Setup and Power",
                    display: ""
                },
                {
                    label: "First-run setup",
                    key: "setup",
                    type: "action",
                    action: "Run again",
                    display: "",
                    detail: "What other launchers hold, your stores, a few choices."
                },
                {
                    label: "Power",
                    key: "power",
                    type: "action",
                    icon: "power",
                    display: "",
                    detail: api.system.steam ? "Back to Steam, whose menu has the power options." : (api.system.session ? "Log out" : "Quit Universe") + ", or rest, restart or turn off the machine."
                }
            ];
        return [];
    }

    readonly property var parts: Forms.parts(content, current.first || current.label)
    readonly property var partRows: parts[Math.max(0, Math.min(part, parts.length - 1))].rows

    // A store's own games are its rows above: these are the ones updated by hand.
    function gameUpdateRows() {
        var rows = [], behind = false;
        updates.groups.forEach(function (g) {
            var shown = g.rows.map(function (i) {
                return updates.rows[i];
            }).filter(function (r) {
                return r.gameId && r.how !== "apply";
            });
            if (shown.length === 0)
                return;
            behind = behind || !g.advanced;
            rows.push({
                heading: true,
                label: g.advanced ? "Can't Check" : "Updated by Hand",
                display: ""
            });
            shown.forEach(function (r) {
                rows.push({
                    label: r.label,
                    type: r.type,
                    action: r.type === "action" ? "game-update" : "",
                    gameId: r.gameId,
                    confirm: r.confirm,
                    display: r.display,
                    detail: r.detail || ""
                });
            });
        });
        if (updates.hasAdvanced)
            rows.push({
                label: updates.showAdvanced ? "Hide the Games Universe Can't Check" : "Show the Games Universe Can't Check",
                type: "action",
                action: "game-unsure",
                display: "",
                detail: "Games whose files don't say which build they are"
            });
        return {
            rows: rows,
            behind: behind
        };
    }

    function askLatest(row) {
        Sound.play("ok");
        shell.dialogAsk({
            message: row.confirm.message,
            detail: row.confirm.detail,
            buttons: ["Not Sure", "It's the Latest"],
            index: 1
        }, function (i) {
            if (i === 1)
                api.updateGame(row.gameId);
        });
    }

    // The wave behind the panel shows each choice as the cursor reaches it.
    function pickWave(c) {
        var was = Math.max(0, c.values.indexOf(Theme[c.prop]));
        Sound.play("ok");
        shell.showMenu({
            title: c.label,
            index: was,
            items: c.labels.map(function (label, i) {
                return {
                    label: label,
                    check: i === was
                };
            }),
            preview: function (i) {
                Theme[c.prop] = c.values[i];
            }
        }, function (i) {
            Theme.setWave(c.prop, c.key, c.values[i >= 0 ? i : was]);
        });
    }

    function activate(index, row) {
        if (sectionId === "security") {
            Sound.play("ok");
            api.lock.ask(row.label, row.key === "remove_pin" ? "remove" : api.lock.pinSet ? "change" : "set");
        } else if (sectionId === "about" && (row.key === "changelog" || row.key === "version")) {
            Sound.play("ok");
            shell.push("pages/ChangelogPage.qml", {});
        } else if (sectionId === "about" && row.key === "whats_new") {
            Sound.play("select");
            api.screens.changelog.opensAfterUpdate = !row.value;
        } else if (sectionId === "about" && row.key === "setup") {
            Sound.play("ok");
            shell.push("pages/OnboardingPage.qml", {});
        } else if (sectionId === "about" && row.key === "power") {
            Sound.play("ok");
            shell.askPower();
        } else if (sectionId === "launch" && row.map === true) {
            Sound.play("ok");
            Forms.addEntry(shell, row, function (name, value) {
                launch.setMapEntry(row.form, name, value);
            });
        } else if (sectionId === "runners" && !row.runner) {
            shell.componentOptions(row.component, row.label);
        } else if (sectionId === "doctor" && row.component) {
            Sound.play("ok");
            var ask = components.question(row.component);
            shell.dialogAsk({
                message: ask ? ask.message : "Install " + row.label + "?",
                detail: ask ? ask.detail : "",
                buttons: ["Not Now", "Install"]
            }, function (i) {
                if (i === 1)
                    Sound.play(components.installById(row.component) ? "ok" : "edge");
            });
        } else if (sectionId === "runners") {
            Sound.play("ok");
            reopen = {
                form: runners,
                field: "runner",
                id: row.runner
            };
            shell.push("pages/FormPage.qml", {
                runner: row.runner
            });
        } else if (sectionId === "launch") {
            if (row.type === "bool") {
                launch.toggle(row.form);
                Sound.play("select");
            } else {
                rows.edit(row, function (value) {
                    launch.setValue(row.form, value);
                });
            }
        } else if (row.key === "more") {
            shell.play("ok");
            shell.push("pages/FormPage.qml", {
                addons: row.addons
            });
        } else if (sectionId === "modules") {
            Sound.play("ok");
            reopen = {
                form: modulesForm,
                field: "module",
                id: row.module
            };
            shell.push("pages/FormPage.qml", {
                module: row.module
            });
        } else if (sectionId === "sources") {
            Sound.play("ok");
            reopen = {
                form: sourceList,
                field: "module",
                id: row.module
            };
            shell.push("pages/FormPage.qml", {
                source: row.module
            });
        } else if (sectionId === "updates" && row.action === "game-unsure") {
            Sound.play("select");
            updates.showAdvanced = !updates.showAdvanced;
        } else if (sectionId === "updates" && row.action === "game-update") {
            askLatest(row);
        } else if (sectionId === "updates") {
            Sound.play("ok");
            if (row.action === "update-all")
                sources.updateAll();
            else
                sources.update(row.row);
        } else if (row.action === "artwork-fetch") {
            if (artFetching)
                artworkOverview.cancelRefresh() ? Sound.play("back") : Sound.play("edge");
            else {
                Sound.play("ok");
                artworkOverview.refreshAll();
            }
        } else if (row.action === "artwork-game") {
            Sound.play("ok");
            shell.push("pages/ArtworkPage.qml", {
                gameId: row.gameId
            });
        } else if (row.action === "system") {
            if (row.type === "bool") {
                Sound.play("select");
                api.system.set(row.key, row.value ? "off" : "on");
            } else {
                rows.edit(row, function (label) {
                    var at = row.choices.indexOf(label);
                    if (at >= 0)
                        api.system.set(row.key, Controls.values(row.control)[at]);
                });
            }
        } else if (row.action === "output") {
            Sound.play(row.value ? "edge" : "select");
            if (!row.value)
                api.home.setOutput(row.output);
        } else if (row.action === "theme" && row.dim) {
            Sound.play("edge");
        } else if (row.action === "theme") {
            Sound.play("select");
            var id = row.theme;
            // The new look replaces this tree: let the press finish first.
            Qt.callLater(function () {
                api.theme.set(id);
            });
        } else if (row.action === "font") {
            rows.edit(row, function (path) {
                api.theme.fontPath = path;
            });
        } else if (row.action === "font-bold") {
            rows.edit(row, function (path) {
                api.theme.boldFontPath = path;
            });
        } else if (row.action === "sounds") {
            rows.edit(row, function (path) {
                api.theme.soundsPath = path;
            });
        } else if (row.action === "wave") {
            pickWave(row.wave);
        } else if (row.action === "wave-switch") {
            Sound.play("select");
            Theme.setWave(row.wave.prop, row.wave.key, !row.value);
        } else if (row.action === "wave-restore") {
            Sound.play("ok");
            WaveSettings.choices.forEach(function (c) {
                Theme.setWave(c.prop, c.key, c.values[0]);
            });
            WaveSettings.switches.forEach(function (c) {
                Theme.setWave(c.prop, c.key, c.normal);
            });
        } else if (row.action === "text-size") {
            rows.edit(row, function (label) {
                api.theme.textSize = Accessibility.sizeId(label);
            });
        } else if (row.action === "contrast") {
            Sound.play("select");
            api.theme.highContrast = !row.value;
        } else if (row.action === "home-music") {
            Sound.play("select");
            api.theme.homeMusic = !row.value;
        } else if (row.action === "boot") {
            Sound.play("select");
            api.theme.bootIntro = !row.value;
        } else if (row.action === "wifi") {
            Sound.play(wifi.setEnabled(!row.value) ? "select" : "edge");
        } else if (row.action === "network") {
            Radio.joinNetwork(shell, wifi, row, page.play);
        } else if (row.action === "check") {
            Sound.play(wifi.check() ? "ok" : "edge");
        } else if (row.action === "bt-power") {
            Sound.play(bt.setPowered(!row.value) ? "select" : "edge");
        } else if (row.action === "device") {
            Radio.device(shell, bt, row, page.play);
        }
    }

    function toggleModule() {
        var row = rows.currentRow;
        if (listForm === null || zone !== "rows" || !row || row.heading || row.dim === true || row.key === "more") {
            Sound.play("edge");
            return;
        }
        Sound.play("select");
        toggled = row.module;
        listForm.toggle(row.form);
    }

    // The entry X just turned on or off: it moves to the other group, and the cursor goes with it.
    property string toggled: ""

    Connections {
        target: page.listForm
        ignoreUnknownSignals: true
        function onRowsChanged() {
            var id = page.toggled;
            page.toggled = "";
            if (id !== "")
                Qt.callLater(function () {
                    page.focusWhere(function (r) {
                        return r.action === "module" && r.module === id;
                    });
                });
        }
    }

    function refreshNow() {
        var f = refreshers[sectionId];
        if (f) {
            Sound.play("ok");
            f();
        } else if (sectionId === "launch" && launch.hasAdvanced) {
            Sound.play("select");
            launch.showAdvanced = !launch.showAdvanced;
        } else
            Sound.play("edge");
    }

    // X on the Launch section: a variable's row goes out of its map.
    function removeEntry() {
        var row = rows.currentRow;
        if (sectionId !== "launch" || zone !== "rows" || !row || !row.entry || !launch.resettable(row)) {
            Sound.play("edge");
            return;
        }
        Sound.play(launch.reset(row.form) ? "select" : "edge");
    }

    // A section opens with its Advanced row closed.
    onSectionChanged: {
        launch.showAdvanced = false;
        loadSection();
    }
    onPartChanged: Qt.callLater(rows.reset)

    Connections {
        target: page.sources
        function onMessage(text) {
            page.shell.showToast(text);
        }
    }

    Connections {
        target: page.artworkOverview
        function onMessage(text) {
            page.shell.showToast(text);
        }
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (page.level === "root") {
            if (api.keys.isCancel(event)) {
                event.accepted = true;
                Sound.play("back");
                page.closeRequested();
            }
            return;
        }
        if (api.keys.isCancel(event)) {
            event.accepted = true;
            page.back();
        } else if (api.keys.isFilters(event)) {
            event.accepted = true;
            page.refreshNow();
        } else if (api.keys.isDetails(event) && page.listForm !== null) {
            event.accepted = true;
            page.toggleModule();
        } else if (api.keys.isDetails(event) && page.sectionId === "launch") {
            event.accepted = true;
            page.removeEntry();
        } else if (api.keys.isDetails(event) && page.canHideJob) {
            event.accepted = true;
            page.hideJob();
        }
    }

    function hideJob() {
        Sound.play("select");
        components.hideJob();
    }

    Item {
        id: rootLayer

        anchors.fill: parent
        opacity: page.level === "root" ? 1 : 0
        visible: opacity > 0.01

        Trail {
            icon: "tools"
        }

        XColumn {
            id: roots

            objectName: "rootList"
            anchors.fill: parent
            anchorX: Theme.dp(565)
            restIcon: 22
            onIcon: 44
            titleGap: 60
            aboveY: Theme.dp(330)
            menuKeys: false
            focus: page.level === "root"
            entries: page.sections.map(function (s) {
                return {
                    title: s.label,
                    desc: s.detail || "",
                    icon: "wrench"
                };
            })

            onIndexChanged: if (page.level === "root" && index !== page.section)
                page.section = index
            onActivated: i => {
                Sound.play("ok");
                page.openSection(i);
            }
            onEscapedLeft: {
                Sound.play("back");
                page.closeRequested();
            }
        }
    }

    Levels {
        id: view

        visible: page.level === "section"
        icon: page.current.icon
        badge: "wrench"
        inRows: page.zone === "rows"
        list.objectName: "partList"
        list.focus: page.level === "section" && page.zone === "parts"
        list.entries: page.parts.map(function (p) {
            return {
                title: p.label,
                value: p.detail || "",
                icon: "wrench"
            };
        })
        list.onIndexChanged: if (list.index !== page.part)
            page.part = list.index
        rows.shell: page.shell
        rows.model: page.partRows
        rows.focus: page.level === "section" && page.zone === "rows"
        rows.onActivatedRow: function (index, row) {
            page.activate(index, row);
        }

        onListActivated: {
            Sound.play("ok");
            page.enterRows();
        }
        onPointedList: page.zone = "parts"
        onPointedRows: page.zone = "rows"
        onWentBack: page.back()
    }

    JobLine {
        id: jobLine
        x: Theme.dp(96)
        y: Theme.dp(72)
        width: Theme.dp(460)
        visible: page.level === "section" && job !== null && job !== undefined
        job: page.sectionId === "artwork" ? page.artJob : page.componentsBar ? page.components.job : page.sources.job
        closable: page.componentsBar
        onCloseRequested: page.hideJob()
    }
}
