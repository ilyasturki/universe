import QtQuick

// What a game and its runner wrote during one session, the last lines in view. The look draws `log` in `flick`, or `status`.
FocusScope {
    id: page

    objectName: "sessionLogPage"

    required property Flickable flick
    // One press of Up or Down.
    property real step: 260
    // Off for a look whose hints give LT, RT, Home and End nothing to do.
    property bool paged: true
    // The log's monospace size, and the width its lines have.
    property int textSize: 20
    property real lineWidth: flick.width

    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property string session: args && args.session !== undefined ? String(args.session) : ""
    readonly property var store: api.screens.sessions
    readonly property var log: store.log
    readonly property string title: args && args.label ? String(args.label) : "Log"
    readonly property string when: session === "" ? "Playing now" : session
    readonly property string status: store.logLoading ? "Reading…" : store.logError !== "" ? store.logError : log.length === 0 ? "The system journal no longer holds this session." : ""
    // The process column fits the log's longest name, up to a quarter of the line.
    readonly property real sourceWidth: Math.min(lineWidth / 4, Math.ceil(longestSource.advanceWidth))

    TextMetrics {
        id: longestSource
        font.family: "monospace"
        font.pixelSize: page.textSize
        text: (page.log || []).reduce(function (longest, line) {
            return line.source.length > longest.length ? line.source : longest;
        }, "")
    }

    onArgsChanged: {
        if (args && args.gameId) {
            if (store.gameId !== args.gameId)
                store.load(args.gameId);
            store.openLog(args.session !== undefined ? String(args.session) : "");
        }
    }

    onLogChanged: toEnd.restart()

    function maxScroll() {
        return Math.max(0, flick.contentHeight - flick.height);
    }

    function scroll(d) {
        var next = Math.max(0, Math.min(maxScroll(), flick.contentY + d * step));
        if (next === flick.contentY) {
            shell.play("edge");
            return;
        }
        shell.play("tick");
        flick.contentY = next;
    }

    Keys.onPressed: function (event) {
        var screen = api.keys.isScreenUp(event) || paged && api.keys.isPageUp(event) ? -1 : api.keys.isScreenDown(event) || paged && api.keys.isPageDown(event) ? 1 : 0;
        if (event.key === Qt.Key_Up) {
            event.accepted = true;
            scroll(-1);
        } else if (event.key === Qt.Key_Down) {
            event.accepted = true;
            scroll(1);
        } else if (screen) {
            event.accepted = true;
            scroll(screen * 3);
        } else if (paged && !event.isAutoRepeat && (api.keys.isFirst(event) || api.keys.isLast(event))) {
            event.accepted = true;
            flick.contentY = api.keys.isFirst(event) ? 0 : maxScroll();
        }
    }

    // Not Qt.callLater: a call still queued when the page is popped would run on the dead page.
    Timer {
        id: toEnd
        interval: 0
        onTriggered: page.flick.contentY = page.maxScroll()
    }
}
