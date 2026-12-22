import QtQuick
import QtQuick.Shapes
import "../core"

// The menus' own icons, drawn on a 24-unit grid.
Item {
    id: icon

    property string kind: ""
    property color tint: Theme.text

    readonly property var drawn: ({
            search: ["", "M10 3.5a6.5 6.5 0 1 1 0 13a6.5 6.5 0 1 1 0-13z M15 15l6 6"],
            bluetooth: ["", "M7 7l10 10-5 4V3l5 4L7 17"],
            access: ["M12 2.5a2 2 0 1 1 0 4a2 2 0 1 1 0-4z", "M4 9l8 1 8-1 M12 10v5 M9 21l3-6 3 6"],
            drive: ["M3 6h18v12H3z M6 14v2h5v-2z", ""],
            lock: ["M5 10h14v11H5z", "M8 10V7a4 4 0 0 1 8 0v3"],
            net: ["M12 18.5a1.5 1.5 0 1 1 0 3a1.5 1.5 0 1 1 0-3z", "M4 9a12 12 0 0 1 16 0 M7 13a8 8 0 0 1 10 0 M10 16.5a3.5 3.5 0 0 1 4 0"],
            home: ["M12 3l10 9h-3v9h-5v-6h-4v6H5v-9H2z", ""],
            grid: ["M3 3h8v8H3z M13 3h8v8h-8z M3 13h8v8H3z M13 13h8v8h-8z", ""],
            tag: ["M3 3h9l9 9-9 9-9-9z M8 6a2 2 0 1 0 0 4a2 2 0 1 0 0-4z", ""],
            plus: ["M10 3h4v7h7v4h-7v7h-4v-7H3v-4h7z", ""],
            media: ["M2 4h20v16H2z M5 17h14l-5-7-4 5-2-2.5z M7.5 7a2 2 0 1 0 0 4a2 2 0 1 0 0-4z", ""],
            download: ["", "M12 3v11 M7 10l5 5 5-5 M4 20h16"],
            journal: ["M4 3h13l3 3v15H4z M7 8v2h10V8z M7 12v2h10v-2z M7 16v2h6v-2z", ""],
            chart: ["M4 12h4v9H4z M10 4h4v17h-4z M16 9h4v12h-4z", ""],
            pad: ["M7 6h10c4 0 6 8 5 11s-3 2-6-2H8c-3 4-5 5-6 2S3 6 7 6z M7 8.5v2H5v2h2v2h2v-2h2v-2H9v-2z M16 9a1.5 1.5 0 1 0 0 3a1.5 1.5 0 1 0 0-3z", ""],
            gear: ["M10 2h4l.5 3 2 1 2.7-1.5 2 3.5-2.3 2v2l2.3 2-2 3.5-2.7-1.5-2 1-.5 3h-4l-.5-3-2-1-2.7 1.5-2-3.5 2.3-2v-2l-2.3-2 2-3.5L6.5 6l2-1z M12 8.5a3.5 3.5 0 1 0 0 7a3.5 3.5 0 1 0 0-7z", ""],
            power: ["", "M12 3v9 M7 6a8 8 0 1 0 10 0"],
            play: ["M5 3l16 9-16 9z", ""],
            bell: ["M12 2a7 7 0 0 1 7 7v5l2 4H3l2-4V9a7 7 0 0 1 7-7z M9 20h6a3 3 0 0 1-6 0z", ""],
            chat: ["M3 3h18v14H11l-6 5v-5H3z M7 8.5v3h3v-3z M10.8 8.5v3h3v-3z M14.6 8.5v3h3v-3z", ""],
            bolt: ["M13 2L4 14h6l-1 8 9-12h-6z", ""],
            volume: ["M3 9h4l6-5v16l-6-5H3z", "M16 8a6 6 0 0 1 0 8 M18.5 5a10 10 0 0 1 0 14"],
            mute: ["M3 9h4l6-5v16l-6-5H3z", "M16 9l6 6 M22 9l-6 6"],
            sun: ["M12 7.5a4.5 4.5 0 1 1 0 9a4.5 4.5 0 1 1 0-9z", "M12 2v2 M12 20v2 M2 12h2 M20 12h2 M5 5l1.4 1.4 M17.6 17.6L19 19 M19 5l-1.4 1.4 M6.4 17.6L5 19"],
            moon: ["M20 15A9 9 0 0 1 9 4a9 9 0 1 0 11 11z", ""],
            camera: ["M8 4h8l2 3h4v13H2V7h4z M12 9a4.5 4.5 0 1 0 0 9a4.5 4.5 0 1 0 0-9z", ""],
            exit: ["", "M10 4H4v16h6 M15 8l4 4-4 4 M19 12H9"],
            info: ["M12 2a10 10 0 1 1 0 20a10 10 0 1 1 0-20z M10.5 10v8h3v-8z M12 5a2 2 0 1 0 0 4a2 2 0 1 0 0-4z", ""],
            back: ["", "M19 12H5 M11 6l-6 6 6 6"],
            close: ["", "M5 5l14 14 M19 5L5 19"],
            resume: ["M6 4h4v16H6z M14 4h4v16h-4z", ""]
        })
    readonly property var paths: drawn[kind] || ["", ""]

    implicitWidth: Theme.dp(32)
    implicitHeight: implicitWidth

    Shape {
        width: 24
        height: 24
        scale: icon.width / 24
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: icon.tint
            fillRule: ShapePath.OddEvenFill
            strokeColor: "transparent"
            strokeWidth: -1

            PathSvg {
                path: icon.paths[0]
            }
        }

        ShapePath {
            fillColor: "transparent"
            strokeColor: icon.tint
            strokeWidth: icon.paths[1] === "" ? -1 : 2.2
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin

            PathSvg {
                path: icon.paths[1]
            }
        }
    }
}
