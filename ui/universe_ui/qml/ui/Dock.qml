import QtQuick
import "../core"
import "../core/Format.js" as Format
import "../sound"
import "Controls.js" as Controls

FocusScope {
    id: dock
    objectName: "dock"

    // A launch the core has not made a session of yet stands in: its id and title alone.
    readonly property var session: api.universe.currentSession || api.home.pending
    readonly property var game: session ? api.allGames.byId(session.id) : null
    readonly property bool open: api.home.open
    readonly property bool paused: api.home.paused
    readonly property bool loading: api.home.loading
    readonly property bool shown: open && !hidden

    property bool hidden: false
    property int index: 0
    property bool opened: false
    property int sub: 0
    property var vals: ({})
    property real elapsed: 0

    focus: true

    readonly property var home: ({
            id: "home",
            icon: "grid",
            label: "Home",
            kind: "action"
        })
    readonly property var quit: ({
            id: "quit",
            icon: "power",
            label: "Quit",
            kind: "action"
        })
    // Over the poster of a game still loading there is nothing to resume, shoot or tune: Home and Quit alone.
    readonly property var row: loading ? [home, quit] : full
    readonly property var full: [
        {
            id: "resume",
            icon: "play",
            label: "Resume",
            kind: "action"
        },
        home, quit, "|",
        {
            id: "ask",
            icon: "ask",
            label: "Ask",
            kind: "action"
        },
        {
            id: "game",
            icon: "gamepad",
            label: "Game",
            kind: "group",
            children: [
                {
                    id: "details",
                    icon: "info",
                    label: "Details",
                    kind: "action"
                },
                {
                    id: "journal",
                    icon: "book",
                    label: "Journal",
                    kind: "action"
                },
                {
                    id: "recordings",
                    icon: "film",
                    label: "Recordings",
                    kind: "action"
                },
                {
                    id: "sessions",
                    icon: "terminal",
                    label: "Sessions",
                    kind: "action"
                }
            ]
        },
        {
            id: "shot",
            icon: "camera",
            label: "Screenshot",
            kind: "action"
        },
        controllers].concat(listsAchievements ? [achievements] : []).concat([
        {
            id: "perf",
            icon: "pulse",
            label: "Performance",
            kind: "group",
            children: [
                {
                    id: "hud",
                    runtime: "mangohud",
                    icon: "pulse",
                    label: "MangoHud",
                    kind: "toggle"
                },
                {
                    id: "fps",
                    runtime: "fps_limit",
                    icon: "gauge",
                    label: "FPS limit",
                    kind: "value",
                    options: [],
                    names: []
                },
                {
                    id: "filter",
                    runtime: "gamescope_filter",
                    icon: "sliders",
                    label: "Filter",
                    kind: "value",
                    options: ["", "linear", "nearest", "fsr", "nis", "pixel"],
                    names: ["Default", "Linear", "Nearest", "FSR", "NIS", "Pixel"]
                }
            ].concat(sharpens ? [sharpness] : []).concat(api.home.pausable ? [
                {
                    id: "pause",
                    icon: "snowflake",
                    label: "Pause on HOME",
                    kind: "toggle"
                }
            ] : [])
        },
        {
            id: "sound",
            icon: "volume-up",
            label: "Sound",
            kind: "group",
            children: [
                {
                    id: "vol",
                    icon: "volume-up",
                    label: "Volume",
                    kind: "range"
                },
                {
                    id: "output",
                    icon: "headphones",
                    label: "Output",
                    kind: "value"
                }
            ]
        }
    ]).concat(system ? [system] : [])
    // The pads the launcher reads, each reconnected by A, then a look for pads it may have missed, then the launcher's controller page.
    readonly property var controllers: ({
            id: "controllers",
            icon: "controllers",
            label: "Controllers",
            kind: "group",
            children: api.screens.controller.devices.map(function (d) {
                return {
                    id: "pad:" + d.id,
                    pad: d.id,
                    icon: "gamepad",
                    label: d.name,
                    kind: "action",
                    value: padValue(d),
                    verb: "Reconnect"
                };
            }).concat([
                {
                    id: "find",
                    icon: "search",
                    label: "Find controllers",
                    kind: "action"
                },
                {
                    id: "controller",
                    icon: "sliders",
                    label: "Controller settings",
                    kind: "action"
                }
            ])
        })

    function padValue(d) {
        var bus = d.bus === "bluetooth" ? "Bluetooth" : d.bus === "usb" ? "USB" : d.bus;
        return d.battery ? bus + " · " + d.battery.percent + "%" : bus;
    }

    // The source's switch (GOG's `achievements`), read on open: off, the game keeps its list but the dock shows none.
    property bool tracksAchievements: true
    readonly property bool listsAchievements: tracksAchievements && (game ? game.achievementsTotal > 0 : false)
    readonly property var achievements: ({
            id: "achievements",
            icon: "trophy",
            label: "Achievements",
            kind: "action"
        })
    // The machine's own controls (`api.system.controls`): a Deck's brightness, refresh, power limit, GPU clock and fan.
    readonly property var system: {
        var controls = api.system.controls;
        if (controls.length === 0)
            return null;
        return {
            id: "system",
            icon: "bolt",
            label: "System",
            kind: "group",
            children: controls.map(function (c) {
                return {
                    id: "sys_" + c.id,
                    sys: c.id,
                    icon: Controls.icon(c),
                    label: c.label,
                    kind: c.kind === "toggle" ? "toggle" : "value"
                };
            })
        };
    }
    // Gamescope sharpens only through FSR and NIS: the row comes with them. A bool, so a step elsewhere rebuilds no list.
    readonly property bool sharpens: vals.filter === "fsr" || vals.filter === "nis"
    readonly property var sharpness: ({
            id: "sharp",
            runtime: "gamescope_sharpness",
            icon: "sun",
            label: "Sharpness",
            kind: "value",
            options: ["", "0", "2", "5", "10", "15", "20"],
            names: ["Default", "0 · sharpest", "2", "5", "10", "15", "20 · softest"]
        })
    readonly property var buttons: row.filter(function (b) {
        return b !== "|";
    })
    readonly property var current: buttons[Math.max(0, Math.min(buttons.length - 1, index))]
    readonly property var target: opened && current.kind === "group" ? current.children[sub] : current

    // Slot results are not bindings: reread on open, then patched by the change that was just made.
    function refresh() {
        tracksAchievements = !game || (api.universe.sourceSettingsOf(game.source, game.id) || {}).achievements !== false;
        var cap = api.universe.getSettings("capture", session.id) || {};
        var on = api.universe.modules().some(function (m) {
            return m.id === "capture" && m.enabled;
        });
        var rt = api.home.runtime();
        var v = {
            pause: api.home.pauseOnHome,
            rec: on && cap.enabled !== false,
            hud: rt.mangohud === true,
            fps: rt.fps_limit || "auto",
            fpsOptions: api.home.launchChoices("fps_limit"),
            hz: api.home.screenRefresh(),
            filter: rt.gamescope_filter || "",
            sharp: rt.gamescope_sharpness === undefined || rt.gamescope_sharpness === null ? "" : String(rt.gamescope_sharpness),
            vol: api.home.volumePercent,
            mute: api.home.muted,
            output: outputApply.running ? vals.output : currentOutput()
        };
        api.system.controls.forEach(function (c) {
            v["sys_" + c.id] = systemApply.running ? vals["sys_" + c.id] : c.value;
        });
        vals = v;
    }

    function currentOutput() {
        var on = api.home.outputs.filter(function (o) {
            return o.current;
        })[0];
        return on ? on.id : "";
    }

    // Two cards can both call theirs "HDMI / DisplayPort": the device tells them apart.
    function outputName(id) {
        var outs = api.home.outputs;
        var o = outs.filter(function (x) {
            return x.id === id;
        })[0];
        if (!o)
            return "None";
        var twin = outs.some(function (x) {
            return x.id !== o.id && x.label === o.label;
        });
        return twin && o.device ? o.label + " · " + o.device : o.label;
    }

    // A copy: the same object assigned again is no change to the bindings.
    function patch(key, value) {
        var v = Object.assign({}, vals);
        v[key] = value;
        vals = v;
    }

    function options(item) {
        if (item.sys)
            return Controls.values(api.system.control(item.sys));
        if (item.id === "output")
            return api.home.outputs.map(function (o) {
                return o.id;
            });
        return item.id === "fps" ? (vals.fpsOptions || []) : item.options;
    }

    function shows(item) {
        var v = vals;
        if (item.sys) {
            var control = api.system.control(item.sys);
            return control ? Controls.label(control, v[item.id]) : "";
        }
        switch (item.id) {
        case "pause":
            return v.pause ? "On" : "Off";
        case "hud":
            return v.hud ? "Shown" : "Hidden";
        case "fps":
            return v.fps === "auto" ? "Auto · " + (v.hz > 0 ? v.hz : "screen") : v.fps === "none" ? "None" : v.fps;
        case "filter":
        case "sharp":
            return item.names[Math.max(0, item.options.indexOf(v[item.id]))];
        case "vol":
            return v.vol + "%";
        case "output":
            return outputName(v.output);
        }
        return item.value || "";
    }

    function isOn(item) {
        return item.sys ? vals[item.id] === "on" : vals[item.id] === true;
    }

    // A setting of the game's own: what changes here is this game's, Y gives its value to every game.
    function scoped(item) {
        return !!item && (item.id === "pause" || (!!item.sys && !!session && !!session.id));
    }

    function allGames(item) {
        if (!scoped(item)) {
            Sound.edge();
            return;
        }
        var toggle = item.kind === "toggle";
        var value = toggle ? (isOn(item) ? "true" : "false") : String(vals[item.id] || "");
        if (item.sys)
            api.system.setAll(session.id, item.sys, vals[item.id]);
        else if (!api.home.setLaunchValueAll("pause_on_home", value)) {
            Sound.edge();
            return;
        }
        Sound.enter();
        var shown = shows(item);
        Notices.show(item.label + " is now " + (toggle ? shown.toLowerCase() : shown) + " for all games without their own");
    }

    function step(item, dir) {
        if (item.kind === "range") {
            api.home.volume(dir > 0 ? "up" : "down", 0);
            Sound.tick();
            return;
        }
        if (item.kind !== "value")
            return;
        // Held at either end, not wrapped: from the highest power limit a step up is no jump to the lowest.
        if (item.sys) {
            var was = vals[item.id];
            var to = Controls.stepped(api.system.control(item.sys), was, dir);
            if (to === was) {
                Sound.edge();
                return;
            }
            Sound.tick();
            patch(item.id, to);
            systemApply.restart();
            return;
        }
        var opts = options(item);
        if (!opts.length)
            return;
        var next = opts[(Math.max(0, opts.indexOf(vals[item.id])) + dir + opts.length) % opts.length];
        if (item.id === "output")
            outputApply.restart();
        else
            api.home.setRuntime(item.runtime, next);
        Sound.tick();
        patch(item.id, next);
    }

    function flip(item) {
        Sound.enter();
        if (item.sys) {
            var on = vals[item.id] !== "on";
            patch(item.id, on ? "on" : "off");
            api.system.setFor(session ? session.id : "", item.sys, on ? "on" : "off");
        } else if (item.id === "pause")
            api.home.setPauseOnHome(!vals.pause);
        else if (item.id === "hud") {
            api.home.setRuntime("mangohud", vals.hud ? "false" : "true");
            patch("hud", !vals.hud);
        } else if (item.id === "vol")
            api.home.volume("mute", 0);
    }

    function act(item) {
        if (item.pad) {
            Sound.enter();
            api.screens.controller.reconnect(item.pad);
            return;
        }
        switch (item.id) {
        case "resume":
            Sound.cancel();
            api.home.closeDock();
            break;
        case "home":
            Sound.cancel();
            api.home.toLauncher();
            break;
        case "details":
        case "journal":
        case "recordings":
        case "sessions":
        case "controller":
            Sound.enter();
            api.home.toLauncher(item.id);
            break;
        case "ask":
            api.ask.openPanel();
            break;
        case "achievements":
            openTray("achievements");
            break;
        case "find":
            Sound.enter();
            api.screens.controller.rescan();
            break;
        case "shot":
            Sound.enter();
            hidden = true;
            shotTimer.restart();
            break;
        case "quit":
            confirm.ask({
                message: "Quit " + (dock.session ? dock.session.title : "the game") + "?",
                detail: "Unsaved progress will be lost.",
                yes: "Quit",
                no: "Keep playing"
            }, function (yes) {
                if (yes)
                    api.home.stop();
            });
            break;
        }
    }

    function select() {
        var t = target;
        if (opened) {
            if (t.kind === "toggle" || t.kind === "range")
                flip(t);
            else if (t.kind === "action") {
                opened = false;
                act(t);
            } else if (t.kind !== "info") {
                Sound.cancel();
                opened = false;
            } else
                Sound.edge();
            return;
        }
        if (t.kind === "group") {
            Sound.enter();
            refresh();
            sub = 0;
            opened = true;
        } else
            act(t);
    }

    function back() {
        Sound.cancel();
        if (opened)
            opened = false;
        else
            api.home.closeDock();
    }

    function openTray(tab) {
        if (hidden || loading)
            return;
        Sound.enter();
        opened = false;
        shots.tab = tab;
        shots.open = true;
    }

    onOpenChanged: {
        if (open) {
            index = 0;
            opened = false;
            hidden = false;
            shots.open = false;
            refresh();
            api.home.volume("get", 0);
            api.home.loadOutputs();
            Sound.panel();
            forceActiveFocus();
        } else
            shots.open = false;
    }

    // The row shrinks or grows in place: the cursor goes back to its first button (Resume, once the game is up).
    onLoadingChanged: {
        index = 0;
        opened = false;
    }

    Connections {
        target: api.home
        function onVolumeChanged() {
            patch("vol", api.home.volumePercent);
            patch("mute", api.home.muted);
        }
        function onOutputsChanged() {
            if (!outputApply.running)
                patch("output", dock.currentOutput());
        }
        function onChanged() {
            if (dock.open && dock.vals.pause !== api.home.pauseOnHome)
                patch("pause", api.home.pauseOnHome);
        }
        function onScreenshotGrabbed() {
            if (dock.open)
                dock.hidden = false;
        }
        function onScreenshotTaken(path) {
            if (!dock.open)
                return;
            dock.hidden = false;
            if (path)
                Notices.show("Screenshot saved");
            else
                Notices.fail("Screenshot failed");
        }
    }

    // Stepping through the outputs switches once the cursor rests: each switch can change a card's profile.
    Timer {
        id: outputApply
        interval: 500
        onTriggered: {
            if (dock.vals.output !== dock.currentOutput())
                api.home.setOutput(dock.vals.output);
        }
    }

    // A power limit or a clock is written once the cursor rests: each write may go through SteamOS's helper.
    Timer {
        id: systemApply
        interval: 400
        onTriggered: {
            api.system.controls.forEach(function (c) {
                var want = dock.vals["sys_" + c.id];
                if (want !== undefined && want !== c.value)
                    api.system.setFor(dock.session ? dock.session.id : "", c.id, want);
            });
        }
    }

    Timer {
        id: shotTimer
        interval: Theme.durDismiss + 60
        onTriggered: api.home.screenshot()
    }

    Timer {
        running: dock.shown
        interval: 1000
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            var started = dock.session && dock.session.started_at ? Date.parse(dock.session.started_at) : NaN;
            dock.elapsed = isNaN(started) ? 0 : (Date.now() - started) / 1000;
        }
    }

    Item {
        id: band
        objectName: "dockBand"

        anchors.fill: parent
        opacity: dock.shown ? 1.0 : 0.0
        visible: opacity > 0.001

        // A click on the game behind the dock, or a right click anywhere, is B. The wheel steps the open list's value.
        TapHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onTapped: dock.back()
        }
        WheelKeys {
            horizontal: true
        }

        Behavior on opacity {
            SequentialAnimation {
                NumberAnimation {
                    duration: dock.shown ? Theme.durBase : Theme.durDismiss
                    easing.type: Easing.OutCubic
                }
                ScriptAction {
                    script: if (!dock.open)
                        api.home.dockClosed()
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop {
                    position: 0.60
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.0)
                }
                GradientStop {
                    position: 0.82
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.86)
                }
                GradientStop {
                    position: 1.00
                    color: Qt.rgba(0.055, 0.059, 0.075, 0.95)
                }
            }
        }

        NoticePill {
            anchors.right: status.left
            anchors.rightMargin: Theme.dp(26)
            anchors.verticalCenter: status.verticalCenter
            maxWidth: dock.width / 2
        }

        Row {
            id: status

            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(Theme.edgeMargin)
            anchors.top: parent.top
            anchors.topMargin: Theme.dp(40)
            spacing: Theme.dp(26)

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.dp(10)
                visible: dock.vals.rec === true

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(13)
                    height: width
                    radius: width / 2
                    color: "#e5484d"

                    SequentialAnimation on opacity {
                        running: dock.shown
                        loops: Animation.Infinite
                        PauseAnimation {
                            duration: 600
                        }
                        PropertyAction {
                            value: 0.25
                        }
                        PauseAnimation {
                            duration: 600
                        }
                        PropertyAction {
                            value: 1.0
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "REC " + Format.clockTime(dock.elapsed)
                    color: "#e5484d"
                    font.family: Theme.sans
                    font.weight: Font.DemiBold
                    font.pixelSize: Theme.sp(21)
                    font.letterSpacing: Theme.dp(1.2)
                }
            }

            PowerBadge {
                anchors.verticalCenter: parent.verticalCenter
                tint: Qt.rgba(0.949, 0.953, 0.961, 0.85)
                size: Theme.dp(24)
            }

            Item {
                width: clock.width
                height: clock.height
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    x: Theme.dp(1)
                    y: Theme.dp(2)
                    text: clock.text
                    color: Qt.rgba(0, 0, 0, 0.5)
                    font: clock.font
                }

                Text {
                    id: clock
                    text: Theme.clock
                    color: Qt.rgba(0.949, 0.953, 0.961, 0.85)
                    font.family: Theme.sans
                    font.weight: Font.Medium
                    font.pixelSize: Theme.sp(26)
                }
            }
        }

        Row {
            id: card

            anchors.left: parent.left
            anchors.leftMargin: Theme.dp(Theme.edgeMargin)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(120)
            spacing: Theme.dp(22)

            RoundedMask {
                width: Theme.dp(128)
                height: Theme.dp(128)
                radius: Theme.dp(16)
                anchors.verticalCenter: parent.verticalCenter

                Rectangle {
                    anchors.fill: parent
                    color: Theme.cardBase
                }

                Image {
                    anchors.fill: parent
                    source: dock.game ? (dock.game.assets.square.toString() ? dock.game.assets.square : dock.game.assets.boxFront) : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 400
                }

                Text {
                    anchors.centerIn: parent
                    visible: !dock.game || (!dock.game.assets.square.toString() && !dock.game.assets.boxFront.toString())
                    text: dock.session && dock.session.title ? dock.session.title.charAt(0) : ""
                    color: Theme.textMuted
                    font.family: Theme.sans
                    font.weight: Font.DemiBold
                    font.pixelSize: Theme.sp(48)
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.dp(6)

                Row {
                    spacing: Theme.dp(9)

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(10)
                        height: width
                        radius: width / 2
                        color: dock.loading ? Qt.rgba(0.949, 0.953, 0.961, 0.5) : dock.paused ? "#f2b84b" : "#7ed957"

                        Behavior on color {
                            ColorEase {}
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: dock.loading ? "LOADING" : dock.paused ? "PAUSED" : "PLAYING"
                        color: Qt.rgba(0.949, 0.953, 0.961, 0.72)
                        font.family: Theme.sans
                        font.weight: Font.DemiBold
                        font.pixelSize: Theme.sp(15)
                        font.letterSpacing: Theme.dp(1.5)
                    }
                }

                Text {
                    width: Theme.dp(300)
                    text: dock.session ? dock.session.title : ""
                    color: Theme.text
                    font.family: Theme.sans
                    font.weight: Font.DemiBold
                    font.pixelSize: Theme.sp(30)
                    font.letterSpacing: -Theme.dp(0.3)
                    lineHeight: 1.1
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }
        }

        Row {
            id: buttonsRow

            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(Theme.edgeMargin)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(120)
            spacing: Theme.dp(18)
            transform: Translate {
                y: dock.shown ? 0 : Theme.dp(16)
                Behavior on y {
                    Ease {
                        duration: dock.shown ? Theme.durBase : Theme.durDismiss
                    }
                }
            }

            Repeater {
                model: dock.row

                delegate: Item {
                    id: slot

                    readonly property bool separator: modelData === "|"
                    readonly property int position: dock.row.slice(0, index).filter(function (b) {
                        return b !== "|";
                    }).length
                    readonly property bool focused: !separator && position === dock.index

                    width: separator ? Theme.dp(17) : Theme.dp(70)
                    height: Theme.dp(70)

                    Rectangle {
                        visible: slot.separator
                        anchors.centerIn: parent
                        width: 1
                        height: Theme.dp(50)
                        color: Theme.surfaceBorder
                    }

                    Rectangle {
                        id: button

                        visible: !slot.separator
                        anchors.fill: parent
                        radius: width / 2
                        color: slot.focused ? Theme.text : Theme.surface
                        border.width: 1
                        border.color: slot.focused ? Theme.text : Theme.surfaceBorder

                        Behavior on color {
                            ColorEase {}
                        }

                        Pointer {
                            enabled: !slot.separator
                            direct: true
                            radius: width / 2
                            onPicked: {
                                if (dock.index !== slot.position)
                                    dock.opened = false;
                                dock.index = slot.position;
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: -Theme.dp(9.7)
                            radius: width / 2
                            color: "transparent"
                            border.width: Theme.dp(2.7)
                            border.color: Qt.rgba(1, 1, 1, 0.95)
                            opacity: slot.focused ? 1.0 : 0.0
                            antialiasing: true

                            Behavior on opacity {
                                Ease {
                                    duration: Theme.durQuick
                                }
                            }
                        }

                        RoundedMask {
                            id: gameArt

                            readonly property url art: modelData.id === "game" && dock.game ? (dock.game.assets.square.toString() ? dock.game.assets.square : dock.game.assets.boxFront) : ""

                            visible: art.toString() !== ""
                            anchors.fill: parent
                            radius: width / 2

                            Image {
                                objectName: modelData.id === "game" ? "gameButtonArt" : ""
                                anchors.fill: parent
                                source: gameArt.art
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                sourceSize.width: 200
                            }
                        }

                        MenuGlyph {
                            visible: !gameArt.visible
                            anchors.centerIn: parent
                            width: Theme.dp(30)
                            height: width
                            kind: slot.separator ? "" : modelData.icon
                            tint: slot.focused ? Theme.onLight : Qt.rgba(0.949, 0.953, 0.961, 0.92)
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.top
                        anchors.bottomMargin: Theme.dp(16)
                        text: slot.separator ? "" : modelData.label
                        color: Theme.text
                        font.family: Theme.sans
                        font.weight: Font.Medium
                        font.pixelSize: Theme.sp(20)
                        opacity: slot.focused && !dock.opened ? 1.0 : 0.0

                        Behavior on opacity {
                            Ease {
                                duration: Theme.durQuick
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            id: pop

            readonly property Item anchorButton: buttonsRow.children[dock.row.indexOf(dock.current)] || null
            readonly property real anchorX: anchorButton ? buttonsRow.x + anchorButton.x : 0

            visible: opacity > 0.01
            opacity: dock.opened && dock.current.kind === "group" ? 1.0 : 0.0
            width: Theme.dp(440)
            height: rows.height + Theme.dp(34) + (scope.visible ? scope.height + Theme.dp(12) : 0)
            radius: Theme.dp(24)
            color: "#1b1d24"
            border.width: 1
            border.color: Theme.surfaceBorder
            x: Math.min(anchorX, band.width - Theme.dp(Theme.edgeMargin) - width)
            y: buttonsRow.y - Theme.dp(28) - height + (dock.opened ? 0 : Theme.dp(12))

            Behavior on opacity {
                Ease {}
            }
            Behavior on y {
                Ease {}
            }

            HoverHandler {}
            TapHandler {}

            Column {
                id: rows

                anchors.top: parent.top
                anchors.topMargin: Theme.dp(17)
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: Theme.dp(17)
                anchors.rightMargin: Theme.dp(17)
                spacing: Theme.dp(2)

                Repeater {
                    model: dock.current.kind === "group" ? dock.current.children : []

                    delegate: Rectangle {
                        id: line

                        readonly property bool focused: dock.opened && index === dock.sub
                        readonly property bool checked: modelData.kind === "toggle" && dock.isOn(modelData)
                        readonly property bool hushed: modelData.kind === "range" && dock.vals.mute === true
                        readonly property color ink: focused ? Theme.onLight : Theme.text

                        width: rows.width
                        height: Theme.dp(58)
                        radius: Theme.dp(16)
                        color: focused ? Theme.text : "transparent"

                        Behavior on color {
                            ColorEase {}
                        }

                        Pointer {
                            direct: true
                            radius: Theme.dp(16)
                            onPicked: dock.sub = index
                        }

                        MenuGlyph {
                            id: lineGlyph
                            objectName: modelData.kind === "range" ? "volumeGlyph" : ""
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.dp(16)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.dp(25)
                            height: width
                            kind: line.hushed ? "mute" : modelData.icon
                            tint: line.ink
                        }

                        Text {
                            anchors.left: lineGlyph.right
                            anchors.leftMargin: Theme.dp(16)
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label
                            color: line.ink
                            font.family: Theme.sans
                            font.weight: Font.Medium
                            font.pixelSize: Theme.sp(21)
                        }

                        SettingsToggle {
                            visible: modelData.kind === "toggle"
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.dp(14)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.dp(50)
                            height: Theme.dp(28)
                            on: line.checked
                            focused: line.focused
                        }

                        Row {
                            objectName: modelData.kind === "range" ? "volumeLevel" : ""
                            visible: modelData.kind === "range"
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.dp(16)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.dp(12)
                            opacity: line.hushed ? 0.4 : 1

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(120)
                                height: Theme.dp(8)
                                radius: height / 2
                                color: line.focused ? Qt.rgba(0.063, 0.067, 0.086, 0.18) : Qt.rgba(1, 1, 1, 0.14)

                                Rectangle {
                                    objectName: modelData.kind === "range" ? "volumeFill" : ""
                                    width: parent.width * Math.max(0, Math.min(100, dock.vals.vol || 0)) / 100
                                    height: parent.height
                                    radius: height / 2
                                    color: line.focused ? Theme.onLight : Theme.text

                                    Behavior on width {
                                        Ease {
                                            duration: Theme.durQuick
                                        }
                                    }
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(64)
                                horizontalAlignment: Text.AlignRight
                                text: dock.shows(modelData)
                                color: line.ink
                                font.family: Theme.sans
                                font.pixelSize: Theme.sp(19)
                            }
                        }

                        Text {
                            visible: modelData.kind !== "toggle" && modelData.kind !== "range"
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.dp(16)
                            anchors.verticalCenter: parent.verticalCenter
                            text: line.focused && modelData.verb ? modelData.verb : (modelData.kind === "value" && line.focused ? "◀  " : "") + dock.shows(modelData) + (modelData.kind === "value" && line.focused ? "  ▶" : "")
                            color: line.focused ? Qt.rgba(0.063, 0.067, 0.086, 0.6) : Qt.rgba(0.949, 0.953, 0.961, 0.5)
                            font.family: Theme.sans
                            font.pixelSize: Theme.sp(19)
                        }
                    }
                }
            }

            Row {
                id: scope

                objectName: "dockScope"
                anchors.top: rows.bottom
                anchors.topMargin: Theme.dp(12)
                anchors.left: parent.left
                anchors.leftMargin: Theme.dp(33)
                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(33)
                spacing: Theme.dp(12)
                visible: dock.opened && dock.scoped(dock.target)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, scope.width - allGlyph.width - allLabel.width - scope.spacing * 2)
                    text: "For " + (dock.session && dock.session.title ? dock.session.title : "this game") + " only"
                    color: Theme.textSecondary
                    font.family: Theme.sans
                    font.pixelSize: Theme.sp(18)
                    elide: Text.ElideRight
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: Theme.dp(14)
                }

                ButtonGlyph {
                    id: allGlyph
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "Y"
                }

                Text {
                    id: allLabel
                    anchors.verticalCenter: parent.verticalCenter
                    text: "All games"
                    color: Theme.text
                    font.family: Theme.sans
                    font.pixelSize: Theme.sp(18)
                }
            }
        }
    }

    DockShots {
        id: shots
        objectName: "dockShots"
        width: parent.width
        height: parent.height
        z: 2
        session: dock.session
        achievements: dock.listsAchievements
        onCloseRequested: {
            open = false;
            dock.forceActiveFocus();
        }
    }

    ConfirmDialog {
        id: confirm
        anchors.fill: parent
        z: 3
        onClosed: dock.forceActiveFocus()
    }

    Keys.onPressed: function (event) {
        if (!dock.open || confirm.open) {
            event.accepted = dock.open;
            return;
        }
        event.accepted = true;
        var arrow = event.key === Qt.Key_Left || event.key === Qt.Key_Right;
        var vertical = event.key === Qt.Key_Up || event.key === Qt.Key_Down;
        var inGroup = opened && current.kind === "group";
        if (event.isAutoRepeat && !arrow && !(vertical && inGroup))
            return;
        if (arrow) {
            var dir = event.key === Qt.Key_Left ? -1 : 1;
            if (opened) {
                step(target, dir);
                return;
            }
            index = Sound.stepped(index, dir, buttons.length);
        } else if (vertical) {
            if (inGroup)
                sub = Sound.stepped(sub, event.key === Qt.Key_Up ? -1 : 1, current.children.length);
            else if (event.key === Qt.Key_Down)
                openTray("shots");
            else
                Sound.edge();
        } else if (api.keys.isAccept(event)) {
            select();
        } else if (api.keys.isCancel(event)) {
            back();
        } else if (api.keys.isFilters(event) && opened) {
            allGames(target);
        } else if (api.keys.isDetails(event)) {
            var shot = buttons.filter(function (b) {
                return b.id === "shot";
            })[0];
            if (shot && !hidden)
                act(shot);
        } else
            event.accepted = false;
    }
}
