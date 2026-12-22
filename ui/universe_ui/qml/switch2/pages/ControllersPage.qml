import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../kit" as Kit
import "../../ui/PadHistory.js" as History

FocusScope {
    id: page

    objectName: "controllersPage"
    property var shell: null
    // { key }: a search hit lands on that row, the Advanced row opened if it sits behind it.
    property var args: ({})
    readonly property var controller: api.screens.controller

    readonly property bool testing: controller.testing
    readonly property bool walking: controller.walking
    readonly property bool learning: controller.learning !== ""
    readonly property var step: controller.walkStep
    property var pressed: ({})
    property var axes: ({})
    // Newest first: { slot, label, dt }.
    property var inputs: []
    property var log: History.fresh()
    property string unknownCode: ""

    readonly property var hints: testing ? [
        {
            glyph: "B",
            label: "Hold to finish"
        },
        {
            glyph: "Start",
            label: ""
        },
        {
            glyph: "Select",
            label: "Finish"
        }
    ] : walking ? [] : learning ? [
        {
            glyph: "B",
            label: "Stop learning"
        }
    ] : [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "OK"
        }
    ]

    signal closeRequested

    function startWalk() {
        if (controller.startWalk())
            Sound.play("ok");
        else
            Sound.play("edge");
    }

    focus: true

    function pairController() {
        Sound.play("ok");
        shell.push("pages/SettingsPage.qml", {
            section: "bluetooth",
            pads: true
        });
    }

    readonly property var entries: {
        var out = api.system.bluetooth ? [
            {
                key: "pair",
                label: "Pair New Controller",
                type: "action",
                display: "",
                detail: "Hold its pairing button until the lights blink",
                icon: "bluetooth"
            }
        ] : [], source = controller.rows, buttons = [];
        for (var i = 0; i < source.length; i++) {
            var r = source[i];
            if (r.key === "test" || r.key === "walk" || r.key === "rumble")
                out.push({
                    key: r.key,
                    label: r.label,
                    type: "action",
                    display: "",
                    detail: r.display,
                    icon: "gamepad"
                });
            else if (r.key === "device")
                out.push({
                    key: "device",
                    label: r.label,
                    type: "enum",
                    display: r.display,
                    choices: r.choices,
                    value: r.value,
                    form: i
                });
            else if (String(r.key).indexOf("controller.layout.") === 0 || String(r.key).indexOf("controller.light.") === 0)
                out.push({
                    key: r.key,
                    label: r.label,
                    type: "enum",
                    display: r.display,
                    detail: r.detail,
                    choices: r.choices,
                    value: r.value,
                    form: i
                });
            else if (r.type === "info")
                out.push({
                    key: "",
                    label: r.label,
                    type: "note",
                    display: "",
                    detail: r.detail,
                    disabled: true
                });
            else if (r.slot !== undefined)
                buttons.push({
                    key: r.slot,
                    label: r.label,
                    type: "action",
                    display: "",
                    detail: r.display,
                    slot: r.slot,
                    family: r.family,
                    bound: r.bound,
                    press: r.press,
                    hold: r.hold
                });
        }
        // Each pad reconnected by A, then a look for pads missed: from the HOME menu while a game runs too.
        controller.devices.forEach(function (d) {
            out.push({
                key: "reconnect:" + d.id,
                pad: d.id,
                label: d.name,
                type: "action",
                display: "Reconnect",
                detail: d.bus === "bluetooth" ? "Bluetooth" : "Cable: pull it out and plug it back in",
                icon: "gamepad"
            });
        });
        out.push({
            key: "find",
            label: "Find Controllers",
            type: "action",
            display: "",
            detail: "Look again for a controller Universe does not show",
            icon: "search"
        });
        if (buttons.length > 0) {
            out.push({
                heading: true,
                label: "Buttons",
                display: ""
            });
            out = out.concat(buttons);
        }
        // The Timing and HOME cards behind the Advanced row.
        var gate = source.findIndex(function (r) {
            return r.key === "advanced";
        });
        if (gate >= 0) {
            out.push({
                key: "advanced",
                label: "Advanced",
                type: "action",
                display: "",
                detail: source[gate].detail,
                form: gate
            });
            if (controller.showAdvanced) {
                var section = "";
                source.forEach(function (r, i) {
                    if (!r.advanced)
                        return;
                    if (r.section !== section) {
                        section = r.section;
                        out.push({
                            heading: true,
                            label: section,
                            display: ""
                        });
                    }
                    out.push({
                        key: r.key,
                        label: r.label,
                        type: r.type,
                        display: r.display,
                        detail: r.detail,
                        choices: r.choices,
                        value: r.value,
                        form: i
                    });
                });
            }
        }
        return out;
    }

    function landNow() {
        if (args && args.walk) {
            args = {};
            Qt.callLater(startWalk);
            return;
        }
        var key = args && args.key ? args.key : "";
        if (key === "")
            return;
        controller.reveal(key, "");
        Qt.callLater(function () {
            var at = entries.findIndex(function (e) {
                return e.key === key;
            });
            if (at >= 0)
                rows.index = at;
        });
    }

    readonly property string focusedSlot: rows.cursorShown && rows.currentRow && rows.currentRow.slot ? rows.currentRow.slot : ""

    function labelOf(slot) {
        var bound = controller.rows;
        var hit = bound.filter(function (r) {
            return r.slot === slot;
        })[0];
        return hit ? hit.label : slot;
    }

    function toggled(set, key, on) {
        var next = Object.assign({}, set);
        delete next[key];
        if (on)
            next[key] = true;
        return next;
    }

    function press(slot, down) {
        pressed = toggled(pressed, slot, down);
        var logged = History.press(log, slot, down, labelOf(slot), Date.now());
        if (logged)
            inputs = logged;
    }

    function axis(name, value) {
        var next = Object.assign({}, axes);
        next[name] = value;
        axes = next;
        var logged = History.axis(log, name, value, labelOf, Date.now());
        if (logged)
            inputs = logged;
    }

    function clearArt() {
        pressed = ({});
        axes = ({});
        log = History.fresh();
        inputs = [];
        holdOut.stop();
    }

    function activate(index, row) {
        if (row.key === "advanced") {
            Sound.play("ok");
            controller.showAdvanced = !controller.showAdvanced;
            if (controller.showAdvanced)
                Qt.callLater(function () {
                    rows.index = Math.min(entries.length - 1, index + 2);
                });
        } else if (row.type === "bool") {
            Sound.play("select");
            controller.toggle(row.form);
        } else if (String(row.key).indexOf("controller.layout.") === 0) {
            Sound.play("ok");
            var layouts = row.choices || [];
            shell.pick({
                title: row.label,
                choices: layouts,
                index: layouts.indexOf(String(row.value))
            }, function (i) {
                if (i >= 0)
                    controller.setValue(row.form, layouts[i]);
            });
        } else if (String(row.key).indexOf("controller.") === 0) {
            rows.edit(row, function (value) {
                controller.setValue(row.form, value);
            });
        } else if (row.key === "test") {
            if (controller.setTesting(true))
                Sound.play("ok");
            else
                Sound.play("edge");
        } else if (row.key === "walk") {
            startWalk();
        } else if (row.key === "rumble") {
            if (controller.rumble())
                Sound.play("ok");
            else
                Sound.play("edge");
        } else if (row.key === "pair") {
            pairController();
        } else if (row.pad) {
            Sound.play("ok");
            controller.reconnect(row.pad);
        } else if (row.key === "find") {
            Sound.play("ok");
            controller.rescan();
        } else if (row.key === "device") {
            Sound.play("ok");
            var choices = row.choices || [];
            shell.pick({
                title: "Controller",
                choices: choices,
                index: choices.indexOf(String(row.value))
            }, function (i) {
                if (i >= 0)
                    controller.setValue(row.form, choices[i]);
            });
        } else if (row.slot !== undefined) {
            Sound.play("ok");
            slotMenu(row);
        } else {
            Sound.play("edge");
        }
    }

    function slotMenu(row) {
        var items = row.bound ? [] : [
            {
                label: "Learn the button",
                act: "learn"
            }
        ];
        if (!row.home)
            items.push({
                label: "On press…",
                act: "press"
            }, {
                label: "On hold…",
                act: "hold"
            });
        if (row.press)
            items.push({
                label: "Clear press",
                act: "clear-press"
            });
        if (row.hold)
            items.push({
                label: "Clear hold",
                act: "clear-hold"
            });
        if (row.bound)
            items.push({
                label: "Learn the button again",
                act: "learn"
            });
        shell.menu(row.label, items, function (act) {
            slotAction(row, act);
        });
    }

    function slotAction(row, action) {
        if (action === "learn") {
            if (controller.learn(row.slot)) {
                Sound.play("ok");
                shell.showToast("Press the button on the controller…");
            }
        } else if (action === "press" || action === "hold") {
            presetMenu(row, action);
        } else if (action === "clear-press" || action === "clear-hold") {
            Sound.play("select");
            controller.unbind(row.slot, action.substring(6));
        }
    }

    function presetMenu(row, trigger) {
        var items = controller.presets.filter(function (p) {
            return !(p.hold_only && trigger !== "hold") && p.id !== "keys" && p.id !== "command";
        }).map(function (p) {
            return {
                label: p.label,
                id: "preset:" + p.id
            };
        });
        items.push({
            label: "Key combo…",
            id: "keys"
        }, {
            label: "Command…",
            id: "command"
        });
        var labels = items.map(function (i) {
            return i.label;
        }), ids = items.map(function (i) {
            return i.id;
        });
        var current = trigger === "hold" ? row.hold : row.press;
        var index = current ? ids.indexOf(current.action === "keys" || current.action === "command" ? current.action : "preset:" + current.action) : 0;
        shell.pick({
            title: row.label + " · " + (trigger === "press" ? "On press" : "On hold"),
            choices: labels,
            index: Math.max(0, index)
        }, function (i) {
            if (i < 0)
                return;
            var id = ids[i];
            if (id.indexOf("preset:") === 0) {
                Sound.play("select");
                controller.bind(row.slot, trigger, id.substring(7), "", "");
            } else {
                var value = current && current.action === id ? current[id] : "";
                shell.prompt({
                    title: (id === "keys" ? "Key combo for " : "Command for ") + row.label,
                    value: value,
                    max: 200
                }, function (text) {
                    if (text !== null && text !== undefined && text !== "") {
                        Sound.play("select");
                        controller.bind(row.slot, trigger, id, id === "keys" ? text : "", id === "command" ? text : "");
                    }
                });
            }
        });
    }

    Component.onCompleted: {
        controller.showAdvanced = false;
        controller.load();
        controller.suspend();
        landNow();
    }
    Component.onDestruction: controller.resume()
    onArgsChanged: landNow()

    onTestingChanged: {
        clearArt();
        artToggled("test");
    }
    onWalkingChanged: artToggled("walk")

    function artToggled(key) {
        if (testing || walking) {
            tester.forceActiveFocus();
            return;
        }
        var i = entries.map(function (e) {
            return e.key;
        }).indexOf(key);
        if (i >= 0)
            rows.index = i;
        rows.forceActiveFocus();
    }

    function walkKey(event) {
        if (api.keys.isCancel(event)) {
            Sound.play("back");
            controller.cancelWalk();
        } else if (api.keys.isAccept(event)) {
            Sound.play("ok");
            controller.finishWalk();
        } else if (event.key === Qt.Key_Left) {
            Sound.play(controller.backStep() ? "tick" : "edge");
        }
    }

    onLearningChanged: unknownCode = ""

    Timer {
        id: unknownOut
        interval: 4000
        onTriggered: page.unknownCode = ""
    }

    Timer {
        id: holdOut
        interval: 1000
        onTriggered: {
            Sound.play("back");
            page.controller.setTesting(false);
        }
    }

    Connections {
        target: page.controller
        function onButtonPressed(id, slot, isDown) {
            if (id !== page.controller.current)
                return;
            page.press(slot, isDown);
            if (!page.testing)
                return;
            if (slot === "east")
                holdOut.running = isDown;
            if (isDown && page.pressed.start && page.pressed.select) {
                Sound.play("back");
                page.controller.setTesting(false);
            }
        }
        function onAxisMoved(id, axis, value) {
            if (id === page.controller.current)
                page.axis(axis, value);
        }
        function onUnknownPressed(id, code) {
            if (page.learning || id !== page.controller.current)
                return;
            page.unknownCode = code;
            unknownOut.restart();
        }
        function onLearned(family, slot, code) {
            page.shell.showToast(page.labelOf(slot) + " is now " + code);
        }
        function onMessage(text) {
            page.shell.showToast(text);
        }
    }

    property real pulse: 0.15
    SequentialAnimation on pulse {
        running: page.learning
        loops: Animation.Infinite
        NumberAnimation {
            to: 0.55
            duration: 500
            easing.type: Easing.InOutSine
        }
        NumberAnimation {
            to: 0.15
            duration: 500
            easing.type: Easing.InOutSine
        }
    }

    PageHeader {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        icon: "controllers"
        title: "Controllers"
    }

    Rectangle {
        id: panel

        x: page.testing ? Theme.dp(Theme.edgeMargin) : Theme.dp(120)
        y: Theme.dp(180)
        width: page.testing ? parent.width - Theme.dp(Theme.edgeMargin) * 2 : hairline.x - Theme.dp(60) - x
        height: page.testing ? parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(30) : Theme.dp(560)
        radius: Theme.dp(12)
        color: Theme.padPanel

        Behavior on x {
            Ease {}
        }
        Behavior on width {
            Ease {}
        }
        Behavior on height {
            Ease {}
        }

        Base.PadArt {
            anchors.fill: parent
            anchors.margins: Theme.dp(40)
            anchors.rightMargin: page.testing ? history.width + Theme.dp(60) : Theme.dp(40)
            opacity: page.controller.connected ? 1.0 : 0.38
            family: page.controller.family
            focusedSlot: page.focusedSlot
            learningSlot: page.controller.learning
            unbound: page.controller.connected ? page.controller.unboundSlots : []
            pressed: page.pressed
            axes: page.axes
            pulse: page.pulse
            readouts: page.testing

            Behavior on opacity {
                Ease {
                    duration: Theme.durFade
                }
            }
        }

        Rectangle {
            id: history

            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            anchors.margins: Theme.dp(24)
            width: Theme.dp(440)
            radius: Theme.dp(10)
            color: Theme.padHistory
            visible: page.testing

            Label {
                id: historyTitle
                x: Theme.dp(24)
                y: Theme.dp(20)
                text: "History"
                color: Theme.padHistoryNote
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            Label {
                anchors.centerIn: parent
                visible: page.inputs.length === 0
                text: page.controller.connected ? "Press anything on the pad" : "Connect a controller"
                color: Theme.padHistoryNote
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            Column {
                anchors.top: historyTitle.bottom
                anchors.topMargin: Theme.dp(12)
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: Theme.dp(12)
                spacing: Theme.dp(2)

                Repeater {
                    model: page.inputs

                    Rectangle {
                        readonly property bool newest: index === 0
                        readonly property var entry: modelData || ({})
                        readonly property color ink: newest ? Theme.padHistoryInk : Theme.padHistoryDim
                        // A gap under 30 ms is not a human's second press: the pad double-fired.
                        readonly property bool doubled: entry.dt !== null && entry.dt !== undefined && entry.dt < 30

                        width: parent.width
                        height: Theme.dp(50)
                        radius: Theme.dp(8)
                        color: newest ? Theme.padHistoryNewest : "transparent"

                        Base.PadGlyph {
                            id: glyph
                            x: Theme.dp(12)
                            anchors.verticalCenter: parent.verticalCenter
                            family: page.controller.family
                            slot: entry.slot || ""
                            unit: Theme.dp(32)
                            ink: parent.ink
                        }

                        Label {
                            anchors.left: glyph.right
                            anchors.leftMargin: Theme.dp(12)
                            anchors.right: gap.left
                            anchors.rightMargin: Theme.dp(8)
                            anchors.verticalCenter: parent.verticalCenter
                            text: entry.label || ""
                            color: parent.ink
                            elide: Text.ElideRight
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: Theme.dp(14)
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }

                        Label {
                            id: gap
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.dp(12)
                            anchors.verticalCenter: parent.verticalCenter
                            text: entry.dt === null || entry.dt === undefined ? "" : "+" + entry.dt + " ms"
                            color: parent.doubled ? Theme.barOrange : Theme.padHistoryGap
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }
                    }
                }
            }
        }
    }

    Column {
        anchors.top: panel.bottom
        anchors.topMargin: Theme.dp(30)
        anchors.horizontalCenter: panel.horizontalCenter
        spacing: Theme.dp(8)
        visible: !page.testing

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: !page.walking
            text: page.controller.connected ? "Controllers" : "Connect a controller"
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Item {
            objectName: "pairController"
            anchors.horizontalCenter: parent.horizontalCenter
            visible: !page.walking && !page.controller.connected && api.system.bluetooth
            width: pairRow.width
            height: pairRow.height

            Row {
                id: pairRow
                spacing: Theme.dp(12)

                Glyph {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(32)
                    height: width
                    kind: "bluetooth"
                    tint: Theme.accent
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Pair New Controller · or plug one in with a USB cable"
                    color: Theme.accent
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }
            }

            Kit.Touch {
                onPicked: page.pairController()
            }
        }

        Repeater {
            model: page.walking ? [] : page.controller.devices

            Row {
                readonly property var battery: {
                    var sources = api.power.sources;
                    return sources.find(function (s) {
                        return s.inputs.indexOf(modelData.id) >= 0;
                    }) || null;
                }

                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.dp(14)

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(12)
                    height: width
                    radius: Theme.dp(2)
                    color: modelData.id === page.controller.current ? Theme.okGreen : Theme.textDisabled
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.name + (modelData.bus ? " · " + (modelData.bus === "bluetooth" ? "Bluetooth" : modelData.bus === "usb" ? "USB" : modelData.bus) : "")
                }

                Battery {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: parent.battery !== null
                    percent: parent.battery ? parent.battery.percent : 0
                    charging: parent.battery ? parent.battery.charging : false
                }
            }
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: page.controller.connected && page.learning && !page.walking
            text: "Press the button on the controller"
            color: Theme.accent
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: page.walking
            text: page.walking ? page.step.prompt || "" : ""
            color: Theme.accent
            font.pixelSize: Theme.sp(Theme.fontBody)
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: page.walking
            text: page.walking ? "Step " + page.step.index + " of " + page.step.count + " · skipped in " + page.step.seconds + " s" : ""
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.dp(4)
            visible: page.walking

            Repeater {
                model: [
                    {
                        label: "Previous button (←)",
                        action: "Left"
                    },
                    {
                        label: "Keep and finish (Enter)",
                        action: "Accept"
                    },
                    {
                        label: "Cancel, undo all (Esc)",
                        action: "Cancel"
                    }
                ]

                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: modelData.action !== "Left" || page.step.back === true
                    text: modelData.label
                    font.pixelSize: Theme.sp(Theme.fontSmall)

                    Kit.Touch {
                        direct: true
                        action: modelData.action
                    }
                }
            }
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            width: panel.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            visible: page.controller.connected && !page.learning && page.unknownCode !== ""
            text: page.unknownCode + " is not one of the pad's buttons yet: learn it from a row"
            color: Theme.accent
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: page.controller.connected && !page.learning && page.unknownCode === "" && page.controller.unboundSlots.length > 0
            text: "Dashed buttons have no code on this connection: learn them"
            color: Theme.textMuted
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Rectangle {
        id: hairline

        x: rows.x - Theme.dp(50)
        y: Theme.dp(160)
        width: 1
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
        color: Theme.hairline
        visible: !page.testing
    }

    SettingsRows {
        id: rows

        shell: page.shell
        x: parent.width - width - Theme.dp(130)
        y: Theme.dp(170)
        width: Theme.dp(560)
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
        focus: !page.testing && !page.walking
        model: page.entries
        opacity: page.testing ? 0.0 : 1.0
        visible: opacity > 0.01

        Behavior on opacity {
            Ease {}
        }

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedLeft: Sound.play("edge")
        onEscapedDown: Sound.play("edge")

        Keys.onPressed: function (event) {
            if (event.isAutoRepeat)
                return;
            if (api.keys.isCancel(event) && page.learning) {
                event.accepted = true;
                Sound.play("back");
                page.controller.cancelLearn();
            }
        }
    }

    FocusScope {
        id: tester

        anchors.fill: panel
        focus: page.testing || page.walking

        Keys.onPressed: function (event) {
            event.accepted = true;
            if (event.isAutoRepeat)
                return;
            if (page.walking) {
                page.walkKey(event);
            } else if (api.keys.isCancel(event)) {
                Sound.play("back");
                page.controller.setTesting(false);
            }
        }
        Keys.onReleased: function (event) {
            event.accepted = true;
        }
    }
}
