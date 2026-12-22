pragma Singleton
import QtQuick
import "../../core" as Base
import "../../core/Format.js" as Format

QtObject {
    id: t

    property real vscale: 1.0
    // The screen's width in design units.
    property real wide: 1920
    readonly property bool software: Base.Theme.software
    readonly property bool covered: Base.Theme.covered
    onCoveredChanged: {
        if (!covered)
            clock = Format.clock();
    }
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

    // Today's Big Picture, one dark scheme; the colours are measured on the client's screens.
    readonly property bool dark: true

    // The high-contrast palette: `normal` as it is, `high` when the player asked for more contrast.
    function hc(normal, high) {
        return t.contrast ? high : normal;
    }

    readonly property color ground: "#0e141b"
    readonly property color libraryTop: "#333842"
    readonly property color libraryBottom: "#2e333d"
    readonly property color gameGround: "#1c2128"
    readonly property color bar: "#23262e"
    readonly property color slot: "#23262e"
    readonly property color card: "#32353c"
    readonly property color dialog: "#23262e"
    readonly property color focusFill: "#3d4450"
    readonly property color button: "#3d4450"
    readonly property color pill: "#3d4047"
    readonly property color footer: "#f00a0b0d"
    readonly property color drawer: "#f70e141b"
    readonly property color gutter: "#090d13"
    readonly property color rowFocus: hc("#26ffffff", "#4dffffff")
    readonly property color rowFlash: "#40ffffff"
    readonly property color capsuleEdge: hc("#b0ffffff", "#ffffffff")
    readonly property color lightInk: "#23262e"
    readonly property color hairline: hc("#1fffffff", "#b8b8b8")
    readonly property color hairlineSoft: hc("#0fffffff", "#8a8a8a")
    readonly property color scrim: "#ba000000"
    readonly property color artShade: "#23262e"
    readonly property color artInk: "#8b929a"
    readonly property color disc: "#3d4450"
    readonly property color discEdge: "#4b5261"
    readonly property color thumb: hc("#5b6271", "#9a9a9a")
    readonly property color scrollbar: "#4b5261"
    readonly property color toggleOff: hc("#3d4450", "#9a9a9a")
    readonly property color cardAnchored: "#3d4450"
    readonly property color keyDim: "#1a1d23"
    readonly property color bubble: "#3d4450"
    readonly property color wash: "#0dffffff"
    readonly property color washStrong: "#1affffff"
    readonly property color layer: "#14000000"
    readonly property color heldEdge: "#1a9fff"
    readonly property color ledOff: "#4b5261"
    readonly property color padInk: "#e8eaed"

    readonly property color text: "#ffffff"
    readonly property color textSecondary: hc("#b8bcbf", "#f0f0f0")
    readonly property color textMuted: hc("#8b929a", "#d8d8d8")
    readonly property color textDisabled: hc("#67707b", "#b0b0b0")
    readonly property color accent: hc("#1a9fff", "#6fc4ff")
    readonly property color accentStrong: "#1a9fff"
    readonly property color accentInk: "#ffffff"
    readonly property color chosen: "#1a9fff"
    readonly property color glyphFill: "#ffffff"
    readonly property color glyphInk: "#000000"
    readonly property color danger: "#de3618"
    readonly property color radioRing: hc("#8b929a", "#b8b8b8")
    readonly property color okGreen: "#59bf40"
    readonly property color ledOn: "#59bf40"
    readonly property color play: "#48a534"
    readonly property color playLit: "#53b63c"
    readonly property color newsLabel: "#b5b08c"

    readonly property color barRed: "#3d4450"
    readonly property color barOrange: "#3d4450"
    readonly property color barGreen: "#3d4450"
    readonly property color barBlue: "#3d4450"
    readonly property color barGrey: "#8b929a"

    // Over art, a player or a photo
    readonly property color onArt: "#ffffff"
    readonly property color onArtMuted: "#b8bcbf"
    readonly property color onArtDim: "#67707b"
    readonly property color onArtGlyphInk: "#000000"
    readonly property color stage: "#000000"
    readonly property color launchGround: "#1b2838"
    readonly property color stagePanel: "#0e141b"
    readonly property color stageCard: "#23262e"
    readonly property color stageShot: "#23262e"
    readonly property color stageNote: "#8b929a"
    readonly property color stageScrim: "#8c000000"
    readonly property color stageScrimStrong: "#b3000000"
    readonly property color stageClear: "#00000000"
    readonly property color stageTrack: "#59ffffff"
    readonly property color stageTrackDim: "#33ffffff"
    readonly property color stageStripe: "#17ffffff"
    readonly property color stageBand: "#b80e141b"
    readonly property color installTrack: "#3d4450"
    readonly property color installFill: "#1a9fff"
    // The pad's own panel on the Controllers page
    readonly property color padPanel: "#23262e"
    readonly property color padHistory: "#1a1d23"
    readonly property color padHistoryNewest: "#3d4450"
    readonly property color padHistoryInk: "#f2f2f2"
    readonly property color padHistoryDim: "#b8bcbf"
    readonly property color padHistoryNote: "#8b929a"
    readonly property color padHistoryGap: "#67707b"
    // The text sheet
    readonly property color sheetInk: "#ffffff"
    readonly property color sheetIdle: "#8b929a"
    readonly property color sheetScrim: "#0e141b"

    readonly property real radiusTile: 3
    readonly property real radiusRow: 2
    readonly property real radiusButton: 3

    // The capsule's focus outline; no gap and no glow ring around it.
    readonly property real ringGap: 3
    readonly property real ringLine: contrast ? 7 : 3
    readonly property real ringHalo: 0
    readonly property real ringRoom: 14
    readonly property real ringRoomTight: 6
    readonly property real capsuleGrow: 1.055
    readonly property real capsuleGrowWide: 1.02

    readonly property real edgeMargin: 54
    readonly property real columnRight: 64
    readonly property real topBarHeight: 56
    readonly property real headerHeight: 150
    // Settings sit inset from a 16:9 screen's edges; large text and narrower screens take the room back.
    readonly property real sidebarX: textScale > 1 ? 0 : Math.max(0, Math.min(180, (wide - 1560) / 2))
    readonly property real sidebarWidth: textScale > 1 ? 445 : 363
    readonly property real paneX: sidebarX + sidebarWidth + (textScale > 1 ? 45 : 54)
    readonly property real paneRight: textScale > 1 ? 45 : Math.max(45, sidebarX + 52)
    readonly property real listX: 120
    readonly property real hintBarHeight: 57
    readonly property real sideWidth: 340
    readonly property real rowHeight: 80
    readonly property real tileSize: 362
    readonly property real tileGap: 18
    readonly property real tileRowY: 143
    readonly property real tileRowX: 52
    readonly property real barHeight: 0
    readonly property real barY: 0
    readonly property real capWidth: 241
    readonly property real capHeight: 362
    readonly property real wideWidth: 774
    readonly property real cardWidth: 427
    readonly property real cardArtHeight: 240
    readonly property real wideHeight: 362

    // Curves and durations read from the client's style sheets.
    readonly property var curve: [0.17, 0.45, 0.14, 0.83, 1, 1]
    readonly property var curveOut: [0.16, 0.86, 0.43, 0.99, 1, 1]
    readonly property int durFocus: 320
    readonly property int durQuick: 200
    readonly property int durPage: 280
    readonly property int durSlide: 360
    readonly property int durFade: 320
    readonly property int durLeave: 0
    readonly property int durArrive: 280
    readonly property int durRingFade: 100
    readonly property int durDrawer: 300
    readonly property int durFlash: 500
    readonly property int durSweep: 900
    readonly property int durBackdrop: 300
    // Measured on the client's footage.
    readonly property int durRowScroll: 120
    readonly property int durSwap: 120
    readonly property int durCardGrow: 300
    readonly property int durCardShrink: 100
    readonly property int durRingIn: 400
    readonly property int durLabel: 500
    readonly property int durZone: 200
    readonly property int durPageOut: 200
    readonly property int durPageIn: 600
    readonly property int durTabOut: 80
    readonly property int durDropIn: 500
    readonly property int durToggle: 200
    readonly property int durToast: 300
    readonly property var curveEase: [0.25, 0.1, 0.25, 1, 1, 1]
    readonly property var curvePageIn: [0, 0, 0.1, 1, 1, 1]
    readonly property var curvePageOut: [0.6, 0, 1, 1, 1, 1]
    readonly property var curveSine: [0.37, 0, 0.63, 1, 1, 1]
    readonly property var curveToast: [0, 0.73, 0.48, 1, 1, 1]
    readonly property color ringInk: hc("#99ffffff", "#ffffffff")

    readonly property real fontTitle: 34
    readonly property real fontBody: 24
    readonly property real fontSmall: 19
    readonly property real fontTiny: 17
    readonly property real fontClock: 23
    readonly property real fontTab: 18

    property string clock: Format.clock()
    readonly property Timer clockTimer: Timer {
        interval: 20000
        running: !t.covered
        repeat: true
        triggeredOnStart: true
        onTriggered: t.clock = Format.clock()
    }

    // Figtree, the open face nearest to the client's own.
    readonly property string fontOverride: api.theme.fontPath !== "" ? "file://" + api.theme.fontPath : ""
    readonly property FontLoader fontRegular: FontLoader {
        source: t.fontOverride !== "" ? t.fontOverride : Qt.resolvedUrl("../assets/fonts/Figtree-Regular.ttf")
    }
    readonly property FontLoader fontSemi: FontLoader {
        source: t.fontOverride !== "" ? "" : Qt.resolvedUrl("../assets/fonts/Figtree-SemiBold.ttf")
    }
    readonly property FontLoader fontBold: FontLoader {
        source: t.fontOverride !== "" ? "" : Qt.resolvedUrl("../assets/fonts/Figtree-Bold.ttf")
    }
    readonly property FontLoader fontExtra: FontLoader {
        source: t.fontOverride !== "" ? "" : Qt.resolvedUrl("../assets/fonts/Figtree-ExtraBold.ttf")
    }
    readonly property string sans: fontRegular.status === FontLoader.Ready ? fontRegular.name : "sans-serif"
    readonly property string clockSans: sans
}
