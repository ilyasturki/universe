import QtQuick
import "../core"
import "../sound"

// A Kit.FormColumns form as the cross draws it: its cards, then their rows.
Levels {
    id: view

    required property var form

    function back() {
        if (view.single || form.backCloses) {
            form.shell.pop();
            return;
        }
        form.zone = "list";
        list.forceActiveFocus();
    }

    // One card: straight to its rows.
    function settle() {
        if (view.single && form.zone === "list" && form.activeFocus)
            form.toRows();
    }

    badge: "wrench"
    inRows: form.zone === "rows"
    list.focus: form.zone === "list"
    list.entries: form.sections.map(function (s) {
        return {
            title: s.label,
            value: s.detail || "",
            icon: "wrench"
        };
    })
    list.onIndexChanged: if (list.index !== form.section)
        form.section = list.index
    list.onCountChanged: Qt.callLater(settle)
    rows.shell: form.shell
    rows.model: form.content
    rows.focus: form.zone === "rows"
    rows.onActivatedRow: function (index, row) {
        form.activate(index, row);
    }

    onListActivated: {
        Sound.play("ok");
        form.toRows();
    }
    onPointedList: form.zone = "list"
    onPointedRows: form.zone = "rows"
    onWentBack: {
        Sound.play("back");
        if (form.zone === "rows")
            view.back();
        else
            form.shell.pop();
    }

    Connections {
        target: view.form
        function onActiveFocusChanged() {
            Qt.callLater(view.settle);
        }
    }
}
