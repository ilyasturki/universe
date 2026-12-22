import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Kit.Modal {
    scrimColor: Theme.scrim
    cardColor: Theme.dialog
    cardRadius: Theme.dp(16)
    openMs: Theme.durDropIn
    closeMs: 0
    scrimMs: 0
    easing: Easing.OutCubic
    onPresented: Sound.play("open")
}
