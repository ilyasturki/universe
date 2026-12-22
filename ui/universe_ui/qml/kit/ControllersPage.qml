import QtQuick
import "../ui/PadHistory.js" as History

// Settings › Controllers: the pad's rows in `rows`, its live test, the walk through its buttons, a button learnt. The look
// draws the pad, the test's history (`inputs`) and `tester`, which holds the keys of a test or a walk.
FocusScope {
    id: page

    objectName: "controllersPage"

    required property Item rows
    required property Item tester
    // The look's own rows, over the pad's and under them, and the glyph of the Advanced one.
    property var rowsBefore: []
    property var rowsAfter: []
    property string advancedIcon: ""

    property var shell: null
    // { key }: a search hit lands on that row, the Advanced row opened if it sits behind it; { walk }: the walk starts.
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
            shell.play("ok");
        else
            shell.play("edge");
    }

    focus: true

    // The settings' search for pads.
    function pairController() {
        shell.play("ok");
        shell.push("pages/SettingsPage.qml", {
            section: "bluetooth",
            pads: true
        });
    }

    readonly property var entries: {
        var out = rowsBefore.slice(), source = controller.rows, buttons = [];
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
        out = out.concat(rowsAfter);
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
                icon: advancedIcon,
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
        if (args && args.test) {
            args = {};
            Qt.callLater(function () {
                shell.play(controller.setTesting(true) ? "ok" : "edge");
            });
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
            shell.play("ok");
            controller.showAdvanced = !controller.showAdvanced;
            if (controller.showAdvanced)
                Qt.callLater(function () {
                    rows.index = Math.min(entries.length - 1, index + 2);
                });
        } else if (row.type === "bool") {
            shell.play("select");
            controller.toggle(row.form);
        } else if (String(row.key).indexOf("controller.") === 0) {
            rows.edit(row, function (value) {
                controller.setValue(row.form, value);
            });
        } else if (row.key === "test") {
            if (controller.setTesting(true))
                shell.play("ok");
            else
                shell.play("edge");
        } else if (row.key === "walk") {
            startWalk();
        } else if (row.key === "rumble") {
            if (controller.rumble())
                shell.play("ok");
            else
                shell.play("edge");
        } else if (row.key === "pair") {
            pairController();
        } else if (row.pad) {
            shell.play("ok");
            controller.reconnect(row.pad);
        } else if (row.key === "find") {
            shell.play("ok");
            controller.rescan();
        } else if (row.key === "device") {
            shell.play("ok");
            var choices = row.choices || [];
            shell.pick({
                title: "Controller",
                choices: choices,
                index: choices.indexOf(String(row.value)),
                at: rows.anchorFor ? rows.anchorFor(index) : undefined
            }, function (i) {
                if (i >= 0)
                    controller.setValue(row.form, choices[i]);
            });
        } else if (row.slot !== undefined) {
            shell.play("ok");
            slotMenu(row);
        } else {
            shell.play("edge");
        }
    }

    function slotMenu(row) {
        var items = row.bound ? [] : [
            {
                label: "Learn the button",
                glyph: "gamepad",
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
                glyph: "gamepad",
                act: "learn",
                gap: items.length > 0
            });
        shell.menu(row.label, items, function (act) {
            slotAction(row, act);
        });
    }

    function slotAction(row, action) {
        if (action === "learn") {
            if (controller.learn(row.slot)) {
                shell.play("ok");
                shell.showToast("Press the button on the controller…");
            }
        } else if (action === "press" || action === "hold") {
            presetMenu(row, action);
        } else if (action === "clear-press" || action === "clear-hold") {
            shell.play("select");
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
                shell.play("select");
                controller.bind(row.slot, trigger, id.substring(7), "", "");
            } else {
                var value = current && current.action === id ? current[id] : "";
                shell.prompt({
                    title: (id === "keys" ? "Key combo for " : "Command for ") + row.label,
                    value: value,
                    max: 200
                }, function (text) {
                    if (text !== null && text !== undefined && text !== "") {
                        shell.play("select");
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
            shell.play("back");
            controller.cancelWalk();
        } else if (api.keys.isAccept(event)) {
            shell.play("ok");
            controller.finishWalk();
        } else if (event.key === Qt.Key_Left) {
            shell.play(controller.backStep() ? "tick" : "edge");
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
            shell.play("back");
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
                shell.play("back");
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

    function rowsKey(event) {
        if (event.isAutoRepeat || !api.keys.isCancel(event) || !learning)
            return;
        event.accepted = true;
        shell.play("back");
        controller.cancelLearn();
    }

    // The test's and the walk's: every key stays there.
    function testerKey(event) {
        event.accepted = true;
        if (event.isAutoRepeat)
            return;
        if (walking)
            walkKey(event);
        else if (api.keys.isCancel(event)) {
            shell.play("back");
            controller.setTesting(false);
        }
    }
}
