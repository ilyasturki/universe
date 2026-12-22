import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit
import "../../core" as Base
import "../../core/Format.js" as Format
import "../../ui/Controls.js" as Controls
import "../pages/Entries.js" as Entries

FocusScope {
    id: xmb
    objectName: "inGameXmb"

    // A launch the core has not made a session of yet stands in: its id and title alone.
    readonly property var session: api.universe.currentSession || api.home.pending
    readonly property var game: session ? api.allGames.byId(session.id) : null
    readonly property bool open: api.home.open
    readonly property bool loading: api.home.loading
    property bool hidden: false
    readonly property bool shown: open && !hidden
    readonly property bool menuUp: panel.open
    property bool tracksAchievements: true
    readonly property bool listsAchievements: !loading && tracksAchievements && game !== null && game.achievementsTotal > 0
    property var vals: ({})
    property var nextUp: null
    property real elapsed: 0
    property string picked: ""
    property int cursor: 0
    onCursorChanged: if (column && column.index !== cursor)
        column.jumpTo(cursor)
    onColumnChanged: if (column)
        cursor = column.index

    readonly property var categories: {
        var out = [
            {
                key: "power",
                icon: "power",
                title: "Power"
            },
            {
                key: "settings",
                icon: "tools",
                title: "Settings"
            }
        ];
        if (!loading)
            out.push({
                key: "photo",
                icon: "camera",
                title: "Photo"
            });
        out.push({
            key: "game",
            icon: "pad",
            title: "Game"
        });
        if (listsAchievements)
            out.push({
                key: "trophies",
                icon: "cup",
                title: "Trophies"
            });
        return out;
    }
    property int cat: 0
    property real catPos: cat
    Behavior on catPos {
        id: catEase
        NumberAnimation {
            duration: Theme.durSlide
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.slide
        }
    }
    readonly property var column: {
        var slot = columns.count > cat ? columns.itemAt(cat) : null;
        return slot ? slot.item : null;
    }

    readonly property var entries: ({
            power: powerEntries(),
            settings: settingEntries(vals, picked),
            photo: photoEntries(api.screens.shots.rows, api.screens.thumbs.version),
            game: gameEntries(elapsed, nextUp),
            trophies: trophyEntries(api.screens.dockAchievements.rows)
        })

    function powerEntries() {
        var can = api.system.actions;
        var out = [
            {
                key: "home",
                icon: "users",
                title: "Go to the Home Menu",
                desc: "The game keeps running",
                first: true
            }
        ];
        if (can.indexOf("suspend") >= 0)
            out.push({
                key: "suspend",
                icon: "power",
                title: "Enter Rest Mode"
            });
        if (can.indexOf("power_off") >= 0)
            out.push({
                key: "power_off",
                icon: "power",
                title: "Turn Off System"
            });
        if (can.indexOf("reboot") >= 0)
            out.push({
                key: "reboot",
                icon: "refresh",
                title: "Restart"
            });
        return out;
    }

    function onOff(on) {
        return on ? "On" : "Off";
    }

    function outputName(id) {
        var o = api.home.outputs.filter(function (x) {
            return x.id === id;
        })[0];
        return o ? o.label : "None";
    }

    function stepped(entry, held) {
        entry.steps = true;
        if (held === entry.key) {
            entry.value = "◂  " + entry.value + "  ▸";
            entry.desc = "Left and Right change it, × " + (entry.key === "vol" ? "mutes" : "lists the choices");
        }
        return entry;
    }

    function settingEntries(v, held) {
        var out = [stepped({
                key: "vol",
                icon: v.mute ? "mute" : "sound",
                title: "Volume",
                value: v.mute ? "Muted" : (v.vol || 0) + "%",
                bar: (v.vol || 0) / 100,
                level: true,
                hushed: v.mute === true
            }, held)];
        if (api.home.outputs.length > 1)
            out.push({
                key: "output",
                icon: "sound",
                title: "Audio Output",
                value: outputName(v.output)
            });
        if (loading)
            return out;
        out.push({
            key: "hud",
            icon: "chart",
            title: "Performance Overlay",
            value: onOff(v.hud)
        }, stepped({
            key: "fps",
            icon: "screen",
            title: "Frame Rate Limit",
            value: v.fps === "auto" ? "Auto" : v.fps === "none" ? "None" : String(v.fps || "")
        }, held), {
            key: "filter",
            icon: "screen",
            title: "Upscaling Filter",
            value: filters.names[Math.max(0, filters.values.indexOf(v.filter || ""))]
        });
        if (v.filter === "fsr" || v.filter === "nis")
            out.push(stepped({
                key: "sharp",
                icon: "screen",
                title: "Sharpness",
                value: sharpness.names[Math.max(0, sharpness.values.indexOf(v.sharp || ""))]
            }, held));
        api.system.controls.forEach(function (c) {
            var entry = {
                key: "sys_" + c.id,
                sys: c.id,
                icon: "sliders",
                title: c.label,
                value: Controls.label(c, v["sys_" + c.id])
            };
            out.push(c.kind === "toggle" ? entry : stepped(entry, held));
        });
        if (api.home.pausable)
            out.push({
                key: "pause",
                icon: "pause",
                title: "Pause on HOME",
                value: onOff(v.pause)
            });
        api.screens.controller.devices.forEach(function (d) {
            out.push({
                key: "pad:" + d.id,
                pad: d.id,
                icon: "pad",
                title: d.name,
                value: "Reconnect"
            });
        });
        out.push({
            key: "controller",
            icon: "wrench",
            title: "Controller Settings"
        });
        return out;
    }

    function photoEntries(rows, version) {
        var out = [
            {
                key: "shot",
                icon: "camera",
                title: "Take Screenshot",
                first: true
            }
        ];
        return out.concat(rows.map(function (r, i) {
            var thumb = r.thumb ? api.screens.thumbs.url(r.thumb) : "";
            return {
                key: r.url,
                at: i,
                icon: "camera",
                picture: thumb !== "" ? thumb : r.url,
                wide: true,
                title: r.dateText || "Screenshot"
            };
        }));
    }

    function gameEntries(seconds, journal) {
        if (!session)
            return [];
        var state = loading ? "Loading" : (api.home.paused ? "Paused" : "Playing") + "   " + Format.clockTime(seconds);
        var out = [
            {
                key: "resume",
                icon: "pad",
                picture: game ? Entries.picture(game) : "",
                wide: true,
                title: session.title || "",
                desc: state,
                first: true
            }
        ];
        out.push({
            key: "quit",
            icon: "stop",
            title: "Quit Game"
        });
        if (loading)
            return out;
        out.push({
            key: "details",
            icon: "disk",
            title: "Information"
        }, {
            key: "ask",
            icon: "ask",
            title: "Ask About the Game"
        });
        if (journal)
            out.push({
                key: "journal",
                icon: "book",
                title: "Next Up",
                desc: journal.next_up
            });
        return out;
    }

    function trophyEntries(rows) {
        return rows.map(function (r, i) {
            return {
                key: "trophy:" + i,
                icon: r.unlocked ? "cup" : "lock",
                picture: r.icon || "",
                title: r.name,
                desc: r.description || "",
                value: r.unlocked ? r.dateText || "Earned" : "",
                dim: false,
                faded: !r.unlocked
            };
        });
    }

    readonly property var filters: ({
            values: ["", "linear", "nearest", "fsr", "nis", "pixel"],
            names: ["Default", "Linear", "Nearest", "FSR", "NIS", "Pixel"]
        })
    readonly property var sharpness: ({
            values: ["", "0", "2", "5", "10", "15", "20"],
            names: ["Default", "0, sharpest", "2", "5", "10", "15", "20, softest"]
        })

    // Slot results are not bindings: reread on open, then patched by the change that was just made.
    function refresh() {
        tracksAchievements = !game || (api.universe.sourceSettingsOf(game.source, game.id) || {}).achievements !== false;
        var rt = api.home.runtime();
        var v = {
            vol: api.home.volumePercent,
            mute: api.home.muted,
            output: currentOutput(),
            hud: rt.mangohud === true,
            fps: rt.fps_limit || "auto",
            filter: rt.gamescope_filter || "",
            sharp: rt.gamescope_sharpness === undefined || rt.gamescope_sharpness === null ? "" : String(rt.gamescope_sharpness),
            pause: api.home.pauseOnHome
        };
        api.system.controls.forEach(function (c) {
            v["sys_" + c.id] = c.value;
        });
        vals = v;
        nextUp = session && session.id ? (api.universe.journal(session.id) || []).filter(function (e) {
            return e.next_up;
        })[0] || null : null;
    }

    function patch(key, value) {
        var v = Object.assign({}, vals);
        v[key] = value;
        vals = v;
    }

    function currentOutput() {
        var on = api.home.outputs.filter(function (o) {
            return o.current;
        })[0];
        return on ? on.id : "";
    }

    function tick() {
        var started = session && session.started_at ? Date.parse(session.started_at) : NaN;
        elapsed = isNaN(started) ? 0 : (Date.now() - started) / 1000;
    }

    function goTo(key) {
        var i = categories.map(function (c) {
            return c.key;
        }).indexOf(key);
        catEase.enabled = false;
        cat = Math.max(0, i);
        catEase.enabled = true;
    }

    function move(d, held) {
        var next = cat + d;
        if (next < 0 || next >= categories.length) {
            if (!held)
                Sound.play("edge");
            return;
        }
        picked = "";
        Sound.play("tick");
        cat = next;
        Qt.callLater(focusColumn);
    }

    function focusColumn() {
        if (open && column && !panel.open && !confirm.open && !viewer.open)
            column.forceActiveFocus();
    }

    function close() {
        Sound.play("back");
        api.home.closeDock();
    }

    function ask(spec, done) {
        confirm.show(spec, function (i) {
            xmb.focusColumn();
            if (i === 1)
                done();
        });
    }

    function leaving(message, button, action) {
        ask({
            message: message,
            detail: (session ? session.title + " will be closed. " : "") + "Unsaved progress will be lost.",
            buttons: ["Cancel", button],
            danger: 1,
            index: 0
        }, action);
    }

    function choose(title, names, at, alt, done) {
        Sound.play("panel");
        panel.show({
            title: title,
            index: at,
            alt: alt,
            items: names.map(function (name, i) {
                return {
                    label: name,
                    check: i === at
                };
            })
        }, function (i, all) {
            xmb.focusColumn();
            if (i >= 0)
                done(i, all);
        });
    }

    function setControl(entry) {
        var control = api.system.control(entry.sys);
        var values = Controls.values(control);
        choose(control.label, Controls.labels(control), Math.max(0, values.indexOf(String(vals[entry.key]))), session && session.id ? "Apply to All Games" : "", function (i, all) {
            patch(entry.key, values[i]);
            if (all) {
                api.system.setAll(session.id, entry.sys, values[i]);
                Base.Notices.show(control.label + " is now " + Controls.label(control, values[i]) + " for all games without their own");
            } else {
                api.system.setFor(session ? session.id : "", entry.sys, values[i]);
            }
        });
    }

    function setRuntime(key, runtime, title, values, names) {
        choose(title, names, Math.max(0, values.indexOf(vals[key])), "", function (i) {
            api.home.setRuntime(runtime, values[i]);
            patch(key, values[i]);
        });
    }

    function runtimeChoices(key) {
        if (key === "sharp")
            return {
                runtime: "gamescope_sharpness",
                title: "Sharpness",
                values: sharpness.values,
                names: sharpness.names
            };
        var limits = api.home.launchChoices("fps_limit");
        return {
            runtime: "fps_limit",
            title: "Frame Rate Limit",
            values: limits,
            names: limits.map(function (v) {
                return v === "auto" ? "Auto" : v === "none" ? "None" : v;
            })
        };
    }

    function step(d) {
        if (picked === "vol") {
            api.home.volume(d > 0 ? "up" : "down", 0);
            return;
        }
        var key = picked, was = vals[key], to;
        if (key.indexOf("sys_") === 0) {
            var id = key.substring(4);
            to = Controls.stepped(api.system.control(id), was, d);
            if (to !== was)
                api.system.setFor(session ? session.id : "", id, to);
        } else {
            var c = runtimeChoices(key);
            to = c.values[Math.max(0, Math.min(c.values.length - 1, Math.max(0, c.values.indexOf(was)) + d))];
            if (to !== was)
                api.home.setRuntime(c.runtime, to);
        }
        if (to === was) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        patch(key, to);
    }

    function scoped(entry) {
        return !!entry && (entry.key === "pause" || (!!entry.sys && !!session && !!session.id));
    }

    function allGames(entry) {
        var shown;
        if (entry.sys) {
            var control = api.system.control(entry.sys);
            api.system.setAll(session.id, entry.sys, vals[entry.key]);
            shown = Controls.label(control, vals[entry.key]);
        } else if (api.home.setLaunchValueAll("pause_on_home", vals.pause ? "true" : "false")) {
            shown = onOff(vals.pause).toLowerCase();
        } else {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        Base.Notices.show(entry.title + " is now " + shown + " for all games without their own");
    }

    function activate(entry) {
        if (entry.steps && picked !== entry.key) {
            picked = entry.key;
            Sound.play("select");
            return;
        }
        if (entry.sys) {
            setControl(entry);
            return;
        }
        if (entry.pad !== undefined) {
            Sound.play("ok");
            api.screens.controller.reconnect(entry.pad);
            return;
        }
        if (entry.at !== undefined) {
            Sound.play("ok");
            viewer.images = api.screens.shots.rows.map(function (r) {
                return r.url;
            });
            viewer.show(entry.at);
            return;
        }
        switch (entry.key) {
        case "resume":
            close();
            break;
        case "home":
            Sound.play("home");
            api.home.toLauncher();
            break;
        case "ask":
            api.ask.openPanel();
            break;
        case "details":
        case "journal":
        case "controller":
            Sound.play("ok");
            api.home.toLauncher(entry.key);
            break;
        case "quit":
            ask({
                message: "Do you want to quit the game?",
                detail: "Unsaved progress will be lost.",
                buttons: ["No", "Yes"],
                index: 0
            }, function () {
                api.home.stop();
            });
            break;
        case "suspend":
            Sound.play("ok");
            api.home.closeDock();
            api.system.run("suspend");
            break;
        case "power_off":
            leaving("Do you want to turn off the system?", "Turn Off", function () {
                Base.Notices.show("Turning off…", "power");
                api.system.run("power_off");
            });
            break;
        case "reboot":
            leaving("Do you want to restart the system?", "Restart", function () {
                Base.Notices.show("Restarting…", "power");
                api.system.run("reboot");
            });
            break;
        case "shot":
            Sound.play("ok");
            hidden = true;
            shotTimer.restart();
            break;
        case "vol":
            api.home.volume("mute", 0);
            Sound.play("select");
            break;
        case "output":
            var outputs = api.home.outputs;
            choose("Audio Output", outputs.map(function (o) {
                return o.label;
            }), Math.max(0, outputs.map(function (o) {
                return o.id;
            }).indexOf(vals.output)), "", function (i) {
                patch("output", outputs[i].id);
                api.home.setOutput(outputs[i].id);
            });
            break;
        case "hud":
            Sound.play("select");
            api.home.setRuntime("mangohud", vals.hud ? "false" : "true");
            patch("hud", !vals.hud);
            break;
        case "pause":
            Sound.play("select");
            api.home.setPauseOnHome(!vals.pause);
            break;
        case "fps":
        case "sharp":
            var c = runtimeChoices(entry.key);
            setRuntime(entry.key, c.runtime, c.title, c.values, c.names);
            break;
        case "filter":
            setRuntime("filter", "gamescope_filter", "Upscaling Filter", filters.values, filters.names);
            break;
        default:
            Sound.play("edge");
        }
    }

    function gameOptions(entry) {
        if (!entry || entry.key !== "resume") {
            Sound.play("edge");
            return;
        }
        Sound.play("panel");
        var items = [
            {
                label: "Resume",
                key: "resume"
            },
            {
                label: "Quit Game",
                key: "quit"
            }
        ];
        if (!loading)
            items.push({
                label: "Information",
                key: "details",
                gap: true
            });
        panel.show({
            items: items
        }, function (i) {
            xmb.focusColumn();
            if (i >= 0)
                xmb.activate(items[i]);
        });
    }

    onOpenChanged: {
        if (open) {
            hidden = false;
            picked = "";
            goTo("game");
            refresh();
            tick();
            if (session && session.id) {
                api.screens.shots.load(session.id);
                if (listsAchievements)
                    api.screens.dockAchievements.load(session.id);
            }
            api.home.volume("get", 0);
            api.home.loadOutputs();
            Sound.play("home");
            for (var i = 0; i < columns.count; i++) {
                var slot = columns.itemAt(i);
                if (slot.item)
                    slot.item.jumpTo(0);
            }
            forceActiveFocus();
            Qt.callLater(focusColumn);
        } else {
            panel.finish(-1);
            confirm.finish(-1);
            viewer.open = false;
            api.screens.dockAchievements.unload();
        }
    }

    onLoadingChanged: goTo("game")

    Keys.onPressed: function (event) {
        if (!open) {
            event.accepted = false;
            return;
        }
        event.accepted = true;
        if (event.isAutoRepeat)
            return;
        if (api.keys.isCancel(event)) {
            if (picked !== "") {
                Sound.play("back");
                picked = "";
            } else {
                close();
            }
        }
    }

    Connections {
        target: api.home
        function onVolumeChanged() {
            xmb.patch("vol", api.home.volumePercent);
            xmb.patch("mute", api.home.muted);
        }
        function onOutputsChanged() {
            xmb.patch("output", xmb.currentOutput());
        }
        function onChanged() {
            if (xmb.open && xmb.vals.pause !== api.home.pauseOnHome)
                xmb.patch("pause", api.home.pauseOnHome);
        }
        function onScreenshotGrabbed() {
            if (xmb.open)
                xmb.hidden = false;
        }
        function onScreenshotTaken(path) {
            if (!xmb.open)
                return;
            xmb.hidden = false;
            if (path && xmb.session)
                api.screens.shots.load(xmb.session.id);
        }
    }

    Timer {
        running: xmb.shown
        interval: 1000
        repeat: true
        onTriggered: xmb.tick()
    }

    // The grab waits for the cross to have left the frame.
    Timer {
        id: shotTimer
        interval: 260
        onTriggered: api.home.screenshot()
    }

    Binding {
        target: Theme
        property: "vscale"
        value: xmb.height / 1080
        when: xmb.height > 0
        restoreMode: Binding.RestoreNone
    }

    Rectangle {
        id: dim

        anchors.fill: parent
        color: "black"
        // gamescope blends in linear light: the game's white is left at 13 %.
        opacity: xmb.shown ? 0.985 : 0

        Behavior on opacity {
            SequentialAnimation {
                NumberAnimation {
                    duration: 133
                }
                ScriptAction {
                    script: if (!xmb.open)
                        api.home.dockClosed()
                }
            }
        }

        TapHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            gesturePolicy: TapHandler.ReleaseWithinBounds
            onTapped: xmb.close()
        }
    }

    Item {
        id: cross

        anchors.fill: parent
        opacity: !xmb.shown ? 0 : confirm.open ? 0.15 : 1
        visible: opacity > 0.001

        Behavior on opacity {
            SequentialAnimation {
                PauseAnimation {
                    duration: xmb.shown && !confirm.open ? 133 : 0
                }
                NumberAnimation {
                    duration: confirm.open ? Theme.durDialog : xmb.shown ? 400 : 133
                }
            }
        }

        Repeater {
            id: columns

            model: xmb.categories.length

            Loader {
                id: slot

                required property int index
                readonly property real o: index - xmb.catPos
                readonly property string key: xmb.categories[index] ? xmb.categories[index].key : ""

                anchors.fill: parent
                opacity: Math.max(0, 1 - Math.abs(o))
                visible: opacity > 0
                focus: index === xmb.cat

                sourceComponent: KeptColumn {
                    focus: true
                    list: xmb.entries[slot.key] || []
                    stepY: Theme.rowStep(Theme.itemStep)
                    aboveY: Theme.dp(Theme.itemAbove)
                    anchorX: row.xAt(slot.o)
                    restTitles: slot.key !== "photo"
                    lit: slot.index === xmb.cat
                    menued: lit && xmb.menuUp
                    empty: slot.key === "trophies" ? (api.screens.dockAchievements.loading ? "Loading…" : "There are no trophies.") : ""
                    onActivated: (i, entry) => xmb.activate(entry)
                    onOptions: (i, entry) => xmb.scoped(entry) ? xmb.allGames(entry) : xmb.gameOptions(entry)
                    onInfo: (i, entry) => Sound.play("edge")
                    walksSideways: true
                    onEscapedLeft: held => {
                        if (xmb.picked !== "")
                            xmb.step(-1);
                        else
                            xmb.move(-1, held);
                    }
                    onEscapedRight: held => {
                        if (xmb.picked !== "")
                            xmb.step(1);
                        else
                            xmb.move(1, held);
                    }
                    onIndexChanged: {
                        if (slot.index !== xmb.cat)
                            return;
                        if (!entries[index] || entries[index].key !== xmb.picked)
                            xmb.picked = "";
                        xmb.cursor = index;
                    }
                }
            }
        }

        CrossRow {
            id: row

            anchors.fill: parent
            categories: xmb.categories
            pos: xmb.catPos
            onPicked: index => xmb.move(index - xmb.cat)
        }

        Clock {}

        Item {
            objectName: "xmbScope"
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height - Theme.dp(96)
            width: scope.width
            height: scope.height
            visible: xmb.column !== null && xmb.scoped(xmb.column.current)

            Kit.Touch {
                anchors.margins: -Theme.dp(14)
                direct: true
                action: "Filters"
            }

            Row {
                id: scope

                spacing: Theme.dp(14)

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, xmb.width * 0.6)
                    text: "For " + (xmb.session && xmb.session.title ? xmb.session.title : "this game") + " only"
                    color: Theme.textSecondary
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }

                HintGlyph {
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "Y"
                    unit: Theme.dp(30)
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "All Games"
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }
            }
        }
    }

    ShotViewer {
        id: viewer

        onClosed: Qt.callLater(xmb.focusColumn)
    }

    OptionsPanel {
        id: panel
    }

    Dialog {
        id: confirm
    }
}
