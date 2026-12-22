import QtQuick
import QtQuick.Effects

// The page behind a side menu, out of focus.
MultiEffect {
    property real amount: 0

    autoPaddingEnabled: false
    blurEnabled: true
    blurMax: 40
    blur: amount
}
