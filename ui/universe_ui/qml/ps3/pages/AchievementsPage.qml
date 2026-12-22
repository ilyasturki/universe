import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "../ui/Medals.js" as Medals

// The console's Trophy Collection: a folder a game with the player's level above, then the game's trophies.
FocusScope {
    id: page

    objectName: "achievements"
    property var shell: null
    property var args: ({})
    readonly property var hints: []
    readonly property int index: list.index
    signal closeRequested
    focus: true

    readonly property var store: api.screens.achievements
    property string openId: ""
    readonly property var game: openId !== "" ? api.gameIncludingHidden(openId) : null
    readonly property bool listed: openId !== ""
    // Opened on one game: B leaves the page, not for the collection.
    readonly property bool direct: !!(args && args.gameId)

    // Game id to its tally, with the unlock count it was read at.
    property var tallies: ({})
    property string walking: ""
    property var folders: []
    property string folderOrder: "played"
    property string order: "default"
    property var rows: []

    readonly property var level: {
        var points = 0;
        for (var id in tallies)
            points += tallies[id].points;
        return Medals.levelAt(points);
    }

    readonly property var folderOrders: [
        {
            id: "played",
            label: "Last Played"
        },
        {
            id: "progress",
            label: "Progress"
        },
        {
            id: "name",
            label: "Name"
        }
    ]
    readonly property var orders: [
        {
            id: "default",
            label: "Default Order"
        },
        {
            id: "rare",
            label: "Rarest First"
        },
        {
            id: "common",
            label: "Most Common First"
        },
        {
            id: "name",
            label: "Name (A–Z)"
        }
    ]

    function percent(g) {
        return g.achievementsTotal > 0 ? Math.floor(100 * g.achievementsUnlocked / g.achievementsTotal) : 0;
    }

    function gather() {
        var out = [];
        for (var i = 0; i < api.allGames.count; i++) {
            var g = api.allGames.get(i);
            if (g && g.achievementsTotal > 0)
                out.push(g);
        }
        var by = folderOrder;
        var when = function (g) {
            var t = g.lastPlayed ? g.lastPlayed.getTime() : 0;
            return isNaN(t) ? 0 : t;
        };
        out.sort(function (a, b) {
            var d = by === "played" ? when(b) - when(a) : by === "progress" ? percent(b) - percent(a) : 0;
            return d !== 0 ? d : a.title.localeCompare(b.title);
        });
        var here = folders.length > 0 && collection.current ? collection.current.key : "";
        folders = out;
        var at = out.findIndex(function (g) {
            return g.id === here;
        });
        if (at >= 0)
            collection.index = at;
        walkSoon.restart();
    }

    // The level and the counts need every game's list: one at a time, from the core's cache.
    function walk() {
        if (listed || walking !== "")
            return;
        var next = folders.find(function (g) {
            var t = tallies[g.id];
            return !t || t.at !== g.achievementsUnlocked;
        });
        if (!next)
            return;
        walking = next.id;
        store.load(next.id);
    }

    function took() {
        if (walking === "" || store.loading || store.gameId !== walking)
            return;
        var t = Medals.tally(store.rows);
        var g = api.gameIncludingHidden(walking);
        t.at = g ? g.achievementsUnlocked : 0;
        var all = Object.assign({}, tallies);
        all[walking] = t;
        walking = "";
        tallies = all;
        walkSoon.restart();
    }

    function sorted() {
        if (!listed || store.gameId !== openId)
            return [];
        var out = store.rows.filter(function (r) {
            return !r.hidden;
        });
        var folded = store.rows.filter(function (r) {
            return r.hidden;
        });
        if (order === "rare" || order === "common") {
            var sign = order === "rare" ? 1 : -1;
            out.sort(function (a, b) {
                var x = a.rarity < 0 ? (sign > 0 ? 101 : -1) : a.rarity;
                var y = b.rarity < 0 ? (sign > 0 ? 101 : -1) : b.rarity;
                return sign * (x - y);
            });
        } else if (order === "name") {
            out.sort(function (a, b) {
                return a.name.localeCompare(b.name);
            });
        }
        return out.concat(folded);
    }

    function reread() {
        var here = list.current ? list.current.key : "";
        rows = sorted();
        var at = rows.findIndex(function (r) {
            return r.key === here;
        });
        if (at >= 0)
            list.index = at;
        else if (list.index >= list.count)
            list.jumpTo(list.count - 1);
    }

    function openFolder(id) {
        walking = "";
        openId = id;
        rows = [];
        list.jumpTo(0);
        store.load(id);
        reread();
    }

    function back() {
        Sound.play("back");
        if (!listed || direct) {
            shell.pop();
            return;
        }
        openId = "";
        rows = [];
        collection.forceActiveFocus();
        gather();
    }

    function refresh() {
        if (store.loading) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        store.refresh();
    }

    function openTrophy(t) {
        if (!t || t.hidden) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        var earned = t.unlocked ? "Earned " + Medals.stamp(t.unlockedAt, t.dateText) : "Not earned yet";
        shell.dialogAsk({
            message: t.name,
            detail: [t.description, [earned.trim(), t.hardcore ? "Hardcore" : "", t.rarityText].filter(Boolean).join("  ·  ")].filter(Boolean).join("\n\n"),
            buttons: ["OK"]
        });
    }

    function options() {
        Sound.play("ok");
        var choices = listed ? orders : folderOrders;
        var now = listed ? order : folderOrder;
        var items = choices.map(function (o) {
            return {
                label: o.label,
                check: o.id === now
            };
        });
        if (listed)
            items.push({
                label: "Ask the Store Again",
                detail: store.fetchedText !== "" ? "Updated " + store.fetchedText : "",
                gap: true
            });
        var inList = listed;
        shell.showMenu({
            title: "Sort By",
            items: items,
            index: Math.max(0, choices.findIndex(function (o) {
                return o.id === now;
            }))
        }, function (i) {
            if (i < 0)
                return;
            if (i >= choices.length) {
                page.refresh();
            } else if (inList) {
                page.order = choices[i].id;
                page.reread();
                list.jumpTo(0);
            } else {
                page.folderOrder = choices[i].id;
                page.gather();
                collection.jumpTo(0);
            }
        });
    }

    onArgsChanged: {
        if (args && args.gameId)
            openFolder(args.gameId);
        else
            gather();
    }
    Component.onCompleted: if (!direct)
        gather()
    Component.onDestruction: store.unload()

    // Not Qt.callLater: a call still queued when the page is popped would run on the dead page.
    Timer {
        id: walkSoon
        interval: 0
        onTriggered: page.walk()
    }

    Connections {
        target: page.store
        function onRowsChanged() {
            if (page.listed)
                page.reread();
        }
        function onStateChanged() {
            if (page.listed) {
                if (page.store.failed && !page.store.loading && page.rows.length > 0)
                    page.shell.showToast(page.store.error);
            } else {
                page.took();
            }
        }
    }

    Connections {
        target: api.universe
        function onLibraryChanged() {
            if (!page.listed)
                page.gather();
        }
    }

    component Level: Item {
        property bool shown: false
        property real away: 0

        width: page.width
        height: page.height
        x: shown ? 0 : away
        opacity: shown ? 1 : 0
        visible: opacity > 0.01

        Behavior on x {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }
    }

    component Cup: XIcon {
        property string grade: ""

        width: Theme.dp(30)
        height: width
        kind: "cup"
        flat: grade === "platinum" ? Theme.trophyPlatinum : grade === "gold" ? Theme.trophyGold : grade === "silver" ? Theme.trophySilver : grade === "bronze" ? Theme.trophyBronze : Theme.textSecondary
    }

    Level {
        shown: !page.listed
        away: -Theme.dp(120)

        Trail {
            icon: "cup"
        }

        XColumn {
            id: collection

            objectName: "trophyFolders"
            anchors.fill: parent
            focus: !page.listed
            anchorX: Theme.dp(640)
            titleGap: 220
            aboveY: Theme.dp(330)
            valueRight: width - Theme.dp(420)
            menued: page.shell !== null && page.shell.menuUp
            entries: page.folders.length === 0 ? [
                {
                    key: "none",
                    icon: "cup",
                    title: "Add a Store",
                    desc: "No game lists trophies yet. Stores that keep achievements list them here."
                }
            ] : page.folders.map(function (g) {
                return {
                    key: g.id,
                    icon: "cup",
                    picture: Entries.picture(g),
                    wide: true,
                    title: g.title,
                    value: page.percent(g) + "%"
                };
            })

            onActivated: (i, entry) => {
                Sound.play("ok");
                if (page.folders.length === 0)
                    page.shell.push("pages/SettingsPage.qml", {
                        section: "sources"
                    });
                else
                    page.openFolder(entry.key);
            }
            onOptions: page.options()
            onEscapedLeft: page.back()
            onEscapedRight: if (page.folders.length > 0)
                page.openFolder(current.key)
        }

        Item {
            id: folderFacts

            readonly property var entry: page.folders.length > 0 ? page.folders[collection.index] || null : null
            readonly property var counts: entry ? page.tallies[entry.id] || null : null

            visible: entry !== null
            opacity: (1 - Math.min(1, Math.abs(collection.pos - collection.index))) * (1 - 0.55 * collection.grown)

            Row {
                objectName: "trophyTally"
                x: collection.anchorX + Theme.dp(collection.titleGap)
                y: collection.selectedY + Theme.dp(24)
                spacing: Theme.dp(26)
                visible: folderFacts.counts !== null

                Repeater {
                    model: folderFacts.counts === null ? [] : folderFacts.counts.graded ? Medals.GRADES : ["plain"]

                    Row {
                        required property string modelData

                        spacing: Theme.dp(8)

                        Cup {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.sp(24)
                            grade: parent.modelData === "plain" ? "" : parent.modelData
                        }
                        Label {
                            text: !folderFacts.counts ? "" : parent.modelData === "plain" ? folderFacts.counts.plain + " of " + folderFacts.entry.achievementsTotal : folderFacts.counts[parent.modelData]
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }
                    }
                }
            }

            Rectangle {
                x: collection.valueRight - width
                y: collection.selectedY + Theme.dp(28)
                width: Theme.dp(150)
                height: Theme.dp(8)
                radius: height / 2
                color: Theme.well

                Rectangle {
                    width: parent.width * (folderFacts.entry ? page.percent(folderFacts.entry) / 100 : 0)
                    height: parent.height
                    radius: height / 2
                    color: Theme.trophyGold
                }
            }
        }

        Rectangle {
            id: card

            objectName: "trophyLevel"
            x: page.width - width - Theme.dp(96)
            y: Theme.dp(96)
            width: Theme.dp(300)
            height: face.height + Theme.dp(32)
            radius: Theme.dp(10)
            color: Qt.rgba(1, 1, 1, 0.2)
            border.width: Theme.dp(2)
            border.color: Qt.rgba(1, 1, 1, 0.4)
            visible: page.folders.length > 0

            Column {
                id: face

                x: Theme.dp(24)
                y: Theme.dp(16)
                width: parent.width - 2 * x
                spacing: Theme.dp(8)

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: Theme.dp(18)

                    Cup {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(52)
                        grade: "gold"
                    }
                    Label {
                        text: page.level.level
                        font.pixelSize: Theme.sp(52)
                    }
                }

                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: page.level.percent + "%"
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }

                Rectangle {
                    width: parent.width
                    height: Theme.dp(8)
                    radius: height / 2
                    color: Theme.shade

                    Rectangle {
                        width: parent.width * page.level.percent / 100
                        height: parent.height
                        radius: height / 2
                        color: Theme.trophyGold
                    }
                }
            }
        }
    }

    Level {
        shown: page.listed
        away: Theme.dp(120)

        Trail {
            icon: "cup"
            picture: page.game ? Entries.picture(page.game) : ""
        }

        Label {
            x: Theme.dp(316) - width / 2
            y: Theme.dp(Theme.itemY + 72)
            width: Theme.dp(300)
            visible: page.rows.length > 0
            horizontalAlignment: Text.AlignHCenter
            text: page.store.loading ? "Asking the store…" : page.store.unlocked + "/" + page.store.total + "  ·  " + Math.floor(100 * page.store.unlocked / Math.max(1, page.store.total)) + "%"
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        XColumn {
            id: list

            objectName: "trophyList"
            anchors.fill: parent
            focus: page.listed
            anchorX: Theme.dp(612)
            titleGap: 164
            aboveY: Theme.dp(330)
            menued: page.shell !== null && page.shell.menuUp
            empty: page.store.loading ? "Asking the store…" : page.store.error !== "" ? "" : "This game lists no trophies."
            entries: page.rows.length === 0 && !page.store.loading && page.store.error !== "" ? [
                {
                    key: "retry",
                    icon: page.store.failed ? "refresh" : "info",
                    title: page.store.failed ? "Try Again" : "No trophies",
                    desc: page.store.error
                }
            ] : page.rows.map(function (r) {
                var facts = [r.unlocked ? Medals.stamp(r.unlockedAt, r.dateText) : "", r.rarityText, r.hardcore ? "Hardcore" : ""].filter(Boolean);
                return {
                    key: r.key,
                    icon: "cup",
                    picture: !r.unlocked ? Medals.plate() : r.icon !== "" ? r.icon : Medals.coin(r.grade),
                    logo: true,
                    title: r.hidden ? r.hidden + (r.hidden === 1 ? " hidden trophy" : " hidden trophies") : r.name,
                    desc: [r.description, facts.join("   ")].filter(Boolean).join("\n")
                };
            })

            onActivated: (i, entry) => {
                if (entry.key === "retry" && page.rows.length === 0) {
                    if (page.store.failed)
                        page.refresh();
                    else
                        Sound.play("edge");
                } else {
                    page.openTrophy(page.rows[i]);
                }
            }
            onOptions: page.options()
            onInfo: page.refresh()
            onEscapedLeft: page.back()
            onEscapedRight: Sound.play("edge")
        }

        Repeater {
            model: list.slots

            Cup {
                required property int index
                readonly property int at: list.first + (((index - list.first) % list.slots) + list.slots) % list.slots
                readonly property var trophy: at >= 0 && at < page.rows.length ? page.rows[at] : null
                readonly property real weight: Math.max(0, 1 - Math.abs(at - list.pos))

                objectName: "trophyGrade"
                x: list.anchorX + Theme.dp(list.titleGap) - Theme.dp(46) + Theme.dp(12) * list.grown * weight
                y: list.yAt(at - list.pos) - height / 2
                visible: trophy !== null && trophy.grade !== "" && y < page.height
                grade: trophy ? trophy.grade : ""
                opacity: (0.45 + 0.55 * weight) * (1 - 0.55 * list.grown * weight)
            }
        }
    }

    Keys.onPressed: function (event) {
        if (!event.isAutoRepeat && api.keys.isCancel(event) && listed && !direct) {
            event.accepted = true;
            api.keys.dropHold();
            back();
        }
    }
}
