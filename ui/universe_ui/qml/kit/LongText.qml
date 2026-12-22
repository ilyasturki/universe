import QtQuick

// A text typed at its end: a line for as long as it holds in one, then wrapped at the same size over `lines` at most, the rest a scroll away.
Flickable {
    id: view

    property string text: ""
    property alias color: words.color
    property alias font: words.font
    property int lines: 1
    required property color caretColor
    required property real caretWidth
    required property bool caretOn
    readonly property real line: words.lineHeight
    readonly property int shownLines: Math.min(lines, words.lineCount)

    height: shownLines * line
    contentHeight: words.lineCount * line
    interactive: contentHeight > height + 1
    boundsBehavior: Flickable.StopAtBounds
    clip: true

    function toEnd() {
        contentY = Math.max(0, contentHeight - height);
    }

    function scroll(pages) {
        contentY = Math.max(0, Math.min(contentHeight - height, contentY + pages * Math.max(1, shownLines - 1) * line));
    }

    onTextChanged: Qt.callLater(toEnd)
    onHeightChanged: toEnd()
    onContentHeightChanged: toEnd()

    FontMetrics {
        id: metrics
        font: words.font
    }

    Text {
        id: words

        property real end: 0
        // The height a fixed line adds goes above its letters: taken back, one line sits where a plain Text would.
        readonly property real above: lineHeight - metrics.height

        y: -above
        width: view.width
        text: view.text
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        lineHeightMode: Text.FixedHeight
        lineHeight: Math.ceil(font.pixelSize * 1.3)
        // A line's width leaves out the spaces it ends on.
        onLineLaidOut: function (line) {
            if (line.isLast)
                end = line.implicitWidth;
        }

        Rectangle {
            x: Math.min(view.width - width, words.end + metrics.advanceWidth(" ") * (view.text.length - view.text.replace(/ +$/, "").length))
            y: (words.lineCount - 1) * view.line + words.above + (metrics.height - height) / 2
            width: view.caretWidth
            height: words.font.pixelSize * 1.12
            color: view.caretColor
            visible: view.caretOn
        }
    }
}
