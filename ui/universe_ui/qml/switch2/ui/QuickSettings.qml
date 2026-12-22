import QtQuick
import "../core"
import "../sound"
import "../../ui/Controls.js" as Controls

// Quick Settings over the running game (the Switch 2 look's overlay): the rows of the console's panel that a PC honours, drawn from the look's Theme.
FocusScope {
    id: qs
    objectName: "quickSettings"

    // A launch the core has not made a session of yet stands in: its id and title alone.
    readonly property var session: api.universe.currentSession || api.home.pending
    readonly property bool open: api.home.open
    readonly property bool loading: api.home.loading
    readonly property bool shown: open && !hidden
    readonly property var brightness: api.system.controls.filter(function (c) {
        return c.id === "brightness";
    })[0]
    readonly property bool sleeps: api.system.actions.indexOf("suspend") >= 0
    // Over the poster of a game still loading there is nothing to shoot or tune: the sound and Sleep Mode alone.
    readonly property var rows: {
        var out = [];
        if (brightness)
            out.push({
                id: "brightness",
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
        if (!loading)
            out.push({
                id: "ask",
                kind: "action",
                label: "Ask about the game"
            }, {
                id: "shot",
                kind: "action",
                label: "Screenshot"
            }, {
                id: "controller",
                kind: "action",
                label: "Controllers"
            }, {
                id: "hud",
                kind: "toggle",
                label: "Performance overlay"
            }, {
                id: "fps",
                kind: "value",
                label: "Frame rate limit"
            });
        // Alone over a game, nothing may freeze: the gamescope that paints the panel would stop.
        if (!loading && !api.home.overlayOnly)
            out.push({
                id: "pause",
                kind: "toggle",
                label: "Pause game on HOME"
            });
        if (sleeps)
            out.push({
                id: "sleep",
                kind: "action",
                label: "Sleep Mode"
            });
        return out;
    }
    readonly property var current: rows[Math.max(0, Math.min(rows.length - 1, index))]

    property bool hidden: false
    property int index: 0
    property var vals: ({})

    focus: true

    // Slot results are not bindings: reread on open, then patched by the change that was just made.
    function refresh() {
        var rt = api.home.runtime();
        vals = {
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

    // A fraction 0..1 for a range row's bar.
    function fraction(item) {
        if (item.id === "vol")
            return Math.max(0, Math.min(1, (vals.vol || 0) / 100));
        if (!brightness)
            return 0;
        return Math.max(0, Math.min(1, (vals.brightness - brightness.min) / Math.max(1, brightness.max - brightness.min)));
    }

    function valueText(item) {
        switch (item.id) {
        case "vol":
            return vals.mute ? "Muted" : (vals.vol || 0) + "%";
        case "brightness":
            return Math.round(fraction(item) * 100) + "%";
        case "output":
            return outputName(vals.output);
        case "fps":
            return vals.fps === "auto" ? "Auto" : vals.fps === "none" ? "None" : String(vals.fps);
        }
        return "";
    }

    function isOn(item) {
        return item.id === "hud" ? !!vals.hud : !!vals.pause;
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
            Sound.play("ok");
            hidden = true;
            shotTimer.restart();
            break;
        case "ask":
            api.ask.openPanel();
            break;
        case "controller":
            Sound.play("ok");
            api.home.toLauncher("controller");
            break;
        case "sleep":
            Sound.play("ok");
            api.home.closeDock();
            api.system.run("suspend");
            break;
        default:
            step(item, 1);
        }
    }

    function back() {
        Sound.play("back");
        api.home.closeDock();
    }

    onOpenChanged: {
        if (open) {
            index = 0;
            hidden = false;
            refresh();
            api.home.volume("get", 0);
            api.home.loadOutputs();
            Sound.play("open");
            forceActiveFocus();
        }
    }

    onLoadingChanged: index = 0

    Connections {
        target: api.home
        function onVolumeChanged() {
            qs.patch("vol", api.home.volumePercent);
            qs.patch("mute", api.home.muted);
        }
        function onOutputsChanged() {
            if (!outputApply.running)
                qs.patch("output", qs.currentOutput());
        }
        function onChanged() {
            if (qs.open && qs.vals.pause !== api.home.pauseOnHome)
                qs.patch("pause", api.home.pauseOnHome);
        }
        function onScreenshotGrabbed() {
            if (qs.open)
                qs.hidden = false;
        }
        function onScreenshotTaken(path) {
            if (qs.open)
                qs.hidden = false;
        }
    }

    // Stepping through the outputs switches once the cursor rests: each switch can change a card's profile.
    Timer {
        id: outputApply
        interval: 500
        onTriggered: {
            if (qs.vals.output !== qs.currentOutput())
                api.home.setOutput(qs.vals.output);
        }
    }

    Timer {
        id: brightnessApply
        interval: 400
        onTriggered: {
            if (qs.brightness && String(qs.vals.brightness) !== String(qs.brightness.value))
                api.system.setFor(qs.session ? qs.session.id : "", "brightness", String(qs.vals.brightness));
        }
    }

    Timer {
        id: shotTimer
        interval: Theme.durFade + 60
        onTriggered: api.home.screenshot()
    }

    Binding {
        target: Theme
        property: "vscale"
        value: qs.height / 1080
        when: qs.height > 0
        restoreMode: Binding.RestoreNone
    }

    Item {
        id: band
        objectName: "quickSettingsBand"

        anchors.fill: parent
        opacity: qs.shown ? 1.0 : 0.0
        visible: opacity > 0.001

        // A click on the game behind the panel, or a right click anywhere, closes it.
        TapHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onTapped: qs.back()
        }

        Behavior on opacity {
            SequentialAnimation {
                NumberAnimation {
                    duration: Theme.durQuick
                    easing.type: Easing.OutCubic
                }
                ScriptAction {
                    script: if (!qs.open)
                        api.home.dockClosed()
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.scrim
        }

        Rectangle {
            id: card
            objectName: "quickSettingsCard"

            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(Theme.edgeMargin)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(700)
            height: list.height + Theme.dp(48)
            radius: Theme.dp(Theme.radiusTile)
            color: Theme.dialog

            TapHandler {
                // Swallows the tap: only the game behind closes the panel.
                gesturePolicy: TapHandler.ReleaseWithinBounds
            }

            Column {
                id: list

                x: Theme.dp(24)
                y: Theme.dp(24)
                width: parent.width - Theme.dp(48)

                Repeater {
                    model: qs.rows

                    Item {
                        id: line

                        required property var modelData
                        required property int index
                        readonly property bool focused: qs.index === index

                        objectName: "quickRow-" + modelData.id
                        width: list.width
                        height: Theme.dp(92)

                        FocusPill {
                            anchors.fill: parent
                            focused: line.focused
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.dp(28)
                            anchors.verticalCenter: parent.verticalCenter
                            text: line.modelData.label
                            color: Theme.text
                            font.family: Theme.sans
                            font.pixelSize: Theme.sp(Theme.fontBody)
                        }

                        Rectangle {
                            visible: line.modelData.kind === "range"
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.dp(160)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.dp(220)
                            height: Theme.dp(10)
                            radius: height / 2
                            color: Theme.toggleOff

                            Rectangle {
                                width: parent.width * qs.fraction(line.modelData)
                                height: parent.height
                                radius: height / 2
                                color: Theme.accentStrong
                            }
                        }

                        Text {
                            visible: line.modelData.kind !== "toggle" && line.modelData.kind !== "action"
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.dp(28)
                            anchors.verticalCenter: parent.verticalCenter
                            width: line.modelData.kind === "range" ? Theme.dp(110) : implicitWidth
                            horizontalAlignment: Text.AlignRight
                            text: qs.valueText(line.modelData)
                            color: Theme.textSecondary
                            elide: Text.ElideLeft
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: Theme.dp(14)
                            font.family: Theme.sans
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }

                        Toggle {
                            visible: line.modelData.kind === "toggle"
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.dp(28)
                            anchors.verticalCenter: parent.verticalCenter
                            on: qs.isOn(line.modelData)
                        }

                        TapHandler {
                            onTapped: {
                                qs.index = line.index;
                                qs.select(line.modelData);
                            }
                        }
                    }
                }
            }
        }
    }

    Keys.onPressed: function (event) {
        if (!qs.open) {
            event.accepted = false;
            return;
        }
        event.accepted = true;
        var arrow = event.key === Qt.Key_Left || event.key === Qt.Key_Right;
        if (event.isAutoRepeat && !arrow && event.key !== Qt.Key_Up && event.key !== Qt.Key_Down)
            return;
        if (arrow)
            step(current, event.key === Qt.Key_Left ? -1 : 1);
        else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            var to = index + (event.key === Qt.Key_Up ? -1 : 1);
            if (to < 0 || to >= rows.length)
                Sound.play("edge");
            else {
                index = to;
                Sound.play("tick");
            }
        } else if (api.keys.isAccept(event))
            select(current);
        else if (api.keys.isCancel(event))
            back();
        else
            event.accepted = false;
    }
}
