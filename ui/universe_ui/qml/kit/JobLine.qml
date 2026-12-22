import QtQuick

// A download's or an install's line: what it says and how far it is. The look draws it, its height 0 while `shown` is false.
Item {
    property var job: null
    property bool closable: false
    readonly property bool shown: job !== null && job !== undefined
    readonly property bool settled: shown && job.ok !== null && job.ok !== undefined
    readonly property real fraction: settled ? 1 : job && job.total > 0 ? job.done / job.total : 0
    readonly property string text: job ? job.message + (job.ok === true ? " ✓" : job.ok === false && !job.cancelled ? " ✗" : "") : ""

    signal closeRequested

    visible: shown
}
