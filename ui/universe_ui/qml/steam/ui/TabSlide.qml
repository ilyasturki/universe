import QtQuick
import "../core"

// The content under a tab strip: the old one leaves away from the tab picked, the new one comes from its side.
SequentialAnimation {
    id: slide

    property int tab: 0
    // What the content draws: it follows `tab` once the old one has left.
    property int shown: 0
    property real shift: 0
    property real fade: 1
    property int way: 1
    property int last: 0
    property bool ready: false

    Component.onCompleted: Qt.callLater(function () {
        slide.last = slide.shown = slide.tab;
        slide.ready = true;
    })
    onTabChanged: {
        if (!ready) {
            shown = last = tab;
            return;
        }
        way = tab > last ? 1 : -1;
        last = tab;
        // Already leaving: the latest tab is the one that comes in.
        if (!leave.running)
            restart();
    }

    ParallelAnimation {
        id: leave

        NumberAnimation {
            target: slide
            property: "shift"
            to: -0.1 * slide.way
            duration: Theme.durTabOut
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.curvePageOut
        }
        NumberAnimation {
            target: slide
            property: "fade"
            to: 0
            duration: Theme.durTabOut
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.curvePageOut
        }
    }
    ScriptAction {
        script: {
            slide.shown = slide.tab;
            slide.shift = 0.4 * slide.way;
        }
    }
    ParallelAnimation {
        NumberAnimation {
            target: slide
            property: "shift"
            to: 0
            duration: Theme.durFade
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.curvePageIn
        }
        NumberAnimation {
            target: slide
            property: "fade"
            to: 1
            duration: Theme.durFade
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.curvePageIn
        }
    }
}
