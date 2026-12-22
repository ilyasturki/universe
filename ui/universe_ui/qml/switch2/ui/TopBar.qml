import QtQuick
import "../core"
import "../sound"
import "../../ui" as Base
import "../../kit" as Kit

FocusScope {
    id: bar

    signal activated
    signal escapedDown
    signal pointed

    readonly property var hints: [
        {
            glyph: "A",
            label: "OK"
        }
    ]

    readonly property var battery: {
        var sources = api.power.sources;
        for (var i = 0; i < sources.length; i++)
            if (sources[i].kind === "system")
                return sources[i];
        return null;
    }

    Accessible.role: Accessible.ToolBar
    Accessible.name: "Top bar"

    implicitHeight: Theme.dp(170)

    Rectangle {
        id: avatar

        x: Theme.dp(75)
        y: Theme.dp(69)
        width: Theme.dp(90)
        height: width
        radius: width / 2
        color: Theme.disc
        border.width: Theme.dp(3)
        border.color: Theme.discEdge

        Accessible.role: Accessible.Button
        Accessible.name: "Play Activity"
        Accessible.focusable: true
        Accessible.focused: bar.activeFocus
        Accessible.onPressAction: bar.activated()

        FocusOutline {
            target: avatar
            cornerRadius: avatar.radius
            shown: bar.activeFocus
        }

        Kit.Touch {
            direct: true
            onPicked: {
                bar.pointed();
                bar.forceActiveFocus();
            }
        }

        Image {
            anchors.fill: parent
            anchors.margins: Theme.dp(14)
            source: Qt.resolvedUrl("../../../../icons/hicolor/scalable/apps/universe-ui.svg")
            fillMode: Image.PreserveAspectFit
            sourceSize.width: 128
            sourceSize.height: 128
            smooth: true
            mipmap: true
        }
    }

    Label {
        anchors.top: avatar.bottom
        anchors.topMargin: Theme.dp(18)
        x: Math.max(Theme.dp(24), avatar.x + (avatar.width - width) / 2)
        visible: bar.activeFocus
        text: "Play Activity"
        color: Theme.accent
    }

    Keys.onLeftPressed: Sound.play("edge")
    Keys.onRightPressed: Sound.play("edge")
    Keys.onUpPressed: Sound.play("edge")
    Keys.onDownPressed: {
        Sound.play("tick");
        bar.escapedDown();
    }
    Keys.onPressed: function (event) {
        if (!event.isAutoRepeat && api.keys.isAccept(event)) {
            event.accepted = true;
            Sound.play("ok");
            bar.activated();
        }
    }

    Row {
        id: status

        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(72)
        y: Theme.dp(83)
        height: clockLabel.height
        spacing: Theme.dp(28)

        Base.JournalMark {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(34)
            tint: Theme.text
        }

        Label {
            id: clockLabel
            text: Theme.clock
            font.family: Theme.clockSans
            font.pixelSize: Theme.dp(Theme.fontClock)
            font.letterSpacing: Theme.dp(2)
        }

        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(36)
            height: width
            visible: api.network.kind !== ""
            Accessible.role: Accessible.Indicator
            Accessible.name: "Network"
            kind: api.network.kind
            level: api.network.bars
            stroke: 2.2
            tint: Theme.text
        }

        Battery {
            anchors.verticalCenter: parent.verticalCenter
            visible: bar.battery !== null
            Accessible.role: Accessible.Indicator
            Accessible.name: "Battery"
            Accessible.description: percent + " percent" + (charging ? ", charging" : "")
            percent: bar.battery ? bar.battery.percent : 0
            charging: bar.battery ? bar.battery.charging : false
        }
    }
}
