import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../kit" as Kit
import "../../kit/Forms.js" as Forms

// First-run setup as a dialog over the shell: one row list per step (network, found, stores, preferences, done) over a Back / Continue button pair.
FocusScope {
    id: page

    objectName: "onboardingPage"

    Accessible.role: Accessible.Pane
    Accessible.name: "First-run setup"
    Accessible.description: page.form.loading ? "Looking at this machine" : page.form.title + ", step " + (page.form.step + 1) + " of " + page.form.steps.length
    property var shell: null
    property var args: ({})
    readonly property bool overlay: true
    focus: true

    readonly property var form: api.screens.onboarding
    readonly property var login: api.screens.login
    readonly property bool last: !form.loading && form.step >= form.steps.length - 1
    property string source: ""
    // A store's sign-in card is up: the list keeps that store's rows alone, so they fit beside it.
    readonly property bool signing: qrCard.visible

    readonly property string backLabel: form.step > 0 ? "Back" : form.added || form.again ? "Close" : "Skip setup"
    readonly property string nextLabel: form.nextLabel
    readonly property bool picking: form.stepId === "look"
    readonly property var hints: {
        var row = rows.currentRow;
        var label = nav.activeFocus ? (nav.index === 1 ? nextLabel : backLabel) : picking ? "Use this look" : form.loading ? "" : !row || row.heading || row.type === "info" || row.type === "static" ? "OK" : row.type === "bool" ? "Toggle" : row.type === "action" ? row.action || "Select" : "Change";
        return label ? [
            {
                glyph: "A",
                label: label
            }
        ] : [];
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
        }, src.detail && src.type !== "info" ? {
            secondary: src.detail,
            detail: ""
        } : {}, src.key === "network" ? {
            icon: "wifi"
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
            shell.joinNetwork(row);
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

    Rectangle {
        anchors.fill: parent
        color: Theme.ground

        // HOME stays drawn under the overlay, and live to a finger but for this.
        Kit.Block {}
    }

    Rectangle {
        id: card

        readonly property real pad: Theme.dp(56)
        readonly property real padTop: Theme.dp(8)
        readonly property real gap: Theme.dp(8)
        readonly property real room: parent.height - Theme.dp(Theme.hintBarHeight) - Theme.dp(Theme.barHeight) - Theme.dp(16)
        readonly property real navRoom: nav.height + gap
        readonly property real inner: width - pad * 2
        readonly property real rowsRoom: room - padTop - head.height - gap - rows.room - navRoom

        anchors.horizontalCenter: parent.horizontalCenter
        y: Theme.dp(Theme.barHeight) + (parent.height - Theme.dp(Theme.hintBarHeight) - Theme.dp(Theme.barHeight) - height) / 2
        width: Math.min(parent.width - Theme.dp(240), Theme.dp(1200 * Math.max(1, Theme.textScale * 0.85)))
        height: room
        radius: Theme.dp(6)
        color: Theme.card

        Column {
            id: head

            x: card.pad
            y: card.padTop
            width: parent.width - card.pad * 2
            spacing: Theme.dp(4)

            Label {
                visible: page.form.loading ? !page.form.again : page.form.steps.length > 1
                opacity: page.form.loading ? 0 : 1
                text: (page.form.step + 1) + " / " + page.form.steps.length
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontTiny)
            }

            Label {
                width: parent.width
                objectName: "setupTitle"
                text: page.form.title
                Accessible.role: Accessible.Heading
                Accessible.name: text
                font.pixelSize: Theme.sp(Theme.fontTitle)
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
            }

            Label {
                width: parent.width
                visible: text !== ""
                text: page.form.loading ? "Looking at this machine…" : page.form.subtitle
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontSmall)
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
            }
        }

        SettingsRows {
            id: rows

            objectName: "setupRows"
            visible: !page.form.loading && !page.picking
            wholeRows: true
            rowHeight: Theme.dp(page.content.length > 4 ? 104 : 113) * Math.max(1, Theme.textScale)
            shell: page.shell
            x: card.pad
            y: head.y + head.height + card.gap + rows.room
            width: page.signing ? card.inner * 0.42 : card.inner
            // Whole rows only: a row cut in half reads as a layout fault, the scrollbar says there is more.
            height: Math.min(rows.contentHeight + rows.room * 2, Math.floor((card.rowsRoom - rows.room * 2) / rows.rowHeight) * rows.rowHeight + rows.room * 2)
            // The settings page's bar hugs the screen's edge; the card's keeps to its margin.
            scrollbarRoom: card.pad / 2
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
            x: card.pad
            y: head.y + head.height + (nav.y - head.y - head.height - height) / 2
            width: parent.width - card.pad * 2
            looks: page.form.looks
            current: api.theme.current
            unit: Theme.dp(100) / 100
            room: nav.y - head.y - head.height - card.gap * 2
            ink: Theme.text
            muted: Theme.textSecondary
            accent: Theme.accent
            fontFamily: Theme.sans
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

        LoginCard {
            id: qrCard

            x: rows.x + rows.width + card.gap
            y: rows.y - rows.room
            width: card.inner - rows.width - card.gap
            source: page.form.stepId === "stores" ? page.source : ""
            qrSize: Theme.dp(140)
        }

        FocusScope {
            id: nav

            property int index: 1

            objectName: "setupNav"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Theme.dp(96)

            Hairline {
                anchors.bottom: parent.top
            }

            Repeater {
                model: 2

                Item {
                    id: button

                    readonly property bool focused: nav.activeFocus && index === nav.index
                    readonly property var modelData: index === 0 ? {
                        glyph: "B",
                        label: page.backLabel
                    } : {
                        glyph: api.keys.mode === "pad" ? "X" : nav.activeFocus && nav.index === 1 ? "A" : "",
                        label: page.nextLabel
                    }

                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.label
                    Accessible.focusable: true
                    Accessible.focused: focused
                    Accessible.onPressAction: index === 1 ? page.advance() : page.retreat()

                    x: index * width
                    width: nav.width / 2
                    height: nav.height
                    visible: modelData.label !== ""

                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        width: 1
                        visible: index > 0
                        color: Theme.hairlineSoft
                    }

                    Rectangle {
                        objectName: "setupNavHover"
                        anchors.fill: parent
                        anchors.margins: Theme.dp(Theme.ringRoomTight)
                        radius: height / 2
                        color: Theme.washStrong
                        opacity: hover.hovered && api.keys.mode === "mouse" && !button.focused ? 1 : 0
                    }

                    HoverHandler {
                        id: hover
                    }

                    FocusPill {
                        anchors.fill: parent
                        anchors.margins: Theme.dp(Theme.ringRoomTight)
                        focused: button.focused
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: Theme.dp(16)

                        HintGlyph {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: modelData.glyph !== ""
                            glyph: modelData.glyph
                            unit: Theme.dp(36)
                        }

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label
                            color: Theme.accent
                        }
                    }

                    Kit.Touch {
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
                if (event.isAutoRepeat || shell.modal)
                    return;
                if (api.keys.isAccept(event)) {
                    event.accepted = true;
                    nav.index === 1 ? page.advance() : page.retreat();
                }
            }
        }
    }
}
