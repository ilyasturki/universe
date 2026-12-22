import QtQuick
import "../core"
import "../sound"
import "../../ui" as Base
import "../../kit" as Kit

// The status bar: search, the network and battery, the clock and the account, along the top right.
FocusScope {
    id: bar

    // "search", "quick" or "account"
    signal activated(string id)
    signal escapedDown
    signal pointed

    // Over an inner page: shown and clickable, never taking the focus from the page.
    property bool passive: false
    // The page under it has the search field on the left: the magnifier gives its place up, the rest holds still.
    property bool searching: false
    property int index: 0
    readonly property var stops: ["search", "quick", "account"]

    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "Select"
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
    Accessible.name: "Status bar"

    implicitHeight: Theme.dp(Theme.topBarHeight)

    function isFocused(id) {
        return activeFocus && stops[index] === id;
    }

    onActiveFocusChanged: if (!activeFocus)
        index = 0

    function pick(id) {
        Sound.play("ok");
        bar.activated(id);
    }

    Keys.onLeftPressed: index = Sound.stepped(index, -1, stops.length, "tick")
    Keys.onRightPressed: index = Sound.stepped(index, 1, stops.length, "tick")
    Keys.onUpPressed: Sound.play("edge")
    Keys.onDownPressed: {
        Sound.play("tick");
        bar.escapedDown();
    }
    Keys.onPressed: function (event) {
        if (!event.isAutoRepeat && api.keys.isAccept(event)) {
            event.accepted = true;
            pick(stops[index]);
        }
    }

    component Stop: Rectangle {
        id: stop

        property string stopId: ""
        property string name: ""
        readonly property bool focused: bar.isFocused(stopId)
        readonly property color ink: focused ? Theme.lightInk : Theme.text

        anchors.verticalCenter: parent.verticalCenter
        height: Theme.dp(48)
        radius: height / 2
        color: focused ? Theme.text : "#00000000"

        Behavior on color {
            ColorAnimation {
                duration: Theme.durQuick
            }
        }

        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.focusable: true
        Accessible.focused: focused
        Accessible.onPressAction: bar.pick(stopId)

        Kit.Touch {
            direct: true
            action: ""
            onPicked: {
                if (!bar.passive) {
                    bar.index = bar.stops.indexOf(stop.stopId);
                    bar.pointed();
                    bar.forceActiveFocus();
                }
                bar.pick(stop.stopId);
            }
        }
    }

    Row {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(18)
        height: parent.height
        spacing: Theme.dp(14)

        Base.JournalMark {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(28)
            tint: Theme.text
        }

        Stop {
            id: search
            stopId: "search"
            name: "Search"
            width: height
            opacity: bar.searching ? 0 : 1
            enabled: !bar.searching

            Icon {
                anchors.centerIn: parent
                width: Theme.dp(28)
                height: width
                kind: "search"
                tint: search.ink
            }
        }

        Stop {
            id: status
            stopId: "quick"
            name: "Quick access"
            width: indicators.width + Theme.dp(28)

            Row {
                id: indicators

                anchors.centerIn: parent
                spacing: Theme.dp(14)

                Glyph {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(28)
                    height: width
                    visible: api.network.kind !== ""
                    Accessible.role: Accessible.Indicator
                    Accessible.name: "Network"
                    kind: api.network.kind
                    level: api.network.bars
                    stroke: 2.2
                    tint: status.ink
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

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Theme.clock
                    color: status.ink
                    font.family: Theme.clockSans
                    font.pixelSize: Theme.dp(Theme.fontClock)
                    font.weight: Font.DemiBold
                }
            }
        }

        Stop {
            id: account
            stopId: "account"
            name: "Stats"
            width: height

            Rectangle {
                anchors.centerIn: parent
                width: Theme.dp(45)
                height: width
                radius: Theme.dp(Theme.radiusTile)
                color: Theme.card

                Image {
                    anchors.fill: parent
                    anchors.margins: Theme.dp(6)
                    source: Qt.resolvedUrl("../../../../icons/hicolor/scalable/apps/universe-ui.svg")
                    fillMode: Image.PreserveAspectFit
                    sourceSize.width: 64
                    sourceSize.height: 64
                    mipmap: true
                }
            }
        }
    }
}
