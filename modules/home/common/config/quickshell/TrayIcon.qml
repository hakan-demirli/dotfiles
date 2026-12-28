import QtQuick
import QtQuick.Effects

Image {
    id: root

    property string icon: ""
    // An app draws a symbolic icon in one color and leaves the color to the shell.
    readonly property bool symbolic: root.icon.split("?")[0].endsWith("-symbolic")

    fillMode: Image.PreserveAspectFit
    source: root.icon
    sourceSize.width: root.width * Screen.devicePixelRatio
    sourceSize.height: root.height * Screen.devicePixelRatio
    layer.enabled: root.symbolic
    layer.effect: MultiEffect {
        brightness: 1
        colorization: 1
        colorizationColor: ShellPalette.foreground
    }
}
