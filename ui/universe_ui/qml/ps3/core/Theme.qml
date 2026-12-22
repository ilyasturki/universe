pragma Singleton
import QtQuick
import "../../core" as Base
import "../../core/Format.js" as Format
import "../../ui/PadNames.js" as Names
import "../ui/Months.js" as Months

QtObject {
    id: t

    // Everything is authored at 1920×1080, the console's own frame.
    property real vscale: 1.0
    property real hscale: 1.0
    readonly property bool covered: Base.Theme.covered
    readonly property bool software: Base.Theme.software
    property string waveStyle: kept("ps3Wave", "original")
    property int waveColour: kept("ps3Colour", 0)
    property int waveBrightness: kept("ps3Brightness", 0)
    property string waveDayNight: kept("ps3DayNight", "console")
    property real waveSpeed: kept("ps3Speed", 1)
    property real waveAmount: kept("ps3Amount", 1)
    property bool waveSparkles: kept("ps3Sparkles", true)
    property bool waveStill: kept("ps3WaveStill", false)
    readonly property bool still: software || waveStill
    function setWave(prop, key, value) {
        t[prop] = value;
        api.memory.set(key, value);
    }
    function kept(key, fallback) {
        var value = typeof api === "undefined" ? undefined : api.memory.get(key);
        return value === undefined || value === null ? fallback : value;
    }
    function dp(v) {
        return Math.round(v * t.vscale);
    }
    function hp(v) {
        return Math.round(v * t.hscale);
    }
    readonly property real textScale: typeof api === "undefined" ? 1 : api.theme.textScale
    readonly property bool contrast: typeof api === "undefined" ? false : api.theme.highContrast
    function sp(v) {
        return Math.round(v * t.vscale * t.textScale);
    }

    function rowStep(v) {
        return t.textScale > 1 ? Math.max(t.dp(v), Math.round(t.sp(t.fontTitle) * 2.9)) : t.dp(v);
    }

    function alpha(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }
    function hc(normal, high) {
        return t.contrast ? high : normal;
    }
    function reveal(flick, top, bottom, height) {
        var target = top < flick.contentY ? top : bottom > flick.contentY + height ? bottom - height : flick.contentY;
        var low = flick.originY - flick.topMargin;
        flick.contentY = Math.max(low, Math.min(target, flick.originY + flick.contentHeight - height + flick.bottomMargin));
    }

    // How pale the wave's backdrop is: 0 at night, 1 on January at noon.
    readonly property real glare: {
        t.clock;
        return Math.min(1, Months.glare(waveColour, waveDayNight, new Date()) * (1 - 0.15 * waveBrightness));
    }
    readonly property color waveToday: {
        t.clock;
        var c = Months.backdrop(0, waveDayNight, new Date())[1];
        return Qt.rgba(c[0], c[1], c[2], 1);
    }
    readonly property real resting: hc(0.45 + 0.43 * glare, 0.92)
    readonly property real restingFaded: hc(0.28 + 0.4 * glare, 0.8)

    readonly property color ground: "#1b1830"
    readonly property color text: "#ffffff"
    readonly property color textSecondary: hc(Qt.rgba(1, 1, 1, 0.78 + 0.17 * glare), "#f4f4f8")
    readonly property color textMuted: hc(Qt.rgba(1, 1, 1, 0.55 + 0.3 * glare), "#dcdde4")
    readonly property color textDisabled: hc(Qt.rgba(1, 1, 1, 0.35), "#b0b2bd")
    readonly property color accent: hc("#8fc6ff", "#b6dcff")
    readonly property color danger: hc("#ff9a8f", "#ffb7ae")
    readonly property color okGreen: "#8fe3a0"
    readonly property color hairline: hc(Qt.rgba(1, 1, 1, 0.35), Qt.rgba(1, 1, 1, 0.8))
    readonly property color well: hc(Qt.rgba(1, 1, 1, 0.08), Qt.rgba(1, 1, 1, 0.16))
    readonly property color shade: Qt.rgba(0, 0, 0, 0.35)
    readonly property color panel: hc(Qt.rgba(0.12, 0.12, 0.16, 0.88), Qt.rgba(0.02, 0.02, 0.04, 0.97))
    readonly property color dim: Qt.rgba(0, 0, 0, 0.62)

    readonly property color trophyPlatinum: "#cfe0f7"
    readonly property color trophyGold: "#e9bd52"
    readonly property color trophySilver: "#d3d8de"
    readonly property color trophyBronze: "#d39a72"

    // The cross, measured on the console's 1080p frames.
    readonly property real catX: 567
    readonly property real catY: 290
    readonly property real catNear: 210
    readonly property real catStep: 200
    readonly property real catIconOn: 100
    readonly property real catIcon: 80
    readonly property real catLabelY: 350
    readonly property real itemY: 505
    readonly property real itemBelow: 680
    readonly property real itemStep: 80
    readonly property real itemAbove: 117
    readonly property real itemIconOn: 136
    readonly property real itemIcon: 68
    readonly property real gameW: 312
    readonly property real gameH: 172
    readonly property real gameWOff: 146
    readonly property real gameHOff: 80
    readonly property real gameStep: 96
    readonly property real titleX: 681
    readonly property real drillX: 303
    readonly property real childX: 625
    readonly property real optionsX: 1323
    readonly property real infoX: 760

    readonly property real fontTitle: 33
    readonly property real fontDesc: 21
    readonly property real fontCat: 23
    readonly property real fontRow: 28
    readonly property real fontBody: 26
    readonly property real fontSmall: 22
    readonly property real fontTiny: 19
    readonly property real fontHead: 40

    // Timed on the console's frames. Every slide is its exponential approach, 1 - 0.762^frames.
    readonly property var slide: [0.16, 1.04, 0.38, 0.98, 1, 1]
    readonly property int durSlide: 400
    readonly property int durWords: 130
    readonly property int durLag: 83
    readonly property int durPanel: 260
    readonly property int durPanelOut: 250
    readonly property int durFade: 200
    readonly property int durDialog: 450
    readonly property int durDialogOut: 170
    readonly property int durToast: 75
    readonly property int breathe: 1170

    property string clock: Format.clock()
    property string date: ""
    function stamp() {
        var now = new Date();
        t.clock = Format.clock();
        t.date = now.getDate() + "/" + (now.getMonth() + 1);
    }
    readonly property Timer clockTimer: Timer {
        interval: 20000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: t.stamp()
    }

    readonly property string padFamily: api.screens.controller.seen ? api.screens.controller.family : "dualsense"
    function buttonName(name) {
        return Names.buttonName(name, padFamily);
    }

    readonly property string fontFile: api.theme.fontPath || api.theme.boldFontPath
    readonly property string boldFile: api.theme.boldFontPath || api.theme.fontPath
    readonly property FontLoader regular: FontLoader {
        source: t.fontFile !== "" ? "file://" + t.fontFile : Qt.resolvedUrl("../assets/fonts/MPLUS1p-Regular.ttf")
    }
    readonly property FontLoader medium: FontLoader {
        source: t.boldFile !== "" ? "file://" + t.boldFile : Qt.resolvedUrl("../assets/fonts/MPLUS1p-Medium.ttf")
    }
    readonly property string family: regular.status === FontLoader.Ready ? regular.name : "sans-serif"
    readonly property string mediumFamily: medium.status === FontLoader.Ready ? medium.name : family
}
