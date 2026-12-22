import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../kit" as Kit

Kit.ControllersPage {
    id: page

    rows: rows
    tester: tester
    advancedIcon: "gear"
    // The first pad comes by USB cable: no other pad is there to press A with.
    rowsAfter: api.system.bluetooth ? [
        {
            key: "pair",
            label: "Pair a Controller",
            type: "action",
            display: "",
            detail: "Hold its pairing button until the light blinks: PS and Create together on a DualSense.",
            icon: "bluetooth"
        }
    ] : []

    readonly property bool acts: rows.acts
    readonly property bool full: testing || walking

    function deviceLine(d) {
        var source = api.power.sources.find(function (s) {
            return s.inputs.indexOf(d.id) >= 0;
        });
        var bus = d.bus === "bluetooth" ? "Bluetooth" : d.bus === "usb" ? "USB" : d.bus || "";
        return [d.name, bus, source ? source.percent + "%" + (source.charging ? ", charging" : "") : ""].filter(t => t !== "").join(" · ");
    }

    Item {
        anchors.fill: parent
        opacity: page.full ? 0 : 1
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durFade
            }
        }

        Trail {
            icon: "pad"
            badge: "wrench"
        }

        Label {
            x: Theme.dp(96)
            y: Theme.dp(72)
            width: Theme.dp(420)
            text: "Accessory Settings"
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.sp(Theme.fontRow)
        }

        XRows {
            id: rows

            width: Math.min(Theme.dp(1240), parent.width * 0.66)
            height: parent.height
            valueRight: width - Theme.dp(20)
            shell: page.shell
            focus: !page.full
            model: page.entries

            onActivatedRow: (i, row) => page.activate(i, row)
            onEscapedLeft: {
                Sound.play("back");
                page.shell.pop();
            }

            Keys.onPressed: event => page.rowsKey(event)
        }
    }

    Frame {
        visible: page.full
        icon: "pad"
        title: page.walking ? "Button Setup" : "Controller Test"
    }

    Base.PadArt {
        id: art

        x: page.full ? Theme.dp(160) : rows.width + Theme.dp(30)
        y: page.full ? Theme.dp(230) : Theme.dp(260)
        width: page.testing ? page.width - x - Theme.dp(640) : page.walking ? page.width - 2 * x : page.width - x - Theme.dp(60)
        height: page.testing ? page.height - Theme.dp(470) : page.walking ? page.height - Theme.dp(650) : Theme.dp(440)
        opacity: page.controller.connected ? 1.0 : 0.38
        family: page.controller.family
        focusedSlot: page.focusedSlot
        learningSlot: page.controller.learning
        unbound: page.controller.connected ? page.controller.unboundSlots : []
        pressed: page.pressed
        axes: page.axes
        pulse: page.pulse
        readouts: page.testing
    }

    Column {
        x: art.x
        y: art.y + art.height + Theme.dp(30)
        width: art.width
        spacing: Theme.dp(8)
        visible: !page.full

        Label {
            objectName: "pairController"
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: !page.controller.connected
            text: api.system.bluetooth ? "Connect a controller with a USB cable, or pair one over Bluetooth" : "Connect a controller"
            wrapMode: Text.WordWrap
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Repeater {
            model: page.controller.devices

            Label {
                required property var modelData

                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: page.deviceLine(modelData)
                color: modelData.id === page.controller.current ? Theme.text : Theme.textMuted
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }
        }

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: page.controller.connected && page.learning
            text: "Press the button on the controller"
            color: Theme.accent
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            objectName: "unknownButton"
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            visible: page.controller.connected && !page.learning && page.unknownCode !== ""
            text: page.unknownCode + " is not one of the pad's buttons yet: learn it from a row"
            color: Theme.accent
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: page.controller.connected && !page.learning && page.unknownCode === "" && page.controller.unboundSlots.length > 0
            text: "Dashed buttons have no code on this connection: learn them"
            wrapMode: Text.WordWrap
            color: Theme.textMuted
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Column {
        x: page.width - width - Theme.dp(96)
        y: Theme.dp(250)
        width: Theme.dp(460)
        spacing: Theme.dp(10)
        visible: page.testing

        Label {
            text: "History"
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            width: parent.width
            visible: page.inputs.length === 0
            text: page.controller.connected ? "Press anything on the pad" : "Connect a controller"
            wrapMode: Text.WordWrap
            color: Theme.textMuted
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Repeater {
            model: page.inputs

            Item {
                id: entry

                required property var modelData
                required property int index
                readonly property color ink: index === 0 ? Theme.text : Theme.textSecondary
                readonly property bool timed: modelData.dt !== null && modelData.dt !== undefined

                width: parent.width
                height: Theme.dp(46)
                visible: y + height < page.height - Theme.dp(470)

                Base.PadGlyph {
                    id: glyph

                    anchors.verticalCenter: parent.verticalCenter
                    family: page.controller.family
                    slot: entry.modelData.slot || ""
                    unit: Theme.dp(32)
                    ink: entry.ink
                }

                Label {
                    anchors.left: glyph.right
                    anchors.leftMargin: Theme.dp(14)
                    anchors.right: gap.left
                    anchors.rightMargin: Theme.dp(8)
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.modelData.label || ""
                    color: entry.ink
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }

                Label {
                    id: gap

                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.timed ? "+" + entry.modelData.dt + " ms" : ""
                    // A gap under 30 ms is not a human's second press: the pad double-fired.
                    color: entry.timed && entry.modelData.dt < 30 ? Theme.danger : Theme.textMuted
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }
            }
        }
    }

    Column {
        anchors.horizontalCenter: parent.horizontalCenter
        y: art.y + art.height + Theme.dp(10)
        width: parent.width - Theme.dp(192)
        spacing: Theme.dp(6)
        visible: page.walking

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.walking ? page.step.prompt || "" : ""
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            font.pixelSize: Theme.sp(Theme.fontHead)
        }

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.walking && page.step.index !== undefined ? "Step " + page.step.index + " of " + page.step.count + " · skipped in " + page.step.seconds + " s" : ""
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        // The pad is muted while it walks: the keyboard, a click or a tap answer.
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.dp(60)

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
                    required property var modelData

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
    }

    FocusScope {
        id: tester

        anchors.fill: parent
        focus: page.full

        Keys.onPressed: event => page.testerKey(event)
        Keys.onReleased: event => {
            event.accepted = true;
        }
    }
}
