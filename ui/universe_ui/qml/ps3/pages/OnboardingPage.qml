import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../ui/Hints.js" as Hints
import "../../kit/Forms.js" as Forms
import "../../kit/Radio.js" as Radio

// First-run setup over the wave, as the console's initial settings: a title, the step's rows, Back and Next below.
FocusScope {
    id: page

    objectName: "onboardingPage"

    Accessible.role: Accessible.Pane
    Accessible.name: "First-run setup"
    Accessible.description: page.form.loading ? "Looking at this machine" : page.form.title + ", step " + (page.form.step + 1) + " of " + page.form.steps.length
    property var shell: null
    property var args: ({})
    focus: true

    readonly property var form: api.screens.onboarding
    readonly property var login: api.screens.login
    property string source: ""
    // A store's sign-in card is up: the list keeps that store's rows alone.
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
    // The old screen lifts once the page holds the focus, so the keys held meanwhile reach it.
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
            icon: "wifi",
            dim: !src.joinable
        } : {});
    })

    function activate(index, row) {
        if (row.key === "link") {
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
            message: "Do you want to skip setup?",
            detail: "You can run it again later from Settings, under About.",
            buttons: ["Keep Going", "Skip Setup"],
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
        // Nothing left to do on the step: Next takes the focus.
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

    Label {
        id: title

        objectName: "setupTitle"
        x: Theme.dp(200)
        y: Theme.dp(110)
        width: page.width - x * 2
        horizontalAlignment: Text.AlignHCenter
        text: page.form.title
        Accessible.role: Accessible.Heading
        Accessible.name: text
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
        font.pixelSize: Theme.sp(Theme.fontHead)
    }

    Label {
        id: subtitle

        x: title.x
        y: title.y + title.height + Theme.dp(14)
        width: title.width
        horizontalAlignment: Text.AlignHCenter
        visible: text !== ""
        text: page.form.loading ? "Looking at this machine…" : page.form.subtitle
        color: Theme.textSecondary
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    Item {
        id: body

        y: subtitle.y + subtitle.height + Theme.dp(30)
        width: page.width
        height: nav.y - y - Theme.dp(30)
        clip: true

        XRows {
            id: rows

            readonly property real lead: Theme.dp(Theme.itemBelow - Theme.itemY)

            objectName: "setupRows"
            shell: page.shell
            width: parent.width
            height: parent.height
            anchorX: Theme.dp(page.signing ? 400 : 565)
            selectedY: Theme.dp(90)
            belowY: selectedY + lead
            aboveY: selectedY - lead
            valueRight: width - Theme.dp(page.signing ? 640 : 500)
            titleRight: width - Theme.dp(page.signing ? 640 : 300)
            downLeaves: true
            visible: !page.form.loading && !page.picking
            model: page.content
            focus: true
            empty: ""

            onActivatedRow: function (index, row) {
                page.activate(index, row);
            }
            onEscapedLeft: Sound.play("edge")
            onEscapedDown: {
                Sound.play("tick");
                nav.forceActiveFocus();
            }
        }
    }

    Base.LookPicker {
        id: looks

        objectName: "setupLooks"
        visible: page.picking && !page.form.loading
        x: title.x
        y: body.y
        width: title.width
        looks: page.form.looks
        current: api.theme.current
        unit: Theme.dp(100) / 100
        room: body.height
        ink: Theme.text
        muted: Theme.textSecondary
        accent: Theme.accent
        fontFamily: Theme.family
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

        x: page.width - Theme.dp(560)
        y: body.y
        width: Theme.dp(440)
        source: page.form.stepId === "stores" ? page.source : ""
    }

    FocusScope {
        id: nav

        property int index: 1

        objectName: "setupNav"
        anchors.horizontalCenter: parent.horizontalCenter
        y: page.height - Theme.dp(200)
        width: buttons.width
        height: buttons.height

        Choices {
            id: buttons

            buttons: [page.backLabel, page.nextLabel]
            index: nav.index
            shown: nav.activeFocus
            onPointed: index => {
                nav.index = index;
                nav.forceActiveFocus();
                index === 1 ? page.advance() : page.retreat();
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
