import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

// A runner's, a module's or a source's settings, entered in the cross.
Kit.FormPage {
    id: page

    list: view.list
    rows: view.rows

    function toList() {
        view.back();
    }

    Column {
        x: Theme.dp(96)
        y: Theme.dp(72)
        width: Theme.dp(420)
        spacing: Theme.dp(8)

        Label {
            width: parent.width
            text: page.info.name || ""
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            font.pixelSize: Theme.sp(Theme.fontRow)
        }

        Label {
            width: parent.width
            visible: text !== ""
            text: [page.info.meta || "", page.info.warning || ""].filter(t => t !== "").join("\n")
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            maximumLineCount: 6
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            width: parent.width
            visible: text !== ""
            text: page.info.description || ""
            wrapMode: Text.WordWrap
            maximumLineCount: 4
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    FormView {
        id: view

        form: page
        icon: page.runner ? "chip" : page.source ? "cloud" : "puzzle"
    }

    LoginCard {
        x: page.width - Theme.dp(480)
        y: Theme.dp(300)
        width: Theme.dp(400)
        source: page.source ? page.args.source : ""
        link: page.addon && page.info.name !== undefined ? {
            url: page.info.link || "",
            picture: page.info.picture || ""
        } : null
    }
}
