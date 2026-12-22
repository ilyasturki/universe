import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Kit.Modal {
    scrimColor: Theme.scrim
    cardColor: Theme.dialog
    cardRadius: Theme.dp(72)
    cardEdge: "white"
    openMs: Theme.durQuick
    closeMs: 170
    easing: Easing.InOutQuad
    onPresented: Sound.play("open")
}
