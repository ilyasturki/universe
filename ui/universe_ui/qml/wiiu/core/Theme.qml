pragma Singleton
import QtQuick
import "../../core" as Base
import "../../core/Format.js" as Format

QtObject {
    id: t

    property real vscale: 1.0
    readonly property bool software: Base.Theme.software
    readonly property bool covered: Base.Theme.covered
    onCoveredChanged: {
        if (!covered)
            clock = Format.clock();
    }
    readonly property var settings: typeof api === "undefined" ? null : api.theme
    readonly property real textScale: settings ? settings.textScale : 1
    readonly property bool contrast: settings ? settings.highContrast : false

    function dp(v) {
        return Math.round(v * t.vscale);
    }
    function sp(v) {
        return Math.round(v * t.vscale * t.textScale);
    }

    readonly property color groundTop: "#e6edec"
    readonly property color groundBottom: "#edf2f1"
    readonly property color focus: hc("#40c2d9", "#0a86a3", "#0a86a3")
    readonly property color focusEdge: hc("#22a9c4", "#05586c", "#05586c")
    readonly property color focusInk: "#10606f"
    readonly property color dot: "#05cad7"
    readonly property color dotIdle: hc("#babdba", "#6d716d", "#6d716d")
    readonly property color glass: Qt.rgba(1, 1, 1, 0.55)
    readonly property color glassEdge: hc("#c9d2d1", "#6d716d", "#6d716d")

    function reveal(flick, top, bottom, height) {
        var target = top < flick.contentY ? top : bottom > flick.contentY + height ? bottom - height : flick.contentY;
        var low = flick.originY - flick.topMargin;
        flick.contentY = Math.max(low, Math.min(target, flick.originY + flick.contentHeight - height + flick.bottomMargin));
    }

    readonly property bool dark: false
    function pick(light, night) {
        return light;
    }

    // The high-contrast palette, in each mode: `normal` as it is, `high` when the player asked for more contrast.
    function hc(normal, light, night) {
        return t.contrast ? light : normal;
    }

    readonly property color ground: "#e9efee"
    readonly property color bar: "#ffffff"
    readonly property color slot: "#f3f6f6"
    readonly property color card: "#ffffff"
    readonly property color dialog: "#ededed"
    readonly property color focusFill: "#ffffff"
    readonly property color hairline: hc("#c3cccb", "#4a4f4e", "#4a4f4e")
    readonly property color hairlineSoft: hc("#d6dedd", "#767c7b", "#767c7b")
    readonly property color scrim: Qt.rgba(0.14, 0.2, 0.2, 0.45)
    readonly property color artShade: "#dbe0d8"
    readonly property color artInk: "#4a4a4a"
    readonly property color disc: "#ffffff"
    readonly property color discEdge: "#d6dedd"
    readonly property color thumb: hc("#b4bdbc", "#5d6362", "#5d6362")
    readonly property color scrollbar: "#c3cccb"
    readonly property color toggleOff: hc("#babdba", "#5d6362", "#5d6362")
    readonly property color cardAnchored: "#f3f6f6"
    readonly property color keyDim: "#dfe6e5"
    readonly property color bubble: "#f7f9f9"
    readonly property color wash: pick(Qt.rgba(0, 0, 0, 0.04), Qt.rgba(1, 1, 1, 0.05))
    readonly property color washStrong: pick(Qt.rgba(0, 0, 0, 0.08), Qt.rgba(1, 1, 1, 0.1))
    readonly property color layer: pick(Qt.rgba(0, 0, 0, 0.035), Qt.rgba(1, 1, 1, 0.05))
    readonly property color heldEdge: "#bfe8f0"
    readonly property color ledOff: pick("#b2b2b2", "#5a5a5a")
    readonly property color padInk: pick("#242424", "#e8e8e8")

    readonly property color text: hc("#4a4a4a", "#141414", "#141414")
    readonly property color textSecondary: hc("#6c706e", "#2c2e2c", "#2c2e2c")
    readonly property color textMuted: hc("#8d9391", "#3a3d3c", "#3a3d3c")
    readonly property color textDisabled: hc("#b4bab8", "#595d5c", "#595d5c")
    readonly property color accent: hc("#0b7f99", "#05586c", "#05586c")
    readonly property color accentStrong: "#22a9c4"
    readonly property color accentInk: "#ffffff"
    readonly property color chosen: "#1496b2"
    readonly property color glyphFill: pick("#1a1a1a", "#e6e6e6")
    readonly property color glyphInk: pick("#ffffff", "#1c1c1c")
    readonly property color danger: "#d23a2a"
    readonly property color radioRing: hc(pick("#b1b1b1", "#8c8c8c"), "#4a4a4a", "#b8b8b8")
    readonly property color okGreen: "#3cbc3c"
    readonly property color ledOn: "#00ae02"

    readonly property color barRed: "#e0533c"
    readonly property color barOrange: "#f4892f"
    readonly property color barGreen: "#35b057"
    readonly property color barBlue: "#02a5e2"
    readonly property color barGrey: "#8d9493"

    // Over art, a player or a photo, the same in both modes
    readonly property color onArt: "#ffffff"
    readonly property color onArtMuted: "#b0b0b0"
    readonly property color onArtDim: "#6a6a6a"
    readonly property color onArtGlyphInk: "#000000"
    readonly property color stage: "#000000"
    readonly property color stagePanel: "#101010"
    readonly property color stageCard: "#111111"
    readonly property color stageShot: "#1e1e1e"
    readonly property color stageNote: "#8a8a8a"
    readonly property color stageScrim: Qt.rgba(0, 0, 0, 0.55)
    readonly property color stageScrimStrong: Qt.rgba(0, 0, 0, 0.7)
    readonly property color stageClear: Qt.rgba(0, 0, 0, 0)
    readonly property color stageTrack: Qt.rgba(1, 1, 1, 0.35)
    readonly property color stageTrackDim: Qt.rgba(1, 1, 1, 0.2)
    readonly property color stageStripe: Qt.rgba(1, 1, 1, 0.09)
    readonly property color stageBand: Qt.rgba(0.176, 0.176, 0.176, 0.72)
    readonly property color installTrack: "#948f8c"
    readonly property color installFill: "#43a5ec"
    // The pad's own dark panel on the Controllers page
    readonly property color padPanel: "#2d2d2d"
    readonly property color padHistory: "#242424"
    readonly property color padHistoryNewest: "#333333"
    readonly property color padHistoryInk: "#f2f2f2"
    readonly property color padHistoryDim: "#b0b0b0"
    readonly property color padHistoryNote: "#9a9a9a"
    readonly property color padHistoryGap: "#8a8a8a"
    // The text sheet is dark in both modes
    readonly property color sheetInk: "#ffffff"
    readonly property color sheetIdle: "#9a9a9c"
    readonly property color sheetScrim: "#3e3e40"

    readonly property color ringBlue: "#037af7"
    readonly property color ringSky: "#5ea6fd"
    readonly property color ringCyan: "#b5f0fd"
    readonly property color ringPeriwinkle: "#7c80f6"
    readonly property color ringLavender: "#bca9fa"
    readonly property color ringPink: "#fcd5eb"
    readonly property color ringDeep: "#1f90ff"
    readonly property color ringInner: pick("#ffffff", "#000000")

    readonly property real radiusTile: 34
    readonly property real radiusRow: 14

    // The focus ring, outward from the item: a white gap, then the band.
    readonly property real ringGap: 6
    // The band is thicker in high contrast.
    readonly property real ringLine: contrast ? 10 : 7
    // How far the band's soft glow reaches past it; clipping views do not reserve it.
    readonly property real ringHalo: 4
    // What a clipping view reserves past its items so the ring is never cut; tight: a ring with no gap
    readonly property real ringRoom: ringGap + ringLine
    readonly property real ringRoomTight: ringLine

    readonly property real edgeMargin: 72
    // Right of a settings column: its margin at 1920 wide, kept on a narrower screen.
    readonly property real columnRight: 192
    readonly property real headerHeight: 126
    readonly property real hintBarHeight: 108
    readonly property real tileSize: 384
    readonly property real tileGap: 22
    readonly property real tileRowY: 300
    readonly property real tileRowX: 159
    readonly property real barHeight: 139
    readonly property real barY: 770

    readonly property int durFocus: 120
    readonly property int durQuick: 150
    readonly property int durPage: 200
    readonly property int durFade: 300
    // Measured on the console: HOME and a page never cross-fade, the leaving one clears first.
    readonly property int durLeave: 150
    readonly property int durArrive: 100
    // Measured on the console: a leaving ring fades over 2-3 frames; the new one is there at once.
    readonly property int durRingFade: 40

    readonly property real fontTitle: 42
    readonly property real fontBody: 30
    readonly property real fontSmall: 24
    readonly property real fontTiny: 22
    readonly property real fontClock: 44

    readonly property string fontOverride: settings && settings.fontPath !== "" ? "file://" + settings.fontPath : ""
    readonly property FontLoader fontRegular: FontLoader {
        source: t.fontOverride !== "" ? t.fontOverride : Qt.resolvedUrl("../assets/fonts/MPLUS1p-Regular.ttf")
    }
    readonly property FontLoader fontMedium: FontLoader {
        source: t.fontOverride !== "" ? "" : Qt.resolvedUrl("../assets/fonts/MPLUS1p-Medium.ttf")
    }
    readonly property FontLoader fontBold: FontLoader {
        source: t.fontOverride !== "" ? "" : Qt.resolvedUrl("../assets/fonts/MPLUS1p-Bold.ttf")
    }
    readonly property string sans: fontRegular.status === FontLoader.Ready ? fontRegular.name : "sans-serif"

    readonly property string clockSans: sans

    property string clock: Format.clock()
    readonly property Timer clockTimer: Timer {
        interval: 20000
        running: !t.covered
        repeat: true
        triggeredOnStart: true
        onTriggered: t.clock = Format.clock()
    }
}
