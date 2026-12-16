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

    // The Switch 2's Basic Light and Basic Dark themes; the dark ground, dock and text are measured from the console's HOME screenshot.
    readonly property bool dark: api.theme.dark
    function pick(light, night) {
        return t.dark ? night : light;
    }

    // The high-contrast palette, in each mode: `normal` as it is, `high` when the player asked for more contrast.
    function hc(normal, light, night) {
        return t.contrast ? pick(light, night) : normal;
    }

    readonly property color ground: pick("#ebebeb", "#1c1c1c")
    readonly property color bar: pick("#f2f3f1", "#2e2e2e")
    readonly property color slot: pick("#f2f2f2", "#2e2e2e")
    readonly property color card: pick("#fafafa", "#2e2e2e")
    readonly property color dialog: pick("#f2f2f2", "#363636")
    readonly property color focusFill: pick("#fcfcfc", "#3a3a3a")
    readonly property color hairline: hc(pick("#b1b1b1", "#4f4f4f"), "#4a4a4a", "#b8b8b8")
    readonly property color hairlineSoft: hc(pick("#cbcbcb", "#3a3a3a"), "#767676", "#8a8a8a")
    readonly property color scrim: pick(Qt.rgba(0, 0, 0, 0.33), Qt.rgba(0, 0, 0, 0.55))
    readonly property color artShade: pick("#d8d8d8", "#262626")
    readonly property color artInk: pick("#4a4a4a", "#b0b0b0")
    readonly property color disc: pick("#ffffff", "#3a3a3a")
    readonly property color discEdge: pick("#dcdcdc", "#4a4a4a")
    readonly property color thumb: hc(pick("#b8b8b8", "#5a5a5a"), "#6a6a6a", "#9a9a9a")
    readonly property color scrollbar: pick("#c8c8c8", "#484848")
    readonly property color toggleOff: hc(pick("#c4c4c4", "#555555"), "#6a6a6a", "#9a9a9a")
    readonly property color cardAnchored: pick("#f4f4f2", "#3a3a3a")
    readonly property color keyDim: pick("#e3e3e3", "#262626")
    readonly property color bubble: pick("#fbfbfb", "#3a3a3a")
    readonly property color wash: pick(Qt.rgba(0, 0, 0, 0.04), Qt.rgba(1, 1, 1, 0.05))
    readonly property color washStrong: pick(Qt.rgba(0, 0, 0, 0.08), Qt.rgba(1, 1, 1, 0.1))
    readonly property color layer: pick(Qt.rgba(0, 0, 0, 0.035), Qt.rgba(1, 1, 1, 0.05))
    readonly property color heldEdge: pick("#c7d2f4", "#2a4a8c")
    readonly property color ledOff: pick("#b2b2b2", "#5a5a5a")
    readonly property color padInk: pick("#242424", "#e8e8e8")

    readonly property color text: hc(pick("#111111", "#ffffff"), "#000000", "#ffffff")
    readonly property color textSecondary: hc(pick("#6d6d6d", "#a8a8a8"), "#1a1a1a", "#f0f0f0")
    readonly property color textMuted: hc(pick("#959595", "#7d7d7d"), "#333333", "#d8d8d8")
    readonly property color textDisabled: hc(pick("#b8b8b8", "#555555"), "#595959", "#b0b0b0")
    readonly property color accent: hc(pick("#1656b9", "#1ed1f9"), "#0a3a8a", "#6fe4ff")
    readonly property color accentStrong: pick("#0060dc", "#0c7dff")
    readonly property color accentInk: pick("#ffffff", "#001018")
    readonly property color chosen: pick("#0a5fd6", "#0c7dff")
    readonly property color glyphFill: pick("#1a1a1a", "#e6e6e6")
    readonly property color glyphInk: pick("#ffffff", "#1c1c1c")
    readonly property color danger: pick("#e60012", "#ff7d85")
    readonly property color radioRing: hc(pick("#b1b1b1", "#8c8c8c"), "#4a4a4a", "#b8b8b8")
    readonly property color okGreen: "#3cbc3c"
    readonly property color ledOn: "#00ae02"

    readonly property color barRed: "#e60012"
    readonly property color barOrange: "#e84a2e"
    readonly property color barGreen: pick("#40960c", "#4fb50f")
    readonly property color barBlue: pick("#2f6fd6", "#4c8cf0")
    readonly property color barGrey: "#858689"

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

    // The band's colours clockwise from its blue side, sampled from the Switch 2's HOME video; the gap inside it is white in the light theme, black in the dark one.
    readonly property color ringBlue: "#037af7"
    readonly property color ringSky: "#5ea6fd"
    readonly property color ringCyan: "#b5f0fd"
    readonly property color ringPeriwinkle: "#7c80f6"
    readonly property color ringLavender: "#bca9fa"
    readonly property color ringPink: "#fcd5eb"
    readonly property color ringDeep: "#1f90ff"
    readonly property color ringInner: pick("#ffffff", "#000000")

    readonly property real radiusTile: 27
    readonly property real radiusRow: 6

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

    // One clock for every ring, so a focus move never restarts the sweep.
    property real ringPhase: 0
    readonly property NumberAnimation ringClock: NumberAnimation {
        target: t
        property: "ringPhase"
        from: 0
        to: 1
        duration: 6500
        loops: Animation.Infinite
        running: !t.covered
    }

    property string clock: Format.clock()
    readonly property Timer clockTimer: Timer {
        interval: 20000
        running: !t.covered
        repeat: true
        triggeredOnStart: true
        onTriggered: t.clock = Format.clock()
    }

    readonly property FontLoader fontRegular: FontLoader {
        source: fontOverride !== "" ? fontOverride : Qt.resolvedUrl("../assets/fonts/BIZUDPGothic-Regular.ttf")
    }
    readonly property FontLoader fontBold: FontLoader {
        source: fontOverride !== "" ? "" : Qt.resolvedUrl("../assets/fonts/BIZUDPGothic-Bold.ttf")
    }
    readonly property string fontOverride: api.theme.fontPath !== "" ? "file://" + api.theme.fontPath : ""
    readonly property string sans: fontRegular.status === FontLoader.Ready ? fontRegular.name : "sans-serif"
    // Sawarabi Gothic: narrow, light digits like the Switch's clock; the body font's are wide.
    readonly property FontLoader fontClockFace: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/SawarabiGothic-Regular.ttf")
    }
    readonly property string clockSans: fontClockFace.status === FontLoader.Ready ? fontClockFace.name : sans
}
