import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit
import "../../ui/Controls.js" as Controls
import "../../core" as Base

// The quick access menu from the right: a rail of its groups beside the open group's rows.
Drawer {
    id: quick
    objectName: "quickAccess"

    // The running game's settings show here: its group, when there is a game to act on.
    property bool gameRows: false
    // Over a running game, not from the launcher: the game can be shot, and its pad reached.
    property bool overGame: false
    property bool alone: false

    property string group: "sound"
    // "rail" the group icons, "panel" the group's rows.
    property string zone: "panel"
    property int index: 0
    property var vals: ({})
    property bool hidden: false

    signal closeRequested
    signal sideways
    // The overlay's act for "screenshot" and "controller", and the launcher's for "sleep".
    signal picked(string act)

    readonly property var session: api.universe.currentSession || api.home.pending
    readonly property var brightness: api.system.controls.filter(function (c) {
        return c.id === "brightness";
    })[0]
    // A Steam Deck's own controls, brightness apart: it sits with the volume.
    readonly property var deck: api.system.controls.filter(function (c) {
        return c.id !== "brightness";
    })
    readonly property var groups: gameRows || deck.length ? [
        {
            id: "sound",
            icon: "gear",
            title: "Quick Settings"
        },
        {
            id: "game",
            icon: "bolt",
            title: "Performance"
        }
    ] : [
        {
            id: "sound",
            icon: "gear",
            title: "Quick Settings"
        }
    ]
    readonly property var rows: {
        var out = [];
        if (group === "game") {
            if (gameRows)
                out.push({
                    id: "hud",
                    kind: "toggle",
                    label: "Performance overlay"
                }, {
                    id: "fps",
                    kind: "value",
                    label: "Frame rate limit"
                });
            deck.forEach(function (c) {
                out.push({
                    id: "sys_" + c.id,
                    sys: c.id,
                    kind: c.kind === "toggle" ? "toggle" : "value",
                    label: c.label
                });
            });
            // Alone over a game, nothing may freeze: the gamescope that paints the panel would stop.
            if (gameRows && !alone)
                out.push({
                    id: "pause",
                    kind: "toggle",
                    label: "Pause game on HOME"
                });
            if (overGame)
                out.push({
                    id: "shot",
                    kind: "action",
                    label: "Take screenshot"
                }, {
                    id: "controller",
                    kind: "action",
                    label: "Controller settings"
                });
            return out;
        }
        if (brightness)
            out.push({
                id: "brightness",
                sys: "brightness",
                kind: "range",
                label: "Brightness"
            });
        out.push({
            id: "vol",
            kind: "range",
            label: "Volume"
        });
        if (api.home.outputs.length > 1)
            out.push({
                id: "output",
                kind: "value",
                label: "Sound output"
            });
        if (api.system.actions.indexOf("suspend") >= 0)
            out.push({
                id: "sleep",
                kind: "action",
                label: "Sleep"
            });
        return out;
    }
    readonly property var current: rows[Math.max(0, Math.min(rows.length - 1, index))]
    // A setting of the game's own: what changes here is this game's, Y gives its value to every game.
    readonly property bool scoped: zone === "panel" && !!current && (current.id === "pause" || (!!current.sys && !!session && !!session.id))
    readonly property var hints: (scoped ? [
            {
                glyph: "Y",
                label: "All Games"
            }
        ] : []).concat([
        {
            glyph: "B",
            label: "Close"
        },
        {
            glyph: "A",
            label: "Select"
        }
    ])

    fromRight: true
    width: Theme.dp(500) * Math.max(1, Theme.textScale)

    onRowsChanged: index = Math.max(0, Math.min(index, rows.length - 1))
    onGroupChanged: index = 0

    // Slot results are not bindings: reread on open, then patched by the change that was just made.
    function refresh() {
        var rt = api.home.runtime();
        var v = {
            vol: api.home.volumePercent,
            mute: api.home.muted,
            brightness: brightness ? Number(brightness.value) : 0,
            output: currentOutput(),
            hud: rt.mangohud === true,
            fps: rt.fps_limit || "auto",
            fpsOptions: api.home.launchChoices("fps_limit"),
            hz: api.home.screenRefresh(),
            pause: api.home.pauseOnHome
        };
        deck.forEach(function (c) {
            v["sys_" + c.id] = c.value;
        });
        vals = v;
    }

    function reset() {
        group = "sound";
        zone = "panel";
        index = 0;
        hidden = false;
        refresh();
        api.home.volume("get", 0);
        api.home.loadOutputs();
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

    function outputName(id) {
        var o = api.home.outputs.filter(function (x) {
            return x.id === id;
        })[0];
        return o ? o.label : "None";
    }

    function fraction(item) {
        if (item.id === "vol")
            return Math.max(0, Math.min(1, (vals.vol || 0) / 100));
        if (!brightness)
            return 0;
        return Math.max(0, Math.min(1, (vals.brightness - brightness.min) / Math.max(1, brightness.max - brightness.min)));
    }

    function valueText(item) {
        if (item.id !== "brightness" && item.sys) {
            var control = api.system.control(item.sys);
            return control ? Controls.label(control, vals[item.id]) : "";
        }
        switch (item.id) {
        case "vol":
            return vals.mute ? "Muted" : (vals.vol || 0) + "%";
        case "brightness":
            return Math.round(fraction(item) * 100) + "%";
        case "output":
            return outputName(vals.output);
        case "fps":
            return vals.fps === "auto" ? "Auto" : vals.fps === "none" ? "Off" : String(vals.fps);
        }
        return "";
    }

    function isOn(item) {
        return item.sys ? vals[item.id] === "on" : item.id === "hud" ? !!vals.hud : !!vals.pause;
    }

    function allGames(item) {
        var on = item.kind === "toggle";
        if (item.sys)
            api.system.setAll(session.id, item.sys, String(vals[item.id]));
        else if (!api.home.setLaunchValueAll("pause_on_home", isOn(item) ? "true" : "false")) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        Base.Notices.show(item.label + " is now " + (on ? (isOn(item) ? "on" : "off") : valueText(item)) + " for all games without their own");
    }

    function step(item, dir) {
        if (item.id === "vol") {
            api.home.volume(dir > 0 ? "up" : "down", 0);
            Sound.play("tick");
        } else if (item.id === "brightness" && brightness) {
            var to = Controls.stepped(brightness, vals.brightness, dir);
            if (Number(to) === vals.brightness) {
                Sound.play("edge");
                return;
            }
            Sound.play("tick");
            patch("brightness", Number(to));
            brightnessApply.restart();
        } else if (item.sys) {
            var was = vals[item.id];
            var stepped = Controls.stepped(api.system.control(item.sys), was, dir);
            if (stepped === was) {
                Sound.play("edge");
                return;
            }
            Sound.play("tick");
            patch(item.id, stepped);
            systemApply.restart();
        } else if (item.id === "output" || item.id === "fps") {
            var opts = item.id === "fps" ? (vals.fpsOptions || []) : api.home.outputs.map(function (o) {
                return o.id;
            });
            if (!opts.length)
                return;
            var next = opts[(Math.max(0, opts.indexOf(vals[item.id])) + dir + opts.length) % opts.length];
            if (item.id === "output")
                outputApply.restart();
            else
                api.home.setRuntime("fps_limit", next);
            Sound.play("tick");
            patch(item.id, next);
        }
    }

    function select(item) {
        if (item.sys && item.kind === "toggle") {
            Sound.play("ok");
            var to = vals[item.id] === "on" ? "off" : "on";
            patch(item.id, to);
            api.system.setFor(session ? session.id : "", item.sys, to);
            return;
        }
        switch (item.id) {
        case "vol":
            Sound.play("ok");
            api.home.volume("mute", 0);
            break;
        case "hud":
            Sound.play("ok");
            api.home.setRuntime("mangohud", vals.hud ? "false" : "true");
            patch("hud", !vals.hud);
            break;
        case "pause":
            Sound.play("ok");
            api.home.setPauseOnHome(!vals.pause);
            break;
        case "shot":
        case "controller":
        case "sleep":
            Sound.play("ok");
            picked(item.id);
            break;
        default:
            step(item, 1);
        }
    }

    function switchGroup(d) {
        var ids = groups.map(function (g) {
            return g.id;
        });
        var at = ids.indexOf(group) + d;
        if (at < 0 || at >= ids.length) {
            Sound.play("edge");
            return;
        }
        Sound.play("tab");
        group = ids[at];
    }

    Keys.onPressed: function (event) {
        event.accepted = true;
        var up = event.key === Qt.Key_Up, down = event.key === Qt.Key_Down;
        var left = event.key === Qt.Key_Left, right = event.key === Qt.Key_Right;
        if (event.isAutoRepeat && !up && !down && !left && !right)
            return;
        if (api.keys.isPrevPage(event) || api.keys.isNextPage(event))
            switchGroup(api.keys.isPrevPage(event) ? -1 : 1);
        else if (api.keys.isCancel(event) || api.keys.isMenu(event))
            closeRequested();
        else if (api.keys.isFilters(event) && scoped)
            allGames(current);
        else if (zone === "rail") {
            if (up || down)
                switchGroup(up ? -1 : 1);
            else if (right || api.keys.isAccept(event)) {
                Sound.play("tick");
                zone = "panel";
            } else if (left)
                sideways();
            else
                event.accepted = false;
        } else if (up || down) {
            index = Sound.stepped(index, up ? -1 : 1, rows.length, "tick");
        } else if (left || right) {
            if (current && current.kind !== "toggle" && current.kind !== "action")
                step(current, left ? -1 : 1);
            else if (left) {
                Sound.play("tick");
                zone = "rail";
            } else
                Sound.play("edge");
        } else if (api.keys.isAccept(event)) {
            if (current)
                select(current);
        } else
            event.accepted = false;
    }

    Connections {
        target: api.home
        function onVolumeChanged() {
            quick.patch("vol", api.home.volumePercent);
            quick.patch("mute", api.home.muted);
        }
        function onOutputsChanged() {
            if (!outputApply.running)
                quick.patch("output", quick.currentOutput());
        }
        function onChanged() {
            if (quick.open && quick.vals.pause !== api.home.pauseOnHome)
                quick.patch("pause", api.home.pauseOnHome);
        }
    }

    // Stepping through the outputs switches once the cursor rests: each switch can change a card's profile.
    Timer {
        id: outputApply
        interval: 500
        onTriggered: {
            if (quick.vals.output !== quick.currentOutput())
                api.home.setOutput(quick.vals.output);
        }
    }

    Timer {
        id: brightnessApply
        interval: 400
        onTriggered: {
            if (quick.brightness && String(quick.vals.brightness) !== String(quick.brightness.value))
                api.system.setFor(quick.session ? quick.session.id : "", "brightness", String(quick.vals.brightness));
        }
    }

    Timer {
        id: systemApply
        interval: 400
        onTriggered: {
            quick.deck.forEach(function (c) {
                var want = quick.vals["sys_" + c.id];
                if (want !== undefined && want !== c.value)
                    api.system.setFor(quick.session ? quick.session.id : "", c.id, want);
            });
        }
    }

    Rectangle {
        id: rail

        width: Theme.dp(80)
        height: parent.height
        color: Theme.bar

        Column {
            y: Theme.dp(24)
            width: parent.width

            Repeater {
                model: quick.groups

                Item {
                    id: tab

                    required property var modelData
                    readonly property bool open: quick.group === modelData.id
                    readonly property bool focused: quick.activeFocus && quick.zone === "rail" && open

                    objectName: "quickTab-" + modelData.id
                    width: parent.width
                    height: Theme.dp(80)

                    Rectangle {
                        anchors.fill: parent
                        color: tab.focused ? Theme.rowFocus : tab.open ? Theme.focusFill : "#00000000"
                    }

                    Icon {
                        anchors.centerIn: parent
                        width: Theme.dp(34)
                        height: width
                        kind: tab.modelData.icon
                        tint: tab.open ? Theme.text : Theme.textMuted
                    }

                    Kit.Touch {
                        current: tab.focused
                        action: ""
                        onPicked: {
                            quick.group = tab.modelData.id;
                            quick.zone = "panel";
                        }
                    }
                }
            }
        }
    }

    Flickable {
        id: scroller

        x: rail.width
        y: Theme.dp(24)
        width: parent.width - x
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - (scope.visible ? scope.height : 0)
        contentHeight: list.height
        interactive: false
        clip: true

        readonly property Item current: rowsView.count > quick.index ? rowsView.itemAt(quick.index) : null
        function follow() {
            contentY = current ? Math.max(0, Math.min(list.height - height, current.y + current.height / 2 - height / 2)) : 0;
        }
        onCurrentChanged: follow()
        onHeightChanged: follow()

        Behavior on contentY {
            id: scrollEase
            Ease {}
        }

        Column {
            id: list

            width: parent.width

            Label {
                x: Theme.dp(24)
                width: parent.width - x * 2
                height: implicitHeight + Theme.dp(20)
                elide: Text.ElideRight
                text: quick.groups.filter(function (g) {
                    return g.id === quick.group;
                }).map(function (g) {
                    return g.title;
                })[0] || ""
                font.pixelSize: Theme.sp(32)
                font.weight: Font.Bold
            }

            Repeater {
                id: rowsView
                model: quick.rows

                Item {
                    id: line

                    required property var modelData
                    required property int index
                    readonly property bool focused: quick.activeFocus && quick.zone === "panel" && quick.index === index
                    readonly property bool range: modelData.kind === "range"
                    readonly property bool muted: modelData.id === "vol" && !!quick.vals.mute

                    objectName: "quickRow-" + modelData.id
                    width: list.width
                    height: Math.max(Theme.dp(range ? 104 : 72), name.height + Theme.dp(range ? 66 : 32))

                    Rectangle {
                        anchors.fill: parent
                        color: Theme.rowFocus
                        visible: line.focused
                    }

                    Label {
                        id: name
                        x: Theme.dp(24)
                        y: line.range ? Theme.dp(16) : (parent.height - height) / 2
                        width: parent.width - x * 2 - (line.modelData.kind === "toggle" ? Theme.dp(80) : line.modelData.kind === "action" ? 0 : value.width + Theme.dp(16))
                        text: line.modelData.label
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                        font.weight: Font.DemiBold
                    }

                    Label {
                        id: value
                        visible: line.modelData.kind === "value" || line.range
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.dp(24)
                        anchors.verticalCenter: line.range ? name.verticalCenter : parent.verticalCenter
                        width: Math.min(implicitWidth, line.width * 0.45)
                        text: quick.valueText(line.modelData)
                        elide: Text.ElideRight
                        color: Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                    }

                    Item {
                        id: level
                        objectName: line.modelData.id === "vol" ? "volumeLevel" : ""

                        visible: line.range
                        x: Theme.dp(24)
                        y: name.y + name.height + Theme.dp(10)
                        width: parent.width - x * 2
                        height: Theme.dp(36)
                        opacity: line.muted ? 0.4 : 1

                        Icon {
                            id: glyph
                            objectName: line.modelData.id === "vol" ? "volumeGlyph" : ""
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.dp(30)
                            height: width
                            kind: line.modelData.id === "brightness" ? "sun" : line.muted ? "mute" : "volume"
                            tint: Theme.textSecondary
                        }

                        Item {
                            id: track

                            x: glyph.width + Theme.dp(16)
                            width: parent.width - x - Theme.dp(14)
                            height: parent.height

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width
                                height: Theme.dp(8)
                                radius: height / 2
                                color: Theme.toggleOff
                            }

                            Rectangle {
                                objectName: line.modelData.id === "vol" ? "volumeFill" : ""
                                anchors.verticalCenter: parent.verticalCenter
                                width: line.range ? parent.width * quick.fraction(line.modelData) : 0
                                height: Theme.dp(8)
                                radius: height / 2
                                color: Theme.accent
                            }

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                x: (line.range ? parent.width * quick.fraction(line.modelData) : 0) - width / 2
                                width: Theme.dp(line.focused ? 30 : 24)
                                height: width
                                radius: width / 2
                                color: Theme.text

                                Behavior on width {
                                    Ease {
                                        duration: Theme.durQuick
                                    }
                                }
                            }
                        }
                    }

                    Toggle {
                        visible: line.modelData.kind === "toggle"
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.dp(24)
                        anchors.verticalCenter: parent.verticalCenter
                        on: quick.isOn(line.modelData)
                    }

                    Kit.Touch {
                        current: line.focused
                        action: ""
                        onPicked: {
                            quick.zone = "panel";
                            quick.index = line.index;
                            quick.select(line.modelData);
                        }
                    }
                }
            }
        }
    }

    Row {
        id: scope

        objectName: "quickScope"
        visible: quick.scoped
        x: scroller.x + Theme.dp(24)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight)
        width: scroller.width - Theme.dp(48)
        height: Theme.dp(56) * Math.max(1, Theme.textScale)
        spacing: Theme.dp(12)

        Label {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, scope.width - allGlyph.width - allLabel.width - scope.spacing * 2)
            text: "For " + (quick.session && quick.session.title ? quick.session.title : "this game") + " only"
            elide: Text.ElideRight
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }

        HintGlyph {
            id: allGlyph
            anchors.verticalCenter: parent.verticalCenter
            glyph: "Y"
            unit: Theme.dp(28)
        }

        Label {
            id: allLabel
            anchors.verticalCenter: parent.verticalCenter
            text: "All Games"
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }
    }

    Kit.Swipe {
        flickable: scroller
        ease: scrollEase
    }
}
