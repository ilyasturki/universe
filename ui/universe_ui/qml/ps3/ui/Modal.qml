import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Kit.Modal {
    scrimColor: "black"
    cardColor: "transparent"
    openMs: Theme.durDialog
    closeMs: Theme.durDialogOut
    onPresented: Sound.play("open")
}
