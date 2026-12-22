import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../ui/Hints.js" as Hints
import "../../kit/Forms.js" as Forms
import "../../kit/Radio.js" as Radio

// First-run setup, as the console's setup screens: a centred column over the system background, the step's rows,
// Back and Continue under them.
FocusScope {
    id: page

    objectName: "onboardingPage"

    Accessible.role: Accessible.Pane
    Accessible.name: "First-run setup"
    Accessible.description: page.form.loading ? "Looking at this machine" : page.form.title + ", step " + (page.form.step + 1) + " of " + page.form.steps.length
    property var shell: null
    property var args: ({})
    focus: true

    readonly property bool strip: true
    readonly property var form: api.screens.onboarding
    readonly property var login: api.screens.login
    readonly property bool last: !form.loading && form.step >= form.steps.length - 1
    property string source: ""
    // A store's sign-in card is up: the list keeps that store's rows alone, so they fit beside it.
    readonly property bool signing: qrCard.visible

    readonly property string backLabel: form.step > 0 ? "Back" : form.added || form.again ? "Close" : "Skip Setup"
    readonly property string nextLabel: form.nextLabel
    readonly property bool picking: form.stepId === "look"
    readonly property var hints: {
        var row = rows.currentRow;
        var label = nav.activeFocus ? (nav.index === 1 ? nextLabel : backLabel) : picking ? "Use this look" : form.loading ? "" : !row || row.heading || row.type === "info" || row.type === "static" ? "OK" : row.type === "bool" ? "Toggle" : row.type === "action" ? row.action || "Select" : "Change";
        return Hints.setup(api.keys.mode === "pad", nav.activeFocus, nav.index === 1, label, backLabel, nextLabel, "BXA");
    }

    property bool built: false
    // The old screen lifts once the card holds the focus, so the keys held meanwhile reach it.
    readonly property bool landable: built && form.ready && (activeFocus || !Window.active)
    onLandableChanged: if (landable)
        form.landed()

    Component.onCompleted: {
        form.load();
        Qt.callLater(function () {
            page.built = true;
        });
    }

    readonly property var content: Forms.grouped(signing ? form.groups.filter(function (g) {
        return g.rows.some(function (i) {
            return form.rows[i].module === page.source;
        });
    }) : form.groups, form.rows, function (src, i) {
        return Object.assign({}, src, {
            form: i
        }, src.key === "network" ? {
            icon: "wifi" + Math.max(1, src.bars),
            dim: !src.joinable
        } : {});
    })

    function activate(index, row) {
        if (row.type === "info" || row.type === "static") {
            Sound.play("edge");
        } else if (row.key === "link") {
            Sound.play("ok");
            page.source = row.module;
            form.signIn(row.module);
        } else if (row.key === "code") {
            page.source = row.module;
            shell.prompt({
                title: row.prompt,
                value: ""
            }, function (value) {
                if (value !== null && value !== "")
                    login.submit(value);
            });
        } else if (row.choice === "file" || row.choice === "store") {
            Sound.play("ok");
            var start = row.choice;
            form.finish();
            page.shell.push("pages/AddGamePage.qml", {
                start: start
            });
        } else if (row.key === "network") {
            Radio.joinNetwork(shell, api.screens.network, row, function (name) {
                Sound.play(name);
            });
        } else if (row.via !== undefined) {
            Sound.play(form.runImport(row.form) ? "ok" : "edge");
        } else if (row.type === "bool") {
            form.toggle(row.form);
            Sound.play("select");
        } else {
            rows.edit(row, function (value) {
                form.setValue(row.form, value);
            });
        }
    }

    function advance() {
        if (form.loading || form.finishing) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        form.next();
    }

    // B on the first step asks before the setup is skipped, unless games came in or it runs again: then it only closes.
    function retreat() {
        if (form.step > 0 || form.added || form.again) {
            Sound.play("back");
            form.step > 0 ? form.back() : form.finish();
            return;
        }
        shell.dialogAsk({
            message: "Skip setup?",
            detail: "You can run it again later from Settings, under About.",
            buttons: ["Keep going", "Skip setup"],
            index: 0
        }, function (i) {
            if (i === 1)
                form.finish();
        });
    }

    function settle() {
        rows.reset();
        nav.index = 1;
        var target = picking ? looks : form.idle || form.defaultsFit ? nav : rows;
        // The shell gives the page its focus back once the question over it closes.
        shell.modal ? target.focus = true : target.forceActiveFocus();
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat || shell.modal)
            return;
        if (api.keys.isCancel(event)) {
            event.accepted = true;
            retreat();
        } else if (api.keys.isDetails(event)) {
            event.accepted = true;
            advance();
        }
    }

    // A timer, not Qt.callLater: a call queued for a page that closes meanwhile would run on its torn-down rows.
    Timer {
        id: settling

        interval: 0
        onTriggered: page.settle()
    }

    Connections {
        target: page.form
        function onMessage(text) {
            page.shell.showToast(text);
        }
        function onFinished() {
            page.shell.pop();
        }
        function onStepChanged() {
            settling.restart();
        }
        // Nothing left to do on the step, the last row taken by an import: Continue takes the focus.
        function onIdleChanged() {
            if (page.form.idle && rows.activeFocus) {
                nav.index = 1;
                nav.forceActiveFocus();
            }
        }
    }

    Connections {
        target: page.login
        function onFinished(ok, text) {
            page.shell.showToast(text);
        }
    }

    Backdrop {
        anchors.fill: parent
    }

    Item {
        id: column

        readonly property real gap: Theme.dp(28)
        readonly property real floor: page.height - Theme.dp(96)
        readonly property real loginRoom: qrCard.visible ? qrCard.height + gap : 0
        // A store's heading and two rows, the one in focus and the next: what the list keeps while the card is up.
        readonly property real signRows: rows.headingHeight + rows.rowHeight * 2

        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(Theme.dp(1100), page.width - Theme.dp(Theme.edge * 2))
        height: page.height

        Row {
            id: steps
            anchors.horizontalCenter: parent.horizontalCenter
            y: Theme.dp(92)
            spacing: Theme.dp(12)
            visible: !page.form.loading && page.form.steps.length > 1

            Repeater {
                model: page.form.steps.length

                Rectangle {
                    width: index === page.form.step ? Theme.dp(34) : Theme.dp(10)
                    height: Theme.dp(10)
                    radius: height / 2
                    color: index <= page.form.step ? Theme.text : Qt.rgba(1, 1, 1, 0.25)

                    Behavior on width {
                        NumberAnimation {
                            duration: Theme.durPage
                            easing.type: Easing.OutCubic
                        }
                    }
                }
            }
        }

        Label {
            id: title
            anchors.horizontalCenter: parent.horizontalCenter
            y: steps.y + Theme.dp(46)
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            objectName: "setupTitle"
            text: page.form.title
            Accessible.role: Accessible.Heading
            Accessible.name: text
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            font.pixelSize: Theme.sp(52)
        }

        Label {
            id: subtitle
            anchors.horizontalCenter: parent.horizontalCenter
            y: title.y + title.height + Theme.dp(14)
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: text !== ""
            text: page.form.loading ? "Looking at this machine…" : page.form.subtitle
            color: Theme.textSecondary
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        readonly property real rowsTop: subtitle.y + subtitle.height + Theme.dp(44)

        SettingsRows {
            id: rows

            shell: page.shell
            x: Theme.dp(16)
            y: column.rowsTop
            width: parent.width - Theme.dp(32)
            objectName: "setupRows"
            visible: !page.form.loading && !page.picking
            height: Math.max(page.signing ? column.signRows : rows.rowHeight, Math.min(rows.contentHeight + Theme.dp(8), nav.y - column.gap - column.loginRoom - y))
            model: page.content
            focus: true

            onActivated: function (index, row) {
                page.activate(index, row);
            }
            onEscapedLeft: Sound.play("edge")
            onEscapedDown: {
                Sound.play("tick");
                nav.forceActiveFocus();
            }
        }

        Base.LookPicker {
            id: looks

            objectName: "setupLooks"
            visible: page.picking && !page.form.loading
            x: rows.x
            y: column.rowsTop
            width: rows.width
            looks: page.form.looks
            current: api.theme.current
            unit: Theme.dp(100) / 100
            room: nav.y - column.gap - y
            ink: Theme.text
            muted: Theme.textSecondary
            accent: Theme.accent
            fontFamily: Theme.lightFamily
            onPicked: function (look) {
                if (look === api.theme.current) {
                    page.advance();
                    return;
                }
                Sound.play("ok");
                page.form.pickLook(look);
            }
            onEdge: Sound.play("edge")
            onBelow: {
                Sound.play("tick");
                nav.forceActiveFocus();
            }
        }

        SettingsLoginCard {
            id: qrCard

            x: rows.x
            y: rows.y + rows.height + column.gap
            width: rows.width
            source: page.form.stepId === "stores" ? page.source : ""
            // The code shrinks before the rows of the store it signs in to are cut.
            qrSize: Math.max(Theme.dp(150), Math.min(Theme.dp(256), nav.y - column.gap - column.rowsTop - column.signRows - column.gap - Theme.dp(44)))
        }

        FocusScope {
            id: nav

            property int index: 1

            objectName: "setupNav"
            anchors.horizontalCenter: parent.horizontalCenter
            y: column.floor - height - Theme.dp(24)
            width: buttons.width
            height: buttons.height

            Row {
                id: buttons
                spacing: Theme.dp(28)

                Repeater {
                    model: [page.backLabel, page.nextLabel]

                    PillButton {
                        text: modelData
                        visible: modelData !== ""
                        width: Theme.dp(320)
                        focused: nav.activeFocus && index === nav.index
                        enabled: index === 0 || !page.form.loading
                        opacity: enabled ? 1 : 0.5
                        direct: true
                        onPicked: {
                            nav.index = index;
                            nav.forceActiveFocus();
                        }
                    }
                }
            }

            Keys.onLeftPressed: index = Sound.stepped(index, -1, 2)
            Keys.onRightPressed: index = Sound.stepped(index, 1, 2)
            Keys.onUpPressed: {
                if (page.form.loading) {
                    Sound.play("edge");
                    return;
                }
                Sound.play("tick");
                (page.picking ? looks : rows).forceActiveFocus();
            }
            Keys.onDownPressed: Sound.play("edge")
            Keys.onPressed: function (event) {
                if (event.isAutoRepeat || page.shell.modal)
                    return;
                if (api.keys.isAccept(event)) {
                    event.accepted = true;
                    nav.index === 1 ? page.advance() : page.retreat();
                }
            }
        }
    }
}
