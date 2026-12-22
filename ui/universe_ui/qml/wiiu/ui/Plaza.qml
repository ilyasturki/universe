import QtQuick
import "../core"
import "../sound"
import "../../ui" as Base
import "../../kit" as Kit
import "Crowd.js" as Crowd

// Icons floating in a ring over a pale floor, each with its crowd; the ring turns the focused one forward.
Item {
    id: plaza

    property var games: []
    property int index: 0
    property bool active: true
    // False stops every motion: covered by a page, or a game running.
    property bool running: true
    // The crowd goes before the floor does.
    property real people: 1

    signal launched(var game, var from)
    signal pointed(int index)

    readonly property int count: games.length
    readonly property var current: games[index] || null
    readonly property real ux: width / 1920
    readonly property real uy: height / 1080

    property real clock: 0
    // The ring's turn in icons; runs on past the ends so it always takes the short way.
    property real turn: 0
    property real spin: 0
    property var crowds: []
    property var strollers: []
    property int talker: -1

    Behavior on spin {
        NumberAnimation {
            duration: 450
            easing.type: Easing.OutCubic
        }
    }

    onIndexChanged: face()
    onCountChanged: face()

    function face() {
        if (count === 0)
            return;
        var d = index - turn;
        d -= Math.round(d / count) * count;
        turn += d;
        spin = turn;
    }

    onGamesChanged: gather()
    Component.onCompleted: {
        gather();
        face();
    }

    function gather() {
        crowds = games.map(function (g) {
            return Crowd.crowd(g.id, Crowd.headcount(g.playTime));
        });
        strollers = count < 2 ? [] : Crowd.strollers(games.reduce(function (sum, g) {
            return sum + g.playTime;
        }, 0), count);
    }

    function step(d) {
        if (count < 2) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick-tile");
        index = (index + d + count) % count;
    }

    // Where the icon `i` stands: the front one low, large and clear of the others.
    function place(i) {
        var a = (i - spin) / Math.max(1, count) * 2 * Math.PI;
        var z = Math.cos(a), front = Math.pow(Math.max(0, z), 14);
        return {
            x: 960 + Math.sin(a) * 770,
            y: 480 + z * 262,
            s: 0.74 + 0.24 * z + 0.2 * front,
            z: z
        };
    }

    function walk(dt) {
        clock += dt;
        for (var s = 0; s < strollers.length; s++)
            Crowd.stroll(strollers[s], dt, count);
        for (var g = 0; g < crowds.length; g++) {
            var people = crowds[g];
            for (var i = 0; i < people.length; i++) {
                var p = people[i];
                p.wait -= dt;
                if (p.wait < 0) {
                    var a = Math.random() * 2 * Math.PI, r = Math.random() * 0.28;
                    p.toX = p.homeX + Math.cos(a) * r;
                    p.toY = p.homeY + Math.sin(a) * r * 0.5;
                    p.wait = 2 + Math.random() * 6;
                }
                var dx = p.toX - p.x, dy = p.toY - p.y, m = Math.sqrt(dx * dx + dy * dy), v = Math.min(m, 0.2 * dt);
                p.walking = m > 0.02;
                if (p.walking) {
                    p.x += dx / m * v;
                    p.y += dy / m * v;
                    p.facing = dx < 0 ? -1 : 1;
                }
            }
        }
    }

    FrameAnimation {
        running: plaza.running && plaza.visible && !Theme.software
        onTriggered: plaza.walk(Math.min(frameTime, 0.1))
    }

    // The software renderer repaints what moves on the CPU: it steps far less often.
    Timer {
        interval: 66
        repeat: true
        running: plaza.running && plaza.visible && Theme.software
        onTriggered: plaza.walk(interval / 1000)
    }

    Timer {
        interval: 6000
        repeat: true
        triggeredOnStart: true
        running: plaza.running && plaza.visible && plaza.count > 1
        onTriggered: {
            // The first one, three further round, whose bubble would hide no other game.
            var from = plaza.talker + 3;
            for (var n = 0; n < plaza.count; n++) {
                plaza.talker = (from + n) % plaza.count;
                if (other.clear)
                    break;
            }
        }
    }

    // Whether a bubble would hide a game other than its own.
    function covers(bubble, own) {
        var top = bubble.y - bubble.rise - Theme.dp(2);
        // The clock and battery stand in the top right corner.
        if (bubble.x + bubble.width > width - Theme.dp(340) && top < Theme.dp(100))
            return true;
        for (var i = 0; i < count; i++) {
            var a = place(i), side = 232 * a.s * ux;
            var x = a.x * ux - side / 2, y = a.y * uy - side * 0.78;
            if (i !== own && bubble.x < x + side && x < bubble.x + bubble.width && top < y + side && y < bubble.y + bubble.height)
                return true;
        }
        return false;
    }

    Canvas {
        anchors.fill: parent
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            var c = getContext("2d");
            c.reset();
            var bg = c.createLinearGradient(0, 0, 0, height);
            bg.addColorStop(0, "#fdffff");
            bg.addColorStop(0.25, "#eef8f7");
            bg.addColorStop(1, "#e3ecea");
            c.fillStyle = bg;
            c.fillRect(0, 0, width, height);
            c.scale(plaza.ux, plaza.uy);
            var y = 120, row = 0;
            while (y < 1110) {
                var s = 0.25 + (y - 120) / 800, step = 46 * s;
                c.fillStyle = "rgba(150, 176, 172, " + Math.min(0.34, (y - 100) / 1400) + ")";
                for (var px = 960 % step - step * 2 + (row % 2) * step / 2; px < 1920 + step; px += step) {
                    c.beginPath();
                    c.ellipse(px - step * 0.38, y - step * 0.17, step * 0.76, step * 0.34);
                    c.fill();
                }
                y += step * 0.42;
                row++;
            }
        }
    }

    Repeater {
        id: icons
        model: plaza.games

        Item {
            id: spot

            required property var modelData
            required property int index
            readonly property var at: plaza.place(index)
            readonly property real side: 232 * at.s * plaza.ux
            readonly property real bob: Math.sin(plaza.clock * 1.3 + index * 2) * 6 * plaza.uy
            readonly property bool focused: plaza.active && index === plaza.index
            readonly property Item art: body

            x: at.x * plaza.ux
            y: at.y * plaza.uy
            z: y + 16 * at.s

            // Its ring on the floor.
            Rectangle {
                x: -width / 2
                y: 150 * spot.at.s * 0.76 * plaza.uy - height / 2
                width: 300 * spot.at.s * plaza.ux
                height: width
                radius: width / 2
                color: "transparent"
                border.width: Math.max(2, 3 * plaza.ux)
                border.color: Qt.rgba(0.47, 0.59, 0.57, 0.28)
                transform: Scale {
                    origin.y: width / 2
                    yScale: 0.34
                }
                antialiasing: true
            }

            // The shadow of the floating cube.
            Repeater {
                model: 2

                Rectangle {
                    required property int index

                    x: -width / 2
                    y: 150 * spot.at.s * 0.76 * plaza.uy - height / 2
                    width: (200 - 60 * index) * spot.at.s * plaza.ux
                    height: width * 0.3
                    radius: height / 2
                    color: Qt.rgba(0.3, 0.42, 0.4, 0.13)
                    antialiasing: true
                }
            }

            Item {
                id: body
                objectName: "plazaTile"
                x: -width / 2
                y: -spot.side * 0.78 + spot.bob
                width: spot.side
                height: width

                Accessible.role: Accessible.Button
                Accessible.name: spot.modelData.title
                Accessible.focusable: true
                Accessible.focused: spot.focused

                // The cube's thickness, seen from above.
                Rectangle {
                    y: parent.height * 0.1
                    width: parent.width
                    height: parent.height
                    radius: width * 0.19
                    color: "#b9ccc9"
                }
                Rectangle {
                    y: parent.height * 0.05
                    width: parent.width
                    height: parent.height
                    radius: width * 0.18
                    color: "#d6e4e2"
                }
                Rectangle {
                    anchors.fill: parent
                    radius: width * 0.17
                    color: "#f6fbfa"
                    border.width: Math.max(2, width * 0.015)
                    border.color: "white"
                }
                Base.RoundedMask {
                    anchors.fill: parent
                    anchors.margins: parent.width * 0.09
                    radius: width * 0.1

                    Rectangle {
                        anchors.fill: parent
                        color: Theme.artShade
                    }
                    Image {
                        id: art
                        anchors.fill: parent
                        source: spot.modelData.assets.square.toString() || spot.modelData.assets.boxFront
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        mipmap: true
                        sourceSize: Qt.size(256, 256)
                    }
                    Text {
                        anchors.fill: parent
                        anchors.margins: parent.width * 0.06
                        visible: art.status !== Image.Ready
                        text: spot.modelData.title
                        color: Theme.text
                        font.family: Theme.sans
                        font.weight: Font.Medium
                        font.pixelSize: parent.width * 0.14
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        wrapMode: Text.Wrap
                        elide: Text.ElideRight
                    }
                }

                Cursor {
                    anchors.centerIn: parent
                    visible: spot.focused
                    body: parent.width
                }

                Kit.Touch {
                    menu: true
                    current: spot.focused
                    onPicked: plaza.pointed(spot.index)
                }
            }
        }
    }

    Repeater {
        model: plaza.games

        Repeater {
            id: folk

            required property int index
            readonly property var at: plaza.place(index)
            model: plaza.crowds[index] ? plaza.crowds[index].length : 0

            Image {
                id: one

                required property int index
                opacity: plaza.people
                readonly property var person: plaza.crowds[folk.index][index]
                // Read on every tick: the walk changes the plain object in place.
                readonly property int beat: Math.floor(plaza.clock * 1000)
                readonly property bool cheering: folk.index === plaza.index && (plaza.clock * 1.4 + person.phase * 6) % 6 < 0.6
                readonly property real tall: 98 * folk.at.s * plaza.uy
                readonly property real px: beat >= 0 ? folk.at.x + person.x * 150 * folk.at.s : 0
                readonly property real py: beat >= 0 ? folk.at.y + person.y * 157 * folk.at.s + 28 * folk.at.s : 0

                x: px * plaza.ux - width / 2
                y: py * plaza.uy - height * 0.93
                z: py * plaza.uy
                width: tall * 64 / 88
                height: tall
                sourceSize: Qt.size(96, 132)
                mirror: beat >= 0 && person.facing < 0
                source: beat < 0 ? "" : Crowd.sprite(person.color, person.hat, cheering && Math.floor(plaza.clock * 4 + person.phase * 3) % 2 ? 3 : person.walking ? 1 + Math.floor(plaza.clock * 6 + person.phase * 2) % 2 : 0)
            }
        }
    }

    Repeater {
        model: plaza.strollers.length

        Image {
            id: stroller

            required property int index
            opacity: plaza.people
            readonly property var person: plaza.strollers[index]
            readonly property int beat: Math.floor(plaza.clock * 1000)
            readonly property var from: plaza.place(Math.min(person.from, plaza.count - 1))
            readonly property var to: plaza.place(Math.min(person.to, plaza.count - 1))
            readonly property real along: beat >= 0 ? person.along : 0
            readonly property real s: from.s + (to.s - from.s) * along
            readonly property real px: from.x + (to.x - from.x) * along + person.aside * 110 * s
            readonly property real py: from.y + (to.y - from.y) * along + 140 * s + person.ahead * 40
            readonly property real tall: 98 * s * plaza.uy

            x: px * plaza.ux - width / 2
            y: py * plaza.uy - height * 0.93
            z: py * plaza.uy
            width: tall * 64 / 88
            height: tall
            sourceSize: Qt.size(96, 132)
            mirror: beat >= 0 && to.x < from.x
            source: beat < 0 ? "" : Crowd.sprite(person.color, person.hat, person.wait > 0 ? 0 : 1 + Math.floor(plaza.clock * 6 + person.phase * 2) % 2)
        }
    }

    component Speech: Item {
        id: speech

        property var game: null
        property point tip: Qt.point(0, 0)
        // How far the title's tag stands above the plate.
        readonly property real rise: tag.height - Theme.dp(22)

        width: plate.width
        height: plate.height
        readonly property string icon: game ? game.assets.square.toString() || game.assets.boxFront.toString() : ""
        x: Math.round(Math.max(16, Math.min(plaza.width - plate.width - 16, tip.x - plate.width / 2)))
        y: Math.round(Math.max(tag.height, tip.y - plate.height - Theme.dp(22)))
        z: 3000
        visible: opacity > 0

        Behavior on opacity {
            NumberAnimation {
                duration: 170
            }
        }

        Rectangle {
            id: plate
            width: Math.max(words.x + words.width, tag.width) + Theme.dp(34)
            height: Theme.dp(128)
            radius: Theme.dp(46)
            color: Qt.rgba(1, 1, 1, 0.94)

            Base.RoundedMask {
                x: Theme.dp(26)
                anchors.verticalCenter: words.verticalCenter
                visible: speech.icon !== ""
                width: Theme.dp(70)
                height: width
                radius: Theme.dp(14)

                Image {
                    anchors.fill: parent
                    source: speech.icon
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    mipmap: true
                    sourceSize: Qt.size(128, 128)
                }
            }

            Text {
                id: words
                x: Theme.dp(speech.icon === "" ? 34 : 114)
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.dp(10)
                text: speech.game ? Crowd.line(speech.game.playTime) : ""
                color: Theme.text
                font.family: Theme.sans
                font.pixelSize: Theme.sp(48)
            }
        }
        Rectangle {
            x: speech.tip.x - speech.x - width / 2
            y: plate.height - height / 2
            width: Theme.dp(30)
            height: width
            rotation: 45
            color: plate.color
            z: -1
        }
        Rectangle {
            id: tag
            x: Theme.dp(14)
            y: -speech.rise
            width: name.width + Theme.dp(38)
            height: Math.max(Theme.dp(54), name.height + Theme.dp(10))
            radius: Theme.dp(27)
            color: "#3f3f3d"

            Text {
                id: name
                objectName: "speechTitle"
                anchors.centerIn: parent
                width: Math.min(implicitWidth, Theme.dp(560))
                text: speech.game ? speech.game.title : ""
                color: "white"
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                elide: Text.ElideRight
                maximumLineCount: 2
                font.family: Theme.sans
                font.weight: Font.Medium
                font.pixelSize: Theme.sp(32)
            }
        }
    }

    Speech {
        id: said

        objectName: "focusedSpeech"
        readonly property var at: plaza.place(plaza.index)
        z: 3001
        game: plaza.current
        opacity: plaza.active && plaza.current ? 1 : 0
        tip: Qt.point(at.x * plaza.ux, (at.y - 232 * at.s * 0.82) * plaza.uy)
    }

    Speech {
        id: other

        objectName: "otherSpeech"
        readonly property var at: plaza.place(Math.max(0, plaza.talker))
        // Only one that stands clear of the focused one's.
        readonly property bool clear: plaza.talker >= 0 && plaza.talker !== plaza.index && Math.abs(at.x - 960) > 420 && !plaza.covers(other, plaza.talker)
        game: plaza.games[plaza.talker] || null
        // The turning ring can bring the two together: then only the focused game's one shows.
        visible: opacity > 0 && !(said.visible && x < said.x + said.width && said.x < x + width && y - rise < said.y + said.height + Theme.dp(30) && said.y - said.rise < y + height)
        opacity: clear ? 0.96 : 0
        tip: Qt.point(at.x * plaza.ux, (at.y - 232 * at.s * 0.6) * plaza.uy)
    }
}
