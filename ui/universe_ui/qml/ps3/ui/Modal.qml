import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Kit.Modal {
    scrimColor: "black"
    cardColor: "transparent"
    openMs: Theme.durDialog
    onPresented: Sound.play("open")
}
