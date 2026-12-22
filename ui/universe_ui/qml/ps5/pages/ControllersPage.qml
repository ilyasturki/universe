import QtQuick
import "../core"
import "../ui"
import "../../ui" as Base
import "../../kit" as Kit

// The pad's rows at the left, its art at the right; the live test takes the whole screen.
Kit.ControllersPage {
    id: page

    rows: rows
    tester: tester
    advancedIcon: "settings"
    // The first pad comes by USB cable, as on the console: no other pad is there to press A with.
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
    readonly property bool strip: true

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        title: "Controllers"
    }

    readonly property real columnTop: header.height + Theme.dp(24)
    readonly property real room: width - Theme.dp(172) - Theme.dp(Theme.columnRight)
    readonly property real gutter: Theme.dp(64)
    readonly property real listWidth: Math.min(Theme.dp(760), (room - gutter) / 2)

    SettingsRows {
        id: rows

        shell: page.shell
        x: Theme.dp(172)
        y: page.columnTop
        width: page.listWidth
        height: parent.height - y - Theme.dp(96)
        focus: !page.testing && !page.walking
        model: page.entries
        opacity: page.testing ? 0.0 : 1.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durPage
                easing.type: Easing.OutCubic
            }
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

    Rectangle {
        id: panel

        readonly property real restX: rows.x + page.listWidth + page.gutter

        x: page.testing ? Theme.dp(172) : restX
        y: page.columnTop
        width: page.testing ? page.room : page.width - restX - Theme.dp(Theme.columnRight)
        height: page.testing ? page.height - y - Theme.dp(110) : Theme.dp(520)
        radius: Theme.dp(Theme.radiusCard + 2)
        color: Qt.rgba(0.07, 0.08, 0.1, 0.9)
        border.width: 1
        border.color: Theme.glassEdge

        Behavior on x {
            NumberAnimation {
                duration: Theme.durPage
                easing.type: Easing.OutCubic
            }
        }
        Behavior on width {
            NumberAnimation {
                duration: Theme.durPage
                easing.type: Easing.OutCubic
            }
        }
        Behavior on height {
            NumberAnimation {
                duration: Theme.durPage
                easing.type: Easing.OutCubic
            }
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
                NumberAnimation {
                    duration: Theme.durBackdrop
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
            radius: Theme.dp(Theme.radiusCard)
            color: Qt.rgba(1, 1, 1, 0.05)
            visible: page.testing

            Label {
                id: historyTitle
                x: Theme.dp(24)
                y: Theme.dp(20)
                text: "History"
                color: Theme.textMuted
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            Label {
                anchors.centerIn: parent
                visible: page.inputs.length === 0
                text: page.controller.connected ? "Press anything on the pad" : "Connect a controller"
                color: Theme.textMuted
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
                        readonly property color ink: newest ? Theme.text : Theme.textSecondary
                        // A gap under 30 ms is not a human's second press: the pad double-fired.
                        readonly property bool doubled: entry.dt !== null && entry.dt !== undefined && entry.dt < 30

                        width: parent.width
                        height: Theme.dp(50)
                        radius: Theme.dp(Theme.radiusRow)
                        color: newest ? Qt.rgba(1, 1, 1, 0.08) : "transparent"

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
                            color: parent.doubled ? Theme.plus : Theme.textMuted
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }
                    }
                }
            }
        }
    }

    Column {
        anchors.top: panel.bottom
        anchors.topMargin: Theme.dp(28)
        anchors.horizontalCenter: panel.horizontalCenter
        width: panel.width
        spacing: Theme.dp(10)
        visible: !page.testing

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: !page.walking
            text: page.controller.connected ? "Connected" : "Connect a controller"
            color: Theme.textMuted
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            objectName: "pairController"
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            visible: !page.walking && api.system.bluetooth
            text: page.controller.connected ? "Pair a Controller over Bluetooth" : "With a USB cable, or pair one over Bluetooth"
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)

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
                    radius: width / 2
                    color: modelData.id === page.controller.current ? Theme.okGreen : Theme.textDisabled
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.name + (modelData.bus ? " · " + (modelData.bus === "bluetooth" ? "Bluetooth" : modelData.bus === "usb" ? "USB" : modelData.bus) : "") + (parent.battery ? " · " + parent.battery.percent + "%" + (parent.battery.charging ? ", charging" : "") : "")
                    font.pixelSize: Theme.sp(Theme.fontSmall)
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
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: page.walking
            text: page.walking ? page.step.prompt || "" : ""
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.sp(44)
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: page.walking
            text: page.walking && page.step.index !== undefined ? "Step " + page.step.index + " of " + page.step.count + " · skipped in " + page.step.seconds + " s" : ""
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        // The pad is muted while it walks: the keyboard, a click or a tap answer.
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
            objectName: "unknownButton"
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            visible: page.controller.connected && !page.learning && page.unknownCode !== ""
            text: page.unknownCode + " is not one of the pad's buttons yet: learn it from a row"
            color: Theme.accent
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: page.controller.connected && !page.learning && page.unknownCode === "" && page.controller.unboundSlots.length > 0
            text: "Dashed buttons have no code on this connection: learn them"
            color: Theme.textMuted
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.sp(Theme.fontSmall)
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
