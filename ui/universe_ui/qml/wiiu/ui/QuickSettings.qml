import QtQuick
import "../core"
import "../sound"
import "../../ui/Controls.js" as Controls

// The HOME Menu over the running game: the suspended game and its buttons on top, the sliders, a row of round icons.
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
    readonly property var ownBattery: api.power.sources.find(function (s) {
        return s.kind === "system";
    }) || null
    readonly property var padBatteries: api.power.sources.filter(function (s) {
        return s.kind === "pad";
    })
    // Over the poster of a game still loading there is nothing to shoot or tune: the sound and Sleep Mode alone.
    readonly property var rows: {
        function act(id, label) {
            return {
                id: id,
                kind: "action",
                label: label
            };
        }
        if (asking)
            return [act("keep", "Keep Playing"), act("quit", "Close Software")];
        var out = [];
        if (!loading)
            out.push(act("controller", "Controller Settings"), act("quit", "Close Software"), act("resume", "Resume"), act("menu", "Universe Menu"));
        out.push({
            id: "vol",
            kind: "range",
            label: "Volume"
        });
        if (brightness)
            out.push({
                id: "brightness",
                kind: "range",
                label: "Brightness"
            });
        if (api.home.outputs.length > 1)
            out.push({
                id: "output",
                kind: "value",
                label: "Sound output"
            });
        if (!loading)
            out.push(act("ask", "Ask about the game"), act("shot", "Screenshot"), {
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
            out.push(act("sleep", "Sleep Mode"));
        return out;
    }
    // What the cursor crosses with up and down: the corner tab, the buttons, one line per slider, the icons.
    readonly property var lines: {
        var tab = [], buttons = [], sliders = [], icons = [];
        rows.forEach(function (r, i) {
            if (r.id === "controller")
                tab.push(i);
            else if (qs.isButton(r.id))
                buttons.push(i);
            else if (r.kind === "range")
                sliders.push([i]);
            else
                icons.push(i);
        });
        return [tab, buttons].concat(sliders, [icons]).filter(function (l) {
            return l.length > 0;
        });
    }
    readonly property var game: session ? api.allGames.byId(session.id) : null
    readonly property string art: game ? String(game.assets.square || game.assets.boxFront || "") : ""
    readonly property string heading: loading ? "Loading Software" : vals.pause && !api.home.overlayOnly ? "Suspended Software" : "Running Software"
    readonly property var current: rows[Math.max(0, Math.min(rows.length - 1, index))]
    // The cursor keeps its row when another comes or goes (a headset unplugged takes Sound output away).
    property string at: ""
    onIndexChanged: at = rows[index] ? rows[index].id : at
    onRowsChanged: {
        var i = indexOf(at);
        index = i >= 0 ? i : Math.max(0, Math.min(rows.length - 1, index));
    }

    // 0 off screen, 1 in place.
    property real rise: shown ? 1 : 0
    Behavior on rise {
        NumberAnimation {
            duration: 100
            easing.type: Easing.OutCubic
        }
    }
    property bool hidden: false
    // Close Software asks before it ends the game.
    property bool asking: false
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

    function isButton(id) {
        return id === "quit" || id === "resume" || id === "menu" || id === "keep";
    }

    function indexOf(id) {
        return rows.findIndex(function (r) {
            return r.id === id;
        });
    }

    function ask(yes) {
        asking = yes;
        index = indexOf(yes ? "keep" : "quit");
    }

    function select(item) {
        switch (item.id) {
        case "menu":
            Sound.play("ok");
            api.home.toLauncher();
            break;
        case "resume":
            back();
            break;
        case "quit":
            Sound.play("ok");
            if (!asking)
                ask(true);
            else
                api.home.stop();
            break;
        case "keep":
            Sound.play("back");
            ask(false);
            break;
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
        case "ask":
            api.ask.openPanel();
            break;
        case "shot":
            Sound.play("ok");
            hidden = true;
            shotTimer.restart();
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
        if (asking) {
            ask(false);
            return;
        }
        api.home.closeDock();
    }

    function move(dx, dy) {
        var y = lines.findIndex(function (l) {
            return l.indexOf(qs.index) >= 0;
        });
        var x = lines[y].indexOf(index);
        var line = lines[y + dy];
        if (line === undefined || dy === 0 && line[x + dx] === undefined) {
            Sound.play("edge");
            return;
        }
        index = dy === 0 ? line[x + dx] : line[Math.round(x / Math.max(1, lines[y].length - 1) * (line.length - 1))];
        Sound.play("tick");
    }

    onOpenChanged: {
        if (open) {
            asking = false;
            index = indexOf("vol");
            hidden = false;
            refresh();
            api.home.volume("get", 0);
            api.home.loadOutputs();
            Sound.play("open");
            forceActiveFocus();
        }
    }

    onLoadingChanged: {
        asking = false;
        index = indexOf("vol");
    }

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

        // What is behind stays seen while the menu arrives: the dim completes well after it.
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0.93, 0.945, 0.94, 0.92)
            opacity: qs.shown ? 1 : 0

            Behavior on opacity {
                NumberAnimation {
                    duration: 300
                }
            }
        }

        Item {
            id: card
            objectName: "quickSettingsCard"

            anchors.fill: parent

            TapHandler {
                // Swallows the tap: only the corner at the foot closes the menu.
                gesturePolicy: TapHandler.ReleaseWithinBounds
            }

            // The console brings the menu in from both edges at once.
            Item {
                id: upper
                objectName: "homeMenuTop"

                y: -(1 - qs.rise) * Theme.dp(240)
                width: parent.width
                height: parent.height
                opacity: qs.rise

                Rectangle {
                    id: panel

                    x: Theme.dp(8)
                    y: Theme.dp(100)
                    width: parent.width - 2 * x
                    height: Theme.dp(540)
                    radius: Theme.dp(50)
                    gradient: Gradient {
                        GradientStop {
                            position: 0.0
                            color: "#7c807f"
                        }
                        GradientStop {
                            position: 1.0
                            color: "#999d9c"
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: Theme.dp(142)
                    color: "#4f5251"

                    Rectangle {
                        x: Theme.dp(56)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(108)
                        height: width
                        radius: Theme.dp(20)
                        color: "#eef1f0"

                        Image {
                            anchors.fill: parent
                            anchors.margins: Theme.dp(8)
                            source: Qt.resolvedUrl("../assets/icons/avatar.svg")
                            sourceSize: Qt.size(192, 192)
                            mipmap: true
                        }
                    }

                    Label {
                        x: Theme.dp(194)
                        anchors.verticalCenter: parent.verticalCenter
                        text: Qt.formatDate(new Date(), "d/M (ddd)") + "   " + Theme.clock
                        color: "white"
                        font.pixelSize: Theme.sp(44)
                    }

                    Row {
                        // Clear of the corner tab on a narrow screen.
                        x: Math.min(Theme.dp(830), parent.width - Theme.dp(384) - width)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.dp(16)

                        Glyph {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.dp(60)
                            height: width
                            kind: "gamepad"
                            tint: "white"
                        }

                        Battery {
                            anchors.verticalCenter: parent.verticalCenter
                            base: "white"
                            opacity: qs.ownBattery ? 1 : 0.35
                            present: qs.ownBattery !== null
                            percent: qs.ownBattery ? qs.ownBattery.percent : 0
                            charging: qs.ownBattery ? qs.ownBattery.charging : false
                        }

                        Repeater {
                            model: 4

                            Row {
                                id: slot

                                required property int index
                                readonly property var source: qs.padBatteries[index] || null

                                anchors.verticalCenter: parent.verticalCenter
                                leftPadding: Theme.dp(20)
                                spacing: Theme.dp(8)
                                opacity: source ? 1 : 0.35

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: slot.index + 1
                                    color: "white"
                                    font.family: Theme.sans
                                    font.pixelSize: Theme.dp(36)
                                }

                                Battery {
                                    anchors.verticalCenter: parent.verticalCenter
                                    base: "white"
                                    present: slot.source !== null
                                    percent: slot.source ? slot.source.percent : 0
                                    charging: slot.source ? slot.source.charging : false
                                }
                            }
                        }
                    }
                }

                Text {
                    y: Theme.dp(170)
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: qs.asking ? "Close this software? Unsaved progress will be lost." : qs.heading
                    color: "white"
                    elide: Text.ElideRight
                    font.family: Theme.sans
                    font.pixelSize: Theme.sp(40)
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Theme.dp(262)
                    height: Theme.dp(110)
                    spacing: Theme.dp(26)

                    Image {
                        id: icon

                        anchors.verticalCenter: parent.verticalCenter
                        width: status === Image.Ready ? Theme.dp(96) : 0
                        height: Theme.dp(96)
                        source: qs.art
                        sourceSize: Qt.size(192, 192)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, Theme.dp(1300))
                        text: qs.session ? String(qs.session.title || "") : ""
                        color: "white"
                        elide: Text.ElideRight
                        font.family: Theme.sans
                        font.weight: Font.Medium
                        font.pixelSize: Theme.sp(58)
                    }
                }

                Row {
                    id: buttonRow

                    // The three side by side are 1792 wide: a 16:10 screen is narrower.
                    readonly property real squeeze: Math.min(1, (qs.width - Theme.dp(100)) / Theme.dp(1792))

                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Theme.dp(420)
                    spacing: Theme.dp(26)

                    Repeater {
                        model: qs.rows

                        Rectangle {
                            id: wide

                            required property var modelData
                            required property int index
                            readonly property bool focused: qs.index === index
                            readonly property bool grave: modelData.id === "quit"

                            readonly property string mark: modelData.id === "resume" ? "house" : modelData.id === "menu" ? "library" : ""

                            visible: qs.isButton(modelData.id)
                            objectName: visible ? "quickRow-" + modelData.id : ""
                            width: Theme.dp(modelData.id === "resume" ? 660 : 540) * buttonRow.squeeze
                            height: Theme.dp(190)
                            radius: Theme.dp(36)
                            color: grave ? "#3c3e3d" : "#fafbfb"
                            border.width: Theme.dp(8)
                            border.color: Qt.rgba(0, 0, 0, 0.18)

                            Row {
                                anchors.centerIn: parent
                                spacing: Theme.dp(22)

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: wide.mark !== ""
                                    width: Theme.dp(62)
                                    height: width
                                    radius: width / 2
                                    color: wide.mark === "house" ? Theme.text : "transparent"

                                    Image {
                                        anchors.centerIn: parent
                                        width: parent.width
                                        height: width
                                        source: wide.mark === "" ? "" : Qt.resolvedUrl("../assets/icons/" + wide.mark + ".svg")
                                        sourceSize: Qt.size(128, 128)
                                        mipmap: true
                                    }
                                }

                                // As wide as what is drawn, so a wrapped label stays against its mark.
                                Item {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: buttonText.contentWidth
                                    height: buttonText.height

                                    Text {
                                        id: buttonText

                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: Math.min(implicitWidth, wide.width - Theme.dp(wide.mark === "" ? 50 : 134))
                                        height: Math.min(implicitHeight, wide.height)
                                        text: wide.modelData.label
                                        color: wide.grave ? "white" : Theme.text
                                        elide: Text.ElideRight
                                        wrapMode: Text.WordWrap
                                        horizontalAlignment: Text.AlignHCenter
                                        lineHeight: 0.85
                                        fontSizeMode: Text.Fit
                                        minimumPixelSize: Theme.dp(28)
                                        font.family: Theme.sans
                                        font.pixelSize: Theme.sp(48)
                                    }
                                }
                            }

                            Cursor {
                                anchors.centerIn: parent
                                visible: wide.focused
                                width: parent.width + Theme.dp(26)
                                height: parent.height + Theme.dp(26)
                            }

                            TapHandler {
                                onTapped: {
                                    qs.index = wide.index;
                                    qs.select(wide.modelData);
                                }
                            }
                        }
                    }
                }

                Repeater {
                    model: qs.rows

                    Rectangle {
                        id: tab

                        required property var modelData
                        required property int index
                        readonly property bool focused: qs.index === index

                        visible: modelData.id === "controller"
                        objectName: visible ? "quickRow-controller" : ""
                        anchors.right: parent.right
                        anchors.rightMargin: -radius
                        y: -radius
                        width: Theme.dp(360) + radius
                        height: Theme.dp(130) + radius
                        radius: Theme.dp(40)
                        color: "#eef1f0"

                        Image {
                            x: Theme.dp(34)
                            y: tab.radius + Theme.dp(36)
                            width: Theme.dp(58)
                            height: width
                            source: Qt.resolvedUrl("../assets/icons/wrench.svg")
                            sourceSize: Qt.size(128, 128)
                            mipmap: true
                        }

                        Text {
                            x: Theme.dp(108)
                            y: tab.radius
                            width: Theme.dp(234)
                            height: Theme.dp(130)
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            wrapMode: Text.WordWrap
                            fontSizeMode: Text.Fit
                            minimumPixelSize: Theme.dp(20)
                            text: tab.visible ? tab.modelData.label : ""
                            color: Theme.text
                            font.family: Theme.sans
                            // Two lines of it fill the tab: it grows no further.
                            font.pixelSize: Theme.dp(36 * Math.min(Theme.textScale, 1.15))
                            lineHeight: 0.9
                        }

                        Cursor {
                            x: -Theme.dp(10)
                            y: tab.radius - Theme.dp(6)
                            visible: tab.focused && tab.visible
                            width: Theme.dp(360)
                            height: Theme.dp(140)
                        }

                        TapHandler {
                            onTapped: {
                                qs.index = tab.index;
                                qs.select(tab.modelData);
                            }
                        }
                    }
                }
            }

            Item {
                id: lower

                y: (1 - qs.rise) * Theme.dp(240)
                width: parent.width
                height: parent.height
                opacity: qs.rise

                Column {
                    id: sliders

                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Theme.dp(662)
                    spacing: Theme.dp(6)

                    Repeater {
                        model: qs.rows

                        Item {
                            id: slide

                            required property var modelData
                            required property int index
                            readonly property bool focused: qs.index === index

                            visible: modelData.kind === "range"
                            objectName: visible ? "quickRow-" + modelData.id : ""
                            width: Theme.dp(1140)
                            height: Theme.dp(66)

                            FocusPill {
                                anchors.fill: parent
                                focused: slide.focused
                            }

                            Text {
                                x: Theme.dp(32)
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(300)
                                text: slide.modelData.label
                                color: Theme.text
                                elide: Text.ElideRight
                                font.family: Theme.sans
                                font.pixelSize: Theme.sp(Theme.fontBody)
                            }

                            Rectangle {
                                x: Theme.dp(350)
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(580)
                                height: Theme.dp(14)
                                radius: height / 2
                                color: Theme.toggleOff

                                Rectangle {
                                    width: parent.width * (slide.visible ? qs.fraction(slide.modelData) : 0)
                                    height: parent.height
                                    radius: height / 2
                                    color: Theme.accentStrong
                                }
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.dp(32)
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(150)
                                horizontalAlignment: Text.AlignRight
                                text: slide.visible ? qs.valueText(slide.modelData) : ""
                                color: Theme.textSecondary
                                fontSizeMode: Text.HorizontalFit
                                minimumPixelSize: Theme.dp(14)
                                font.family: Theme.sans
                                font.pixelSize: Theme.sp(Theme.fontSmall)
                            }

                            TapHandler {
                                onTapped: {
                                    qs.index = slide.index;
                                    qs.select(slide.modelData);
                                }
                            }
                        }
                    }
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    // Clear of the back corner at the foot's left.
                    anchors.horizontalCenterOffset: Theme.dp(70)
                    y: Math.max(Theme.dp(778), sliders.y + sliders.height + Theme.dp(8))

                    Repeater {
                        model: qs.rows

                        Item {
                            id: round

                            required property var modelData
                            required property int index
                            readonly property bool focused: qs.index === index
                            readonly property bool on: modelData.kind === "toggle" && qs.isOn(modelData)

                            visible: modelData.kind !== "range" && modelData.id !== "controller" && !qs.isButton(modelData.id)
                            objectName: visible ? "quickRow-" + modelData.id : ""
                            // Seven side by side are wider than a 16:10 screen.
                            width: Math.min(Theme.dp(270), (qs.width - Theme.dp(160)) / 7)
                            height: Theme.dp(234)

                            Item {
                                id: disc

                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Theme.dp(128)
                                height: width

                                Image {
                                    anchors.fill: parent
                                    source: round.visible ? Qt.resolvedUrl("../assets/icons/" + ({
                                            ask: "ask",
                                            shot: "camera",
                                            output: "sound",
                                            hud: "chart",
                                            fps: "speed",
                                            pause: "pause",
                                            sleep: "power"
                                        })[round.modelData.id] + ".svg") : ""
                                    sourceSize: Qt.size(256, 256)
                                    mipmap: true
                                }

                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    visible: round.on
                                    width: Theme.dp(46)
                                    height: width
                                    radius: width / 2
                                    color: Theme.accentStrong
                                    border.width: Theme.dp(4)
                                    border.color: "white"

                                    Glyph {
                                        anchors.centerIn: parent
                                        width: Theme.dp(28)
                                        height: width
                                        kind: "check"
                                        tint: "white"
                                    }
                                }

                                Cursor {
                                    anchors.centerIn: parent
                                    visible: round.focused
                                    width: parent.width + Theme.dp(26)
                                    height: parent.height + Theme.dp(26)
                                }
                            }

                            Text {
                                anchors.top: disc.bottom
                                anchors.topMargin: Theme.dp(14)
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: parent.width - Theme.dp(10)
                                height: Theme.dp(86)
                                fontSizeMode: Text.Fit
                                minimumPixelSize: Theme.dp(18)
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                text: round.modelData.label + (round.modelData.kind === "toggle" ? (round.on ? ": On" : ": Off") : round.modelData.kind === "value" && round.visible ? ": " + qs.valueText(round.modelData) : "")
                                color: Theme.text
                                font.family: Theme.sans
                                font.pixelSize: Theme.sp(24)
                            }

                            TapHandler {
                                onTapped: {
                                    qs.index = round.index;
                                    qs.select(round.modelData);
                                }
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            objectName: "homeMenuClose"

            x: -radius - (1 - qs.rise) * Theme.dp(200)
            y: parent.height - Theme.dp(118)
            width: Theme.dp(140) + radius
            height: Theme.dp(118) + radius
            radius: Theme.dp(100)
            color: "white"
            border.width: Theme.dp(3)
            border.color: Theme.hairline

            Accessible.role: Accessible.Button
            Accessible.name: "Close HOME Menu"
            Accessible.onPressAction: qs.back()

            Image {
                x: parent.radius + Theme.dp(30)
                y: Theme.dp(38)
                width: Theme.dp(58)
                height: width
                source: Qt.resolvedUrl("../assets/icons/back.svg")
                sourceSize: Qt.size(128, 128)
                mipmap: true
            }

            TapHandler {
                onTapped: qs.back()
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
        if (arrow && current.kind === "range")
            step(current, event.key === Qt.Key_Left ? -1 : 1);
        else if (arrow)
            move(event.key === Qt.Key_Left ? -1 : 1, 0);
        else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down)
            move(0, event.key === Qt.Key_Up ? -1 : 1);
        else if (api.keys.isAccept(event))
            select(current);
        else if (api.keys.isCancel(event))
            back();
        else
            event.accepted = false;
    }
}
