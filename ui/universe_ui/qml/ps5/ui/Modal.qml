import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

Kit.Modal {
    scrimColor: Theme.scrim
    cardColor: Theme.glassModal
    cardEdge: Theme.glassEdge
    cardRadius: Theme.dp(Theme.radiusCard + 2)
    closedScale: 0.97
    openMs: Theme.durChrome
    onPresented: Sound.play("open")
}
