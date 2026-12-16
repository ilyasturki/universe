pragma Singleton
import QtQuick
import "../../core" as Base
import "../../core/Format.js" as Format
import "../../ui/PadNames.js" as Names

QtObject {
    id: t

    property real vscale: 1.0
    readonly property bool covered: Base.Theme.covered
    readonly property bool software: Base.Theme.software
    function dp(v) {
        return Math.round(v * t.vscale);
    }
    // The text size the player picked, as a factor on every text of the look.
    readonly property real textScale: typeof api === "undefined" ? 1 : api.theme.textScale
    readonly property bool contrast: typeof api === "undefined" ? false : api.theme.highContrast
    // A font size: dp, scaled by the text size.
    function sp(v) {
        return Math.round(v * t.vscale * t.textScale);
    }

    function reveal(flick, top, bottom, height) {
        var target = top < flick.contentY ? top : bottom > flick.contentY + height ? bottom - height : flick.contentY;
        var low = flick.originY - flick.topMargin;
        flick.contentY = Math.max(low, Math.min(target, flick.originY + flick.contentHeight - height + flick.bottomMargin));
    }

    function alpha(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }

    // The high-contrast palette: opaque text, edges and a ring that show.
    function hc(normal, high) {
        return t.contrast ? high : normal;
    }

    readonly property color ground: "#0b0d12"
    readonly property color groundHigh: "#262b36"
    readonly property color groundLow: "#11141b"
    readonly property color glass: Qt.rgba(0.086, 0.094, 0.125, 0.86)
    readonly property color glassHigh: Qt.rgba(0.16, 0.17, 0.21, 0.92)
    readonly property color glassModal: Qt.rgba(0.16, 0.17, 0.21, 0.98)
    readonly property color glassEdge: hc(Qt.rgba(1, 1, 1, 0.07), Qt.rgba(1, 1, 1, 0.5))
    readonly property color well: hc(Qt.rgba(1, 1, 1, 0.06), Qt.rgba(1, 1, 1, 0.14))
    readonly property color focusFill: Qt.rgba(1, 1, 1, 0.1)
    readonly property color ring: Qt.rgba(1, 1, 1, 0.92)
    readonly property color ringSoft: hc(Qt.rgba(1, 1, 1, 0.45), Qt.rgba(1, 1, 1, 0.9))
    readonly property color hairline: hc(Qt.rgba(1, 1, 1, 0.1), Qt.rgba(1, 1, 1, 0.55))
    readonly property color scrim: Qt.rgba(0, 0, 0, 0.62)
    readonly property color button: Qt.rgba(0.07, 0.075, 0.09, 0.62)
    readonly property color buttonFocus: "#ffffff"
    readonly property color onLight: "#16171b"
    readonly property color artShade: "#1d2029"

    readonly property color text: "#ffffff"
    readonly property color textSecondary: hc(Qt.rgba(1, 1, 1, 0.72), "#f0f1f4")
    readonly property color textMuted: hc(Qt.rgba(1, 1, 1, 0.5), "#d6d9e0")
    readonly property color textDisabled: hc(Qt.rgba(1, 1, 1, 0.32), "#a8acb6")
    readonly property color accent: hc("#3b8ff0", "#8cc4ff")
    readonly property color danger: hc("#ef5a5a", "#ff8a8a")
    readonly property color okGreen: "#4fd177"
    readonly property color plus: "#f6c343"

    readonly property color trophyPlatinum: "#a9c8ec"
    readonly property color trophyGold: "#e3b650"
    readonly property color trophySilver: "#bfc6ce"
    readonly property color trophyBronze: "#c98a64"

    // Measured on 1080p frames of the console (Sony's 2020 tour, PlayStation Access's 2025 guide).
    readonly property real edge: 172
    // From the page bottom up past the tab hint pill: a scrolling area ends here, so the pill never covers a row.
    readonly property real tabHintReach: 92
    readonly property real columnRight: 172
    readonly property real tabX: 93
    readonly property real barY: 63
    readonly property real railY: 126
    readonly property real tileSize: 104
    readonly property real tileGap: 10
    readonly property real tileFocus: 168
    readonly property real tileFocusX: 172
    readonly property real titleY: 263
    readonly property real heroTagY: 768
    readonly property real heroButtonsY: 846
    readonly property real buttonHeight: 70
    readonly property real playWidth: 333
    readonly property real sideTile: 296
    readonly property real hubY: 982
    readonly property real headerIcon: 80
    readonly property real headerY: 88

    readonly property real radiusTile: 14
    readonly property real radiusCard: 10
    readonly property real radiusRow: 5
    readonly property real ringLine: 2.5
    readonly property real ringGap: 4

    readonly property real fontPage: 46
    readonly property real fontTab: 38
    readonly property real fontTitle: 32
    readonly property real fontBody: 28
    readonly property real fontSmall: 24
    readonly property real fontTiny: 20
    readonly property real fontClock: 40

    // Timed frame by frame on the 60 fps sources.
    readonly property int durMove: 150
    readonly property int durFocus: 130
    readonly property int durHeroOut: 80
    readonly property int backdropRest: 200
    readonly property int durBackdrop: 300
    readonly property int heroRest: 450
    readonly property int durHero: 180
    readonly property int sideRest: 600
    readonly property int durSide: 200
    readonly property int titleRest: 200
    readonly property int durScroll: 170
    readonly property int durTab: 240
    readonly property int durPage: 240
    readonly property int durQuick: 120
    readonly property int durChrome: 150
    readonly property int durSplash: 250

    // The Control Center: the dim and the first two cards at once, then a card every 230 ms, each fading in 100 ms.
    readonly property int durDim: 100
    readonly property int durCard: 100
    readonly property int cardStagger: 230
    readonly property int durReflow: 170
    readonly property int durClose: 200

    // Back from a game: black, then the row, the backdrop, the bar, the hero, the side tile.
    readonly property int beatBlack: 300
    readonly property int beatRail: 300
    readonly property int beatBackdrop: 450
    readonly property int beatChrome: 700
    readonly property int beatHero: 1200
    readonly property int beatSide: 1700

    property string clock: Format.clock()
    readonly property Timer clockTimer: Timer {
        interval: 20000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: t.clock = Format.clock()
    }

    readonly property string padFamily: api.screens.controller.seen ? api.screens.controller.family : "dualsense"
    // Copy naming a button: buttonName("A") is "✕" until a pad of another kind is seen.
    function buttonName(name) {
        return Names.buttonName(name, padFamily);
    }

    // An owner's pair (SST Light and SST Bold): each weight its own file, else the other one given.
    readonly property string fontLightFile: api.theme.fontPath || api.theme.boldFontPath
    readonly property string fontBoldFile: api.theme.boldFontPath || api.theme.fontPath
    readonly property FontLoader fontLight: FontLoader {
        source: t.fontLightFile !== "" ? "file://" + t.fontLightFile : Qt.resolvedUrl("../assets/fonts/Hind-Light.ttf")
    }
    readonly property FontLoader fontBold: FontLoader {
        source: t.fontBoldFile !== "" ? "file://" + t.fontBoldFile : Qt.resolvedUrl("../assets/fonts/Hind-SemiBold.ttf")
    }
    readonly property FontLoader fallbackLight: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/SourceSans3-Light.ttf")
    }
    readonly property FontLoader fallbackBold: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/SourceSans3-Semibold.ttf")
    }
    readonly property string lightFamily: fontLight.status === FontLoader.Ready ? fontLight.name : "sans-serif"
    readonly property string boldFamily: fontBold.status === FontLoader.Ready ? fontBold.name : "sans-serif"
    readonly property string fallbackFamily: fallbackLight.status === FontLoader.Ready ? fallbackLight.name : "sans-serif"

    // Hind has no Greek or Cyrillic: a text with either is set whole in Source Sans 3, not in whatever face the system falls back to.
    function face(text, bold) {
        if (t.fontLightFile === "" && /[Ͱ-ϿЀ-ӿἀ-῿]/.test(text))
            return t.fallbackFamily;
        return bold ? t.boldFamily : t.lightFamily;
    }
}
