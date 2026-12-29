import QtQuick
import Quickshell
import Quickshell.Wayland

// The surfaces of a console: the home screen below the apps, the curtain above
// them, and the edge that takes the swipe which ends the app in front.
Scope {
    id: root

    required property ShellScreen screen
    // A menu of the shell has the input while it is open.
    property bool menuVisible: false
    readonly property bool online: NetworkService.link !== NetworkService.Link.Down && !NetworkService.degraded

    signal menuRequested(string menu, int input)

    // The streaming hosts answer only when the network is there, which can be
    // after the start of the session and after the device wakes up.
    onOnlineChanged: {
        if (root.online)
            Library.refresh();
    }

    // The controls follow the game from its start, and not the windows that it opens.
    Binding {
        target: SystemActions
        property: "frontGame"
        value: Launcher.game
    }

    Binding {
        target: SystemActions
        property: "frontControls"
        value: Launcher.game.length > 0 ? Launcher.item.controls ?? "" : ""
    }

    LockScreen {}

    // The home screen is the desktop of a console: it is always below the
    // apps, so the screen shows it the moment an app closes.
    PanelWindow {
        screen: root.screen

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        color: Theme.palette.m3surfaceContainerLowest

        exclusionMode: ExclusionMode.Ignore
        focusable: true
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "quickshell-home"
        WlrLayershell.keyboardFocus: Launcher.home && !root.menuVisible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        HomeScreen {
            anchors.fill: parent
            focus: true
            enabled: Launcher.home
            onMenuRequested: (menu, input) => root.menuRequested(menu, input)
        }

        BootCard {
            anchors.fill: parent
        }
    }

    // The curtain shows the card of a game above its windows while the game
    // starts and ends.
    PanelWindow {
        screen: root.screen
        visible: Launcher.curtain

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        color: "transparent"

        exclusionMode: ExclusionMode.Ignore
        focusable: true
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-curtain"
        WlrLayershell.keyboardFocus: Launcher.cardInput ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        BootCard {
            anchors.fill: parent
            focus: true
            interactive: true
        }
    }

    // A swipe up from the bottom edge pulls the card over the app in front.
    // The app ends when the finger lets the card go high enough.
    PanelWindow {
        id: edge

        screen: root.screen
        visible: Launcher.phase === Launcher.Phase.Running

        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        implicitHeight: Theme.metrics.gestureEdge

        color: "transparent"

        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-gesture"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Item {
            anchors.fill: parent

            DragHandler {
                target: null
                acceptedDevices: PointerDevice.TouchScreen
                xAxis.enabled: false
                onTranslationChanged: Launcher.pullTo(-translation.y / edge.screen.height)
                onActiveChanged: {
                    if (!active)
                        Launcher.letGo();
                }
            }
        }
    }
}
