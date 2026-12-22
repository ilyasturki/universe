import QtQuick
import "../core"
import "../ui"
import "../../ui" as Base
import "../../kit" as Kit

Kit.ControllersPage {
    id: page

    rows: rows
    tester: tester
    rowsBefore: api.system.bluetooth ? [
        {
            key: "pair",
            label: "Pair New Controller",
            type: "action",
            display: "",
            detail: "Hold its pairing button until the lights blink",
            icon: "bluetooth"
        }
    ] : []
    // Each pad reconnected by A, then a look for pads missed: from the HOME menu while a game runs too.
    rowsAfter: controller.devices.map(function (d) {
        return {
            key: "reconnect:" + d.id,
            pad: d.id,
            label: d.name,
            type: "action",
            display: "Reconnect",
            detail: d.bus === "bluetooth" ? "Bluetooth" : "Cable: pull it out and plug it back in",
            icon: "gamepad"
        };
    }).concat([
        {
            key: "find",
            label: "Find Controllers",
            type: "action",
            display: "",
            detail: "Look again for a controller Universe does not show",
            icon: "search"
        }
    ])

    PageHeader {
        id: header
        tone: Theme.barGrey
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
        onEscapedLeft: page.shell.play("edge")
        onEscapedDown: page.shell.play("edge")

        Keys.onPressed: function (event) {
            page.rowsKey(event);
        }
    }

    FocusScope {
        id: tester

        anchors.fill: panel
        focus: page.testing || page.walking

        Keys.onPressed: function (event) {
            page.testerKey(event);
        }
        Keys.onReleased: function (event) {
            event.accepted = true;
        }
    }
}
