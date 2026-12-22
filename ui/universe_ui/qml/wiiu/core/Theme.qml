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
    function hc(normal, high) {
        return t.contrast ? high : normal;
    }

    readonly property color groundTop: "#e6edec"
    readonly property color groundBottom: "#edf2f1"
    readonly property color focus: hc("#40c2d9", "#0a86a3")
    readonly property color focusEdge: hc("#22a9c4", "#05586c")
    readonly property color focusInk: "#10606f"
    readonly property color dot: "#05cad7"
    readonly property color dotIdle: hc("#babdba", "#6d716d")
    readonly property color text: hc("#4a4a4a", "#141414")
    readonly property color textSecondary: hc("#757875", "#2c2e2c")
    readonly property color bubble: "#f7f9f9"
    readonly property color glass: Qt.rgba(1, 1, 1, 0.55)
    readonly property color glassEdge: hc("#c9d2d1", "#6d716d")
    readonly property color slot: Qt.rgba(1, 1, 1, 0.35)
    readonly property color artShade: "#dbe0d8"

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

    property string clock: Format.clock()
    readonly property Timer clockTimer: Timer {
        interval: 20000
        running: !t.covered
        repeat: true
        triggeredOnStart: true
        onTriggered: t.clock = Format.clock()
    }
}
