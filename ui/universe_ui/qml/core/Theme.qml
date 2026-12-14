pragma Singleton
import QtQuick
import "Format.js" as Format

QtObject {
    id: t

    property real vscale: 1.0
    // The software scenegraph (offscreen tests) drops every ShaderEffect; set by the root.
    property bool software: false
    // A game is on screen over the launcher inside gamescope (`api.home.underGame`), or another app has the focus (`api.focus.active`), set by the root: every loop and clock holds, so nothing repaints behind it.
    property bool covered: false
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

    // A Pointer landed on `item`: the root tells the bar from the page by it.
    signal pointed(Item item)
    // A right click on a cover: the root calls `pick` and opens the game menu, or closes the one already open.
    signal menuRequested(var pick)

    // The high-contrast palette: opaque text near white, edges and fills that show.
    function hc(normal, high) {
        return t.contrast ? high : normal;
    }

    readonly property color ground: "#0e0f13"
    readonly property color text: hc("#f2f3f5", "#ffffff")
    readonly property color textSecondary: hc(Qt.rgba(0.949, 0.953, 0.961, 0.66), "#eceef2")
    readonly property color textMuted: hc(Qt.rgba(0.949, 0.953, 0.961, 0.45), "#d6d9e0")
    readonly property color textFaint: hc(Qt.rgba(0.949, 0.953, 0.961, 0.32), "#bcc0ca")
    readonly property color textTab: hc(Qt.rgba(0.949, 0.953, 0.961, 0.5), "#dcdfe6")
    readonly property color textHint: hc(Qt.rgba(0.949, 0.953, 0.961, 0.78), "#f4f5f8")
    readonly property color thumb: hc(Qt.rgba(0.949, 0.953, 0.961, 0.3), Qt.rgba(0.949, 0.953, 0.961, 0.75))
    readonly property color surface: hc(Qt.rgba(1, 1, 1, 0.08), Qt.rgba(1, 1, 1, 0.16))
    readonly property color surfaceBorder: hc(Qt.rgba(1, 1, 1, 0.16), Qt.rgba(1, 1, 1, 0.7))
    readonly property color cardBase: "#161616"
    readonly property color onLight: "#101116"
    readonly property color danger: hc("#e5484d", "#ff8084")
    readonly property color accent: hc("#5aa0ff", "#9cc8ff")
    readonly property color accentOnLight: hc("#1f5fbf", "#0d3d8c")

    readonly property real radiusCover: 12
    readonly property real radiusTile: 16

    readonly property real idleOpacity: hc(0.72, 1.0)
    readonly property real ringIdle: hc(0.35, 0.85)
    readonly property real ringGap: 6
    readonly property real tabBarHeight: 96
    readonly property real hintBarHeight: 92
    readonly property real edgeMargin: 80
    readonly property real heroBand: 610
    readonly property real heroDetail: 620
    // Steam's library hero.
    readonly property real heroAspect: 1920 / 620
    // The game's last frame, as the home flip and its tile both ask for it: one size, one decode of a 4K png.
    readonly property size frameSize: Qt.size(1920, 0)

    readonly property int durQuick: 160
    readonly property int durDismiss: 200
    readonly property int durBase: 220
    readonly property int durNudge: 260
    readonly property int durView: 300
    readonly property int durScene: 420
    readonly property int durLaunch: 600
    readonly property int durZoom: 15500
    readonly property int durDriftX: 16800
    readonly property int durDriftY: 17500

    property string clock: Format.clock()
    readonly property Timer clockTimer: Timer {
        interval: 20000
        running: !t.covered
        repeat: true
        triggeredOnStart: true
        onTriggered: t.clock = Format.clock()
    }

    // Loaded for the side effect: the weight faces register under the Archivo family.
    readonly property FontLoader fontRegular: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/Archivo-Regular.ttf")
    }
    readonly property FontLoader fontMedium: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/Archivo-Medium.ttf")
    }
    readonly property FontLoader fontSemiBold: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/Archivo-SemiBold.ttf")
    }
    readonly property FontLoader fontBold: FontLoader {
        source: Qt.resolvedUrl("../assets/fonts/Archivo-Bold.ttf")
    }

    readonly property string sans: fontRegular.name
}
