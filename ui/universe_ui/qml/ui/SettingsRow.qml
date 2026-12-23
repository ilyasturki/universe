import QtQuick
import "../core"
import "../kit"

Item {
    id: row
    objectName: "settingsRow"

    property var entry: ({})
    property bool focused: false
    property bool compact: false
    property bool separator: false
    property real baseHeight: Theme.dp(66)

    readonly property bool info: entry.type === "info"
    // A failed check reads whole: what is wrong and what to do wrap under the label, and the row grows to hold them; a `wraps` notice too.
    readonly property bool hasFix: entry.fix !== undefined && entry.fix !== ""
    readonly property bool explains: info && (hasFix || entry.wraps === true)
    // A line under the label inside the row, muted; the row grows by that line.
    readonly property bool hasSecondary: entry.secondary !== undefined && entry.secondary !== "" && !explains
    readonly property real secondaryY: Math.max(baseHeight - Theme.dp(compact ? 16 : 18), (baseHeight + Math.ceil(labelText.implicitHeight)) / 2 + Theme.dp(2))
    readonly property real naturalHeight: explains ? notes.y + notes.height + Theme.dp(20) : hasSecondary ? secondaryY + Math.ceil(secondaryText.implicitHeight) + Theme.dp(compact ? 14 : 16) : baseHeight
    // A pad button reads its macros by name, the hold one marked, and nothing without one; with no code it keeps "Unbound".
    readonly property bool button: entry.bound === true && entry.home !== true
    readonly property string value: button ? [entry.press && entry.press.label, entry.hold && "Hold · " + entry.hold.label].filter(Boolean).join(" · ") : entry.display || ""
    // A game's row (one carrying `banner`, even empty) draws its art banner-wide, so its list lines up.
    readonly property bool wideArt: entry.banner != null
    readonly property bool showsBanner: wideArt && String(entry.banner) !== ""
    readonly property bool hasImage: showsBanner || entry.image != null && String(entry.image) !== ""
    readonly property bool hasGlyph: entry.slot !== undefined && String(entry.slot) !== "" && entry.family !== undefined
    // An icon naming a file (a runner's logo) is drawn whole in a square; a bare name is a menu glyph.
    readonly property bool iconIsFile: entry.icon != null && String(entry.icon).indexOf("/") >= 0
    readonly property bool hasMark: !hasImage && iconIsFile && mark.status === Image.Ready
    readonly property bool keepsMark: hasMark || entry.iconSlot === true
    readonly property bool hasIcon: !hasGlyph && !iconIsFile && entry.icon !== undefined && String(entry.icon) !== ""
    // A logo for the value (the runner picked), drawn just before it.
    readonly property bool hasValueMark: entry.valueIcon != null && String(entry.valueIcon) !== "" && valueMark.status === Image.Ready
    readonly property real labelInset: hasImage ? thumb.width + Theme.dp(24) : keepsMark ? mark.width + Theme.dp(28) : hasGlyph || hasIcon ? Theme.dp(18) + lead.width + Theme.dp(16) : Theme.dp(18)
    readonly property color onFocus: Qt.rgba(0.063, 0.067, 0.086, 0.7)
    readonly property real valueMax: Math.max(Theme.dp(120), width * 0.6 - (hasImage ? thumb.width : 0))
    // A search hit: where the row lives, muted, in front of its label; a tag (ADVANCED) next to the value.
    readonly property string path: entry.path !== undefined && entry.path !== null ? String(entry.path) : ""
    readonly property string tag: entry.tag !== undefined && entry.tag !== null ? String(entry.tag) : ""
    // A value this game or runner sets for itself; what it inherits names where it comes from (Global, Runner, Default).
    readonly property bool changed: entry.changed === true
    readonly property string origin: entry.originLabel !== undefined && entry.originLabel !== null ? String(entry.originLabel) : ""
    readonly property var tags: [tag, changed ? "CHANGED" : ""].filter(Boolean)

    opacity: entry.disabled === true && !focused ? 0.45 : 1.0

    Accessible.role: entry.type === "bool" ? Accessible.CheckBox : info || entry.type === "static" ? Accessible.StaticText : Accessible.Button
    Accessible.name: entry.label || ""
    Accessible.description: [entry.display, entry.detail].filter(Boolean).join(". ")
    Accessible.checked: entry.value === true
    Accessible.focusable: !info
    Accessible.focused: focused

    function esc(text) {
        return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Theme.dp(18)
        anchors.rightMargin: Theme.dp(16)
        anchors.top: parent.top
        height: 1
        visible: row.separator
        color: Qt.rgba(1, 1, 1, 0.06)
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(14)
        color: row.focused ? Theme.text : "transparent"

        Behavior on color {
            ColorEase {}
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: Theme.dp(5)
        anchors.verticalCenter: band.verticalCenter
        width: Theme.dp(4)
        height: band.height - Theme.dp(24)
        radius: width / 2
        visible: row.changed
        color: Theme.accent
    }

    // How much of a download is on the disk, as a hairline along the row's foot.
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: row.labelInset
        anchors.rightMargin: Theme.dp(16)
        anchors.bottomMargin: Theme.dp(5)
        height: Theme.dp(3)
        radius: height / 2
        visible: row.entry.progress !== undefined && row.entry.progress > 0
        color: row.focused ? Qt.rgba(0.063, 0.067, 0.086, 0.15) : Qt.rgba(1, 1, 1, 0.10)

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * Math.min(1, row.entry.progress || 0)
            radius: height / 2
            color: row.focused ? Theme.onLight : Theme.textSecondary
        }
    }

    Item {
        id: band
        width: parent.width
        height: row.explains || row.hasSecondary ? row.baseHeight : row.height
    }

    Loader {
        id: thumb

        anchors.left: parent.left
        anchors.leftMargin: Theme.dp(10)
        anchors.verticalCenter: band.verticalCenter
        height: band.height - Theme.dp(12)
        width: row.wideArt ? Math.round(height * 920 / 430) : height
        active: row.hasImage

        sourceComponent: RoundedMask {
            radius: Theme.dp(6)

            Rectangle {
                anchors.fill: parent
                color: Theme.cardBase
            }

            Image {
                id: art
                objectName: "rowArt"
                anchors.fill: parent
                source: row.showsBanner ? row.entry.banner : row.entry.image
                asynchronous: true
                // A square or a box front in the banner's frame stays whole rather than losing its title to the crop.
                fillMode: row.wideArt && !row.showsBanner ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                sourceSize.height: 256
                smooth: true
            }
        }
    }

    Loader {
        id: lead

        anchors.left: parent.left
        anchors.leftMargin: Theme.dp(18)
        anchors.verticalCenter: band.verticalCenter
        height: band.height
        active: row.hasGlyph || row.hasIcon

        sourceComponent: row.hasGlyph ? padGlyph : menuGlyph
    }

    Component {
        id: padGlyph

        Item {
            implicitWidth: glyph.implicitWidth

            PadGlyph {
                id: glyph
                anchors.verticalCenter: parent.verticalCenter
                family: String(row.entry.family)
                slot: String(row.entry.slot)
                unit: Theme.dp(row.compact ? 26 : 28)
                ink: row.focused ? Theme.onLight : Theme.text
            }
        }
    }

    Component {
        id: menuGlyph

        Item {
            implicitWidth: icon.width

            MenuGlyph {
                id: icon
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(row.compact ? 24 : 26)
                height: width
                kind: String(row.entry.icon)
                tint: row.focused ? Theme.onLight : Theme.text
            }
        }
    }

    Image {
        id: mark
        anchors.left: parent.left
        anchors.leftMargin: Theme.dp(16)
        anchors.verticalCenter: band.verticalCenter
        height: band.height - Theme.dp(22)
        width: height
        source: !row.hasImage && row.iconIsFile ? row.entry.icon : ""
        asynchronous: true
        fillMode: Image.PreserveAspectFit
        sourceSize.height: 128
        smooth: true
        mipmap: true
        visible: row.hasMark
    }

    Text {
        id: labelText

        anchors.left: parent.left
        anchors.leftMargin: row.labelInset
        anchors.right: control.left
        anchors.rightMargin: Theme.dp(20)
        anchors.verticalCenter: band.verticalCenter
        text: row.path !== "" ? "<font color=\"" + (row.focused ? "#5c5f69" : "#8a8d96") + "\">" + row.esc(row.path) + " › </font>" + row.esc(row.entry.label || "") : row.entry.label || ""
        textFormat: row.path !== "" ? Text.StyledText : Text.PlainText
        color: row.focused ? Theme.onLight : Theme.text
        font.family: Theme.sans
        font.weight: row.focused ? Font.DemiBold : Font.Medium
        font.pixelSize: Theme.sp(row.compact ? 22 : 23)
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
    }

    Text {
        id: secondaryText
        textFormat: Text.PlainText

        objectName: "rowSecondary"
        anchors.left: parent.left
        anchors.leftMargin: row.labelInset
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(20)
        y: row.secondaryY
        visible: row.hasSecondary
        text: row.entry.secondary || ""
        color: row.focused ? row.onFocus : Theme.textSecondary
        font.family: Theme.sans
        font.pixelSize: Theme.sp(row.compact ? 20 : 21)
        elide: /^[\/~]/.test(text) ? Text.ElideMiddle : Text.ElideRight
    }

    component OriginText: Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: text !== ""
        text: row.origin
        color: row.focused ? row.onFocus : Theme.textFaint
        font.family: Theme.sans
        font.pixelSize: Theme.sp(18)
    }

    component TagChip: Rectangle {
        property string text: ""
        property bool accented: false

        anchors.verticalCenter: parent.verticalCenter
        width: tagText.width + Theme.dp(18)
        height: tagText.height + Theme.dp(8)
        radius: Theme.dp(8)
        color: accented ? Qt.rgba(0.353, 0.627, 1, 0.14) : "transparent"
        border.width: 1
        border.color: accented ? Theme.accent : row.focused ? Qt.rgba(0.063, 0.067, 0.086, 0.25) : Qt.rgba(1, 1, 1, 0.14)

        CapsLabel {
            id: tagText
            anchors.centerIn: parent
            text: parent.text
            size: Theme.sp(15)
            tracking: 0.08
            color: parent.accented ? (row.focused ? Theme.accentOnLight : Theme.accent) : row.focused ? Qt.rgba(0.063, 0.067, 0.086, 0.55) : Theme.textFaint
        }
    }

    Item {
        id: control

        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(16)
        anchors.verticalCenter: band.verticalCenter
        // The shown variant alone: childrenRect would count the hidden ones too.
        width: boolRow.visible ? boolRow.width : valueRow.visible ? valueRow.width : infoRow.width
        height: band.height

        Row {
            id: boolRow
            visible: row.entry.type === "bool"
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(16)

            OriginText {}

            Repeater {
                model: row.tags

                TagChip {
                    text: modelData
                    accented: modelData === "CHANGED"
                }
            }

            SettingsToggle {
                anchors.verticalCenter: parent.verticalCenter
                on: row.entry.value === true
                focused: row.focused
            }
        }

        Row {
            id: valueRow
            visible: row.entry.type !== "bool" && !row.info
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(16)

            OriginText {}

            Repeater {
                model: row.tags

                TagChip {
                    text: modelData
                    accented: modelData === "CHANGED"
                }
            }

            // A game's size, in figures of one width so a column of them lines up.
            Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                visible: text !== ""
                text: row.entry.size || ""
                color: row.focused ? Theme.onLight : Theme.text
                font.family: Theme.sans
                font.weight: Font.Medium
                font.pixelSize: Theme.sp(21)
                font.features: {
                    "tnum": 1
                }
            }

            Image {
                id: valueMark
                anchors.verticalCenter: parent.verticalCenter
                height: Theme.dp(row.compact ? 28 : 30)
                width: height
                source: row.entry.valueIcon != null ? row.entry.valueIcon : ""
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                sourceSize.height: 128
                smooth: true
                mipmap: true
                visible: row.hasValueMark
            }

            // A row A opens whose value is on or off: its state as a switch, Y flipping it.
            SettingsToggle {
                anchors.verticalCenter: parent.verticalCenter
                visible: row.entry.switch === true
                on: row.entry.value === true
                focused: row.focused
            }

            Loader {
                anchors.verticalCenter: parent.verticalCenter
                active: row.entry.meter === true
                visible: active
                sourceComponent: AskWave {
                    ink: row.focused ? row.onFocus : Theme.text
                    tall: Theme.dp(34)
                    level: api.screens.module.level
                    hearing: true
                }
            }

            Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                visible: text !== "" && row.entry.switch !== true
                text: row.value
                color: row.focused ? row.onFocus : row.entry.accent === true || row.changed ? Theme.accent : Theme.textSecondary
                font.family: Theme.sans
                font.pixelSize: Theme.sp(21)
                elide: Text.ElideMiddle
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
                width: Math.min(implicitWidth, row.valueMax)
            }

            Canvas {
                width: Theme.dp(14)
                height: Theme.dp(22)
                anchors.verticalCenter: parent.verticalCenter
                // A row that says what A does (`verb`) opens no page.
                visible: row.entry.type !== "static" && row.entry.verb !== true
                readonly property color tint: row.focused ? Theme.onLight : Theme.textMuted
                onTintChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d");
                    ctx.reset();
                    ctx.strokeStyle = tint;
                    ctx.lineWidth = Theme.dp(2.5);
                    ctx.lineCap = "round";
                    ctx.lineJoin = "round";
                    ctx.beginPath();
                    ctx.moveTo(width * 0.2, height * 0.15);
                    ctx.lineTo(width * 0.8, height * 0.5);
                    ctx.lineTo(width * 0.2, height * 0.85);
                    ctx.stroke();
                }
            }
        }

        Row {
            id: infoRow
            visible: row.info
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(14)

            Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                visible: text !== "" && !row.explains
                text: row.entry.detail || ""
                color: row.focused ? row.onFocus : Theme.textMuted
                font.family: Theme.sans
                font.pixelSize: Theme.sp(20)
                elide: Text.ElideMiddle
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
                width: Math.min(implicitWidth, row.valueMax)
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: row.entry.wraps !== true
                width: Theme.dp(14)
                height: width
                radius: width / 2
                color: row.entry.value ? "#5fd48a" : "#e0655a"
            }
        }
    }

    Column {
        id: notes

        x: row.labelInset
        y: row.baseHeight - Theme.dp(10)
        width: parent.width - x - Theme.dp(16) - Theme.dp(28)
        visible: row.explains
        spacing: Theme.dp(8)

        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: row.entry.detail || ""
            wrapMode: Text.Wrap
            lineHeight: 1.2
            color: row.focused ? row.onFocus : Theme.textSecondary
            font.family: Theme.sans
            font.pixelSize: Theme.sp(20)
        }

        Text {
            width: parent.width
            visible: row.hasFix
            text: "<b>To fix:</b> " + row.esc(row.entry.fix || "")
            textFormat: Text.StyledText
            wrapMode: Text.Wrap
            lineHeight: 1.2
            color: row.focused ? Theme.onLight : Theme.text
            font.family: Theme.sans
            font.pixelSize: Theme.sp(20)
        }
    }
}
